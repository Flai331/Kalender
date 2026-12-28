import 'package:flutter/foundation.dart';
import 'package:geocoding/geocoding.dart' as geo;
import 'package:geolocator/geolocator.dart';

import 'kartenlink.dart';

/// Ein Punkt auf der Karte.
class GeoPoint {
  final double latitude;
  final double longitude;

  const GeoPoint(this.latitude, this.longitude);

  @override
  String toString() =>
      '${latitude.toStringAsFixed(4)}, ${longitude.toStringAsFixed(4)}';
}

/// Ein Fehler mit einem Satz, den man anzeigen kann. Die Oberflaeche soll
/// nicht raten muessen, was "PlatformException: null" bedeutet.
class GeoFehler implements Exception {
  final String nachricht;
  const GeoFehler(this.nachricht);

  @override
  String toString() => nachricht;
}

/// Adresse zu Koordinaten, und wo man gerade ist.
///
/// Beides laeuft ueber das Geraet: der Geocoder von Android, und der
/// Standortdienst. Kein Dienst im Netz, kein Schluessel, keine Anmeldung.
class GeoService {
  /// Sucht die Koordinaten zu einer getippten Adresse.
  ///
  /// Wirft [GeoFehler] mit einem lesbaren Satz, wenn nichts zu finden ist.
  static Future<GeoPoint> lookupAddress(String adresse) async {
    final treffer = await punkteZu(adresse);
    return treffer.first;
  }

  /// Nur fuer Tests: statt den Geocoder des Geraets zu fragen.
  @visibleForTesting
  static Future<List<GeoPoint>> Function(String adresse)? suchenWeg;

  /// Nur fuer Tests: statt rueckwaerts nachzuschlagen.
  @visibleForTesting
  static Future<String?> Function(GeoPoint punkt)? beschreibenWeg;

  /// Alle Treffer zu einer Adresse, der beste zuerst.
  ///
  /// Wirft [GeoFehler], wenn nichts zu finden ist - die Liste ist nie leer.
  static Future<List<GeoPoint>> punkteZu(String adresse) async {
    final text = adresse.trim();
    if (text.isEmpty) {
      throw const GeoFehler('Erst eine Adresse eintippen.');
    }
    // Ein Ladenname vor der Adresse fuehrt den Geocoder in die Irre, also
    // erst ohne ihn fragen und nur zur Not mit dem ganzen Satz.
    final sauber = Kartenlink.adressteil(text);
    final versuche = [?sauber, text];
    Object? letzter;
    for (final versuch in versuche) {
      try {
        final treffer = await _suchen(versuch);
        if (treffer.isNotEmpty) return treffer;
      } on GeoFehler catch (e) {
        letzter = e;
      }
    }
    if (letzter is GeoFehler) throw letzter;
    throw GeoFehler('Zu „$text" wurde nichts gefunden. '
        'Strasse, Hausnummer und Ort hintereinander hilft meistens.');
  }

  static Future<List<GeoPoint>> _suchen(String text) async {
    final eigen = suchenWeg;
    if (eigen != null) return eigen(text);
    try {
      final treffer = await geo.locationFromAddress(text);
      return [for (final t in treffer) GeoPoint(t.latitude, t.longitude)];
    } on geo.NoResultFoundException {
      return const [];
    } catch (e) {
      throw const GeoFehler('Die Adresssuche hat nicht geantwortet. '
          'Sie braucht Internet — spaeter nochmal versuchen.');
    }
  }

  /// Was an dieser Stelle steht - rueckwaerts nachgeschlagen.
  ///
  /// Damit man sieht, was die App unter der Adresse gefunden hat: ein
  /// Punkt allein sagt niemandem, ob er richtig liegt. Null heisst: liess
  /// sich nicht nachschlagen. Gemerkt wird das Ergebnis, damit nicht jede
  /// Zeile beim Zeichnen neu fragt.
  static final Map<String, String?> _beschreibungen = {};

  static Future<String?> beschreibung(GeoPoint punkt) async {
    final schluessel = punkt.toString();
    if (_beschreibungen.containsKey(schluessel)) {
      return _beschreibungen[schluessel];
    }
    String? text;
    final eigen = beschreibenWeg;
    try {
      if (eigen != null) {
        text = await eigen(punkt);
      } else {
        final orte = await geo.placemarkFromCoordinates(
            punkt.latitude, punkt.longitude);
        text = orte.isEmpty ? null : _ausOrt(orte.first);
      }
    } catch (_) {
      text = null;
    }
    _beschreibungen[schluessel] = text;
    return text;
  }

  /// Nur fuer Tests: das Gemerkte wieder vergessen.
  @visibleForTesting
  static void resetForTesting() {
    _beschreibungen.clear();
    suchenWeg = null;
    beschreibenWeg = null;
    letzterStandortWeg = null;
  }

