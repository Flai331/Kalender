import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import '../models/fortbewegung.dart';
import '../models/place.dart' show distanceKm;
import 'feedback_service.dart';
import 'geo_service.dart';

/// Woher eine Fahrzeit stammt — und damit, wie ernst sie zu nehmen ist.
enum Fahrtquelle {
  /// Google Routes, mit der Verkehrslage zur Abfahrtszeit. Nur, wenn ein
  /// eigener Schluessel hinterlegt ist.
  google('Google, mit Verkehr', 'mit Verkehr'),

  /// Der freie Routendienst auf OpenStreetMap-Daten. Echte Strassen, aber
  /// freie Fahrt: Stau kennt er nicht.
  osm('OpenStreetMap, ohne Verkehr', 'per Route'),

  /// Selbst gerechnet, wenn kein Dienst antwortet. Luftlinie mal Umweg.
  gerechnet('geschätzt, ohne Route', 'geschätzt');

  const Fahrtquelle(this.label, this.kurz);

  /// Was in der Oberflaeche dabeisteht.
  final String label;

  /// Dasselbe fuer die Meldung, wo nur eine Zeile Platz ist.
  final String kurz;

  /// Taugt die Zahl, um danach einen Wecker zu stellen?
  bool get istGemessen => this != Fahrtquelle.gerechnet;
}

/// Eine Fahrzeit, die immer mitbringt, woher sie kommt und wann sie
/// ermittelt wurde.
///
/// Ohne das waere jede Zahl gleich viel wert, und eine geschaetzte saehe
/// aus wie eine gemessene. Genau das darf bei einem Wecker nicht passieren.
typedef Fahrzeit = ({
  int minuten,
  Fahrtquelle quelle,
  double? km,
  DateTime stand,
});

/// Rechnet aus, wie lange man von hier bis dorthin braucht.
///
/// Drei Wege, der Reihe nach, und der letzte kann nicht fehlschlagen:
///
/// 1. **Google Routes** — nur mit einem Schluessel, den der Benutzer selbst
///    auf dem Geraet hinterlegt hat. Als einziger kennt er den Verkehr.
/// 2. **OSRM** — der freie Routendienst, ohne Schluessel und ohne Konto.
///    Echte Strassen, aber immer freie Fahrt.
/// 3. **Gerechnet** — Luftlinie mal Umwegfaktor durch ein Tempo, das mit
///    der Entfernung steigt. Braucht kein Netz und geht immer.
///
/// Darum wirft [rechnen] nie: es gibt immer eine Zahl, und die Herkunft
/// sagt, wie fest sie ist.
///
/// **Warum der Schluessel nicht im Build steckt:** das Repo ist oeffentlich
/// und das APK haengt als Datei am Release. Ein Schluessel darin waere ein
/// veroeffentlichter Schluessel. Die Android-Beschraenkung (Paketname und
/// Signatur) gilt nur fuer das Maps-SDK, nicht fuer Web-Aufrufe wie Routes
/// — dafuer empfiehlt Google selbst eine feste IP oder einen eigenen
/// Server. Beides hat ein Handy nicht. Also tippt der Benutzer den
/// Schluessel ein, und er liegt im Android-Schluesselbund.
///
/// Er liegt **nicht** in den SharedPreferences: die Sicherung schreibt jeden
/// Schluessel von dort in die Datei, und die Datei gibt man weiter.
class FahrtService {
  FahrtService._();

  static const String _schluesselName = 'google_routes_key';

  static const FlutterSecureStorage _tresor = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const Duration _frist = Duration(seconds: 12);

  /// Einmal gelesen reicht; das Planen rechnet mehrere Fahrten
  /// hintereinander und soll nicht jedes Mal den Schluesselbund aufmachen.
  static String? _gemerkt;
  static bool _gelesen = false;

  /// Nur fuer Tests: statt wirklich zu Google zu gehen.
  @visibleForTesting
static Future<Fahrzeit?> Function(GeoPoint von, GeoPoint nach, DateTime? ab,
      String schluessel, Fortbewegung mittel, List<GeoPoint> zwischen)?
      googleWeg;

  /// Nur fuer Tests: statt wirklich zu OSRM zu gehen.
  @visibleForTesting
  static Future<Fahrzeit?> Function(
      GeoPoint von, GeoPoint nach, Fortbewegung mittel,
      List<GeoPoint> zwischen)? osmWeg;

  /// Nur fuer Tests: setzt den gemerkten Schluessel.
  @visibleForTesting
  static void schluesselFuerTest(String? wert) {
    _gemerkt = wert;
    _gelesen = true;
  }

  // ── Der Schluessel ──────────────────────────────────────────────────────

  /// Der hinterlegte Google-Schluessel, oder null.
  static Future<String?> schluessel() async {
    if (_gelesen) return _gemerkt;
    try {
      _gemerkt = await _tresor.read(key: _schluesselName);
    } catch (e) {
      // Ein Schluesselbund, der nicht aufgeht, heisst „dann eben ohne
      // Google" — nicht „die App geht nicht".
      FeedbackService.log('Schluesselbund nicht lesbar: $e');
      _gemerkt = null;
    }
    _gelesen = true;
    return _gemerkt;
  }

  /// Legt den Schluessel ab oder loescht ihn (leer heisst loeschen).
  static Future<void> setSchluessel(String? wert) async {
    final sauber = wert?.trim();
    if (sauber == null || sauber.isEmpty) {
      await _tresor.delete(key: _schluesselName);
      _gemerkt = null;
    } else {
      await _tresor.write(key: _schluesselName, value: sauber);
      _gemerkt = sauber;
    }
    _gelesen = true;
  }

  static Future<bool> hatSchluessel() async =>
      (await schluessel())?.isNotEmpty ?? false;

  // ── Rechnen ─────────────────────────────────────────────────────────────

  /// Wie lange von [von] nach [nach]. Wirft nie.
  ///
  /// [abfahrt] zaehlt nur fuer Google: nur der kennt den Verkehr, und nur
  /// in der Zukunft. Liegt sie in der Vergangenheit, wird sie weggelassen
  /// und Google rechnet mit „jetzt".
  /// [zwischen] sind Zwischenstopps in der Reihenfolge, in der sie
  /// abgefahren werden. Nur der Umweg steckt in der Zahl - wie lange man
  /// dort steht, weiss keine Karte (das kommt am Stopp selbst dazu).
  static Future<Fahrzeit> rechnen({
    required GeoPoint von,
    required GeoPoint nach,
    DateTime? abfahrt,
    Fortbewegung mittel = Fortbewegung.auto,
    List<GeoPoint> zwischen = const [],
  }) async {
    final key = await schluessel();
    if (key != null && key.isNotEmpty) {
      final ergebnis = await _versuch(
          () => (googleWeg ?? _google)(von, nach, abfahrt, key, mittel,
              zwischen),
          'Google');
      if (ergebnis != null) return ergebnis;
    }

    final frei = await _versuch(
        () => (osmWeg ?? _osm)(von, nach, mittel, zwischen), 'OSRM');
    if (frei != null) return frei;

    return geschaetzt(von, nach, mittel, zwischen);
  }

  /// Fuehrt einen Weg aus und macht aus jedem Fehler ein `null`, damit die
  /// Kette weiterlaeuft. Im Protokoll steht nur, **dass** es nicht ging —
  /// nie wohin: das waere die Wohnadresse im Fehlerbericht.
  static Future<Fahrzeit?> _versuch(
      Future<Fahrzeit?> Function() weg, String name) async {
    try {
      return await weg();
    } catch (e) {
      FeedbackService.log('Fahrzeit über $name nicht zu bekommen: '
          '${e.runtimeType}');
      return null;
    }
  }

  // ── Google Routes ───────────────────────────────────────────────────────