  static String? _ausOrt(geo.Placemark o) {
    final strasse = (o.street ?? '').trim();
    final plz = (o.postalCode ?? '').trim();
    final stadt = (o.locality ?? o.subAdministrativeArea ?? '').trim();
    final unten = [plz, stadt].where((t) => t.isNotEmpty).join(' ');
    final teile = [
      if (strasse.isNotEmpty && strasse != unten) strasse,
      if (unten.isNotEmpty) unten,
    ];
    if (teile.isEmpty) {
      final land = (o.country ?? '').trim();
      return land.isEmpty ? null : land;
    }
    return teile.join(', ');
  }

  /// Der zuletzt bekannte Standort, ohne zu fragen und ohne GPS zu wecken.
  ///
  /// Fuer die Entfernungsangabe: die darf keinen Erlaubnis-Dialog
  /// aufmachen und keine Sekunden kosten. Null heisst: keiner da.
  static Future<GeoPoint?> letzterStandort() async {
    final eigen = letzterStandortWeg;
    if (eigen != null) return eigen();
    try {
      // Mit Frist: antwortet das Geraet nicht, bleibt die Entfernung weg -
      // haengen bleiben darf die Anzeige deswegen nicht.
      final p = await Geolocator.getLastKnownPosition()
          .timeout(const Duration(seconds: 3));
      return p == null ? null : GeoPoint(p.latitude, p.longitude);
    } catch (_) {
      return null;
    }
  }

  /// Nur fuer Tests: statt das Geraet nach dem letzten Standort zu fragen.
  @visibleForTesting
  static Future<GeoPoint?> Function()? letzterStandortWeg;

  /// Wo bin ich gerade? Fragt notfalls nach der Erlaubnis.
  ///
  /// Wirft [GeoFehler], wenn der Standort nicht zu haben ist.
  static Future<GeoPoint> currentPosition({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw const GeoFehler(
            'Der Standort ist am Geraet ausgeschaltet. In den '
            'Android-Einstellungen unter „Standort" einschalten.');
      }
      var erlaubnis = await Geolocator.checkPermission();
      if (erlaubnis == LocationPermission.denied) {
        erlaubnis = await Geolocator.requestPermission();
      }
      if (erlaubnis == LocationPermission.deniedForever) {
        throw const GeoFehler(
            'Der Standort ist dauerhaft abgelehnt. In den App-Einstellungen '
            'von Android wieder erlauben.');
      }
      if (erlaubnis == LocationPermission.denied) {
        throw const GeoFehler('Ohne Standort kann die App die Entfernung '
            'nicht ausrechnen. Die Rangliste gilt weiter.');
      }
      try {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings:
              const LocationSettings(accuracy: LocationAccuracy.medium),
        ).timeout(timeout);
        return GeoPoint(pos.latitude, pos.longitude);
      } catch (_) {
        // Drinnen, ohne Sicht zum Himmel, kommt oft kein frischer Punkt.
        // Der zuletzt bekannte ist fuer eine Fahrzeit gut genug: er liegt
        // meist Minuten zurueck, und auf ein paar hundert Meter kommt es
        // bei einer halben Stunde Fahrt nicht an. Ohne diesen Rueckfall
        // stand die App drinnen ganz ohne Standort da — und rechnete gar
        // nichts.
        final letzter = await Geolocator.getLastKnownPosition();
        if (letzter == null) {
          throw const GeoFehler(
              'Der Standort war nicht zu bekommen. Vielleicht drinnen ohne '
              'Empfang — nochmal versuchen oder ohne Entfernung '
              'weitermachen.');
        }
        return GeoPoint(letzter.latitude, letzter.longitude);
      }
    } on GeoFehler {
      rethrow;
    } catch (e) {
      throw GeoFehler('Der Standort war nicht zu bekommen (${e.runtimeType}).');
    }
  }

  /// Warum es zuletzt keinen Standort gab.
  ///
  /// [currentPositionOrNull] schluckt die Ausnahme, und ohne den Grund stand
  /// im Fehlerbericht nur „kein Standort". Das sagt gerade nicht, woran es
  /// lag: Standortdienst aus, Recht fehlt, oder nur kein Empfang. Genau
  /// diese Unterscheidung braucht man aber, um dem Menschen zu sagen, was
  /// er tun soll.
  static String? letzterGrund;

  /// Wie [currentPosition], aber gibt null statt zu werfen — fuer Stellen,
  /// an denen der Standort nur ein Zusatz ist und kein Fehler sein soll.
  /// Der Grund landet in [letzterGrund].
  static Future<GeoPoint?> currentPositionOrNull() async {
    try {
      final punkt = await currentPosition();
      letzterGrund = null;
      return punkt;
    } on GeoFehler catch (e) {
      letzterGrund = e.nachricht;
      return null;
    } catch (e) {
      letzterGrund = '${e.runtimeType}';
      return null;
    }
  }
}