  static Future<Fahrzeit?> _google(GeoPoint von, GeoPoint nach, DateTime? ab,
      String schluessel, Fortbewegung mittel,
      [List<GeoPoint> zwischen = const []]) async {
    final zeit = abfahrtFuerGoogle(ab, DateTime.now());

    final antwort = await http
        .post(
          Uri.parse('https://routes.googleapis.com'
              '/directions/v2:computeRoutes'),
          headers: {
            'Content-Type': 'application/json',
            'X-Goog-Api-Key': schluessel,
            'X-Goog-FieldMask': 'routes.duration,routes.distanceMeters',
          },
          body: jsonEncode({
            'origin': _punkt(von),
            'destination': _punkt(nach),
            if (zwischen.isNotEmpty)
              'intermediates': [for (final p in zwischen) _punkt(p)],
            'travelMode': mittel.google,
            // Nur das Auto kennt Verkehr; fuer Fuss und Rad weist Google
            // die Einstellung sogar zurueck.
            if (mittel.kenntVerkehr) 'routingPreference': 'TRAFFIC_AWARE',
            if (zeit != null && mittel.kenntVerkehr)
              'departureTime': _rfc3339(zeit),
          }),
        )
        .timeout(_frist);

    if (antwort.statusCode != 200) {
      // Der Text der Antwort kann den Schluessel enthalten — nur die Nummer.
      FeedbackService.log('Google Routes antwortet ${antwort.statusCode}');
      return null;
    }

    final daten = jsonDecode(antwort.body);
    if (daten is! Map) return null;
    final routen = daten['routes'];
    if (routen is! List || routen.isEmpty) return null;
    final erste = routen.first;
    if (erste is! Map) return null;

    final sekunden = sekundenAus(erste['duration']);
    if (sekunden == null) return null;
    final meter = (erste['distanceMeters'] as num?)?.toDouble();

    return (
      minuten: _aufMinuten(sekunden),
      quelle: Fahrtquelle.google,
      km: meter == null ? null : meter / 1000,
      stand: DateTime.now(),
    );
  }

  /// Welche Abfahrtszeit Google ueberhaupt annimmt.
  ///
  /// Nur eine in der Zukunft; eine vergangene beantwortet Google mit einem
  /// Fehler statt mit einer Route. Weggelassen heisst „ab jetzt", und das
  /// ist beim naechsten Termin ohnehin fast dasselbe. Die Minute Abstand
  /// faengt den Weg zum Server ab.
  @visibleForTesting
  static DateTime? abfahrtFuerGoogle(DateTime? ab, DateTime jetzt) {
    if (ab == null) return null;
    return ab.isAfter(jetzt.add(const Duration(minutes: 1))) ? ab : null;
  }

  static Map<String, dynamic> _punkt(GeoPoint p) => {
        'location': {
          'latLng': {'latitude': p.latitude, 'longitude': p.longitude}
        }
      };

  /// `"1234s"` → 1234. Google schickt die Dauer als Text mit Sekunden-s.
  @visibleForTesting
  static double? sekundenAus(Object? wert) {
    if (wert is num) return wert.toDouble();
    if (wert is! String) return null;
    return double.tryParse(wert.replaceAll('s', '').trim());
  }

  /// Ohne Bruchteile von Sekunden — die mag nicht jeder Dienst.
  static String _rfc3339(DateTime t) =>
      '${t.toUtc().toIso8601String().split('.').first}Z';

  // ── OSRM, der freie Weg ─────────────────────────────────────────────────

  /// Der oeffentliche Demo-Server des OSRM-Projekts. Kein Schluessel, kein
  /// Konto — dafuer die Bitte, ihn nicht zu fluten. Darum rechnet die App
  /// nur die naechsten Fahrten und merkt sich das Ergebnis.
  static Future<Fahrzeit?> _osm(GeoPoint von, GeoPoint nach,
      Fortbewegung mittel, [List<GeoPoint> zwischen = const []]) async {
    // Der freie Dienst fuehrt oeffentlich nur das Auto-Profil; fuer Fuss
    // und Rad antwortet er oft gar nicht. Dann greift die Schaetzung, und
    // die kennt das Tempo des Mittels.
    final punkte = [von, ...zwischen, nach]
        .map((p) => '${p.longitude},${p.latitude}')
        .join(';');
    final uri = Uri.parse('https://router.project-osrm.org/route/v1/'
        '${mittel.osrm}/$punkte?overview=false');

    final antwort = await http.get(uri).timeout(_frist);
    if (antwort.statusCode != 200) {
      FeedbackService.log('OSRM antwortet ${antwort.statusCode}');
      return null;
    }

    final daten = jsonDecode(antwort.body);
    if (daten is! Map || daten['code'] != 'Ok') return null;
    final routen = daten['routes'];
    if (routen is! List || routen.isEmpty) return null;
    final erste = routen.first;
    if (erste is! Map) return null;

    final sekunden = (erste['duration'] as num?)?.toDouble();
    if (sekunden == null) return null;
    final meter = (erste['distance'] as num?)?.toDouble();

    return (
      minuten: _aufMinuten(sekunden),
      quelle: Fahrtquelle.osm,
      km: meter == null ? null : meter / 1000,
      stand: DateTime.now(),
    );
  }

  // ── Der Weg, der immer geht ─────────────────────────────────────────────

  /// Gerechnete Fahrzeit ohne jeden Dienst.
  static Fahrzeit geschaetzt(GeoPoint von, GeoPoint nach,
      [Fortbewegung mittel = Fortbewegung.auto,
      List<GeoPoint> zwischen = const []]) {
    // Ueber Stopps Stueck fuer Stueck: die Luftlinie von A nach C sagt
    // nichts darueber, wie weit B abseits liegt.
    final punkte = [von, ...zwischen, nach];
    var minuten = 0;
    var km = 0.0;
    for (var i = 0; i < punkte.length - 1; i++) {
      final luft = distanceKm(punkte[i].latitude, punkte[i].longitude,
          punkte[i + 1].latitude, punkte[i + 1].longitude);
      minuten += geschaetzteMinuten(luft, mittel);
      km += luft * mittel.umweg;
    }
    return (
      minuten: minuten,
      quelle: Fahrtquelle.gerechnet,
      km: km,
      stand: DateTime.now(),
    );
  }

  /// Wie schnell man im Schnitt wirklich vorankommt.
  ///
  /// Eine feste Zahl geht nicht: zwei Kilometer durch die Stadt sind etwas
  /// anderes als hundert ueber die Autobahn. Das Tempo waechst deshalb mit
  /// der Entfernung und laeuft gegen [_tempoMax] — eine weiche Kurve statt
  /// Stufen, sonst springt die Fahrzeit an den Stufenraendern.
  static const double _tempoMin = 18.0;
  static const double _tempoMax = 85.0;
  static const double _halbwert = 18.0;

  @visibleForTesting
  static double tempoBei(double luftlinieKm,
      [Fortbewegung mittel = Fortbewegung.auto]) {
    // Zu Fuss und mit dem Rad ist man gleichmaessig schnell: die Kurve
    // waere dort falsch, denn zwanzig Kilometer zu Fuss gehen nicht
    // schneller als zwei.
    final fest = mittel.tempo;
    if (fest != null) return fest;
    final km = math.max(0.0, luftlinieKm);
    return _tempoMin + (_tempoMax - _tempoMin) * km / (km + _halbwert);
  }

  /// Immer aufgerundet: zu frueh losfahren kostet Wartezeit, zu spaet
  /// kostet den Termin.
  @visibleForTesting
  static int geschaetzteMinuten(double luftlinieKm,
      [Fortbewegung mittel = Fortbewegung.auto]) {
    final km = math.max(0.0, luftlinieKm) * mittel.umweg;
    final stunden = km / tempoBei(luftlinieKm, mittel);
    return mittel.grundminuten + (stunden * 60).ceil();
  }

  static int _aufMinuten(double sekunden) =>
      math.max(1, (sekunden / 60).ceil());
}
