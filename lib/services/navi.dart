import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../models/fortbewegung.dart';
import 'fahrtplaner.dart';
import 'feedback_service.dart';
import 'geo_service.dart';

/// Ein Halt unterwegs, so wie die Karte ihn braucht.
///
/// Mit Punkt faehrt man genau dorthin; ohne ihn sucht Maps die Adresse -
/// dasselbe, was die App beim Rechnen auch tut.
typedef Haltepunkt = ({GeoPoint? punkt, String adresse});

extension HaltepunktLink on Haltepunkt {
  /// Koordinaten, wenn es sie gibt - die sind eindeutig.
  String get fuerLink => punkt == null
      ? adresse.trim()
      : '${punkt!.latitude.toStringAsFixed(6)},'
          '${punkt!.longitude.toStringAsFixed(6)}';
}

/// Wie die Navigation gestartet wird.
enum NaviArt {
  /// Gleich losfuehren, in Google Maps (`google.navigation:`).
  google,

  /// Android fragen lassen, welche App es sein soll (`geo:`).
  fragen,
}

/// Vom Termin in die Navigation.
///
/// Die Adresse steht ohnehin am Termin - daraus wird die Fahrzeit
/// gerechnet. Dann soll man von dort auch losfahren koennen, ohne sie
/// irgendwo abzuschreiben.
///
/// Hat der Fahrtplaner fuer diesen Termin schon einen Punkt gerechnet, geht
/// der vor: er ist derselbe, mit dem die App die Fahrzeit gerechnet hat -
/// die Navigation fuehrt dann garantiert dorthin und nicht zu einer zweiten
/// Deutung derselben Adresse.
class Navi {
  const Navi._();

  /// Welche Art zu starten eingestellt ist.
  static const String prefArt = 'navi_art';

  /// Nur fuer Tests: statt wirklich eine App aufzumachen.
  static Future<bool> Function(Uri uri)? starter;

  static Future<NaviArt> art() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(prefArt) == 'fragen'
        ? NaviArt.fragen
        : NaviArt.google;
  }

  static Future<void> setArt(NaviArt a) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefArt, a == NaviArt.fragen ? 'fragen' : 'google');
  }

  /// Der gerechnete Punkt zu einer Kennung - aber nur, wenn er zu dieser
  /// Adresse gehoert. Sonst fuehrte eine alte Zahl ans alte Ziel.
  static GeoPoint? punkt(String id, String? adresse) {
    final g = Fahrtplaner.fuer(id);
    if (g == null) return null;
    final a = adresse?.trim() ?? '';
    if (a.isNotEmpty && g.adresse.trim() != a) return null;
    return g.nach;
  }

  /// Der Link in die Navigations-App. Reine Rechnung, darum leicht zu
  /// pruefen. Null, wenn es nichts anzufahren gibt.
  static Uri? link({
    String? adresse,
    GeoPoint? punkt,
    String? name,
    NaviArt art = NaviArt.google,
  }) {
    final a = adresse?.trim() ?? '';
    if (punkt == null && a.isEmpty) return null;
    final ort = punkt == null
        ? null
        : '${punkt.latitude.toStringAsFixed(6)},'
            '${punkt.longitude.toStringAsFixed(6)}';
    if (art == NaviArt.google) {
      // Startet in Google Maps gleich die Fuehrung, ohne Umweg ueber die
      // Kartenansicht.
      return Uri.parse('google.navigation:q=${ort ?? Uri.encodeComponent(a)}');
    }
    // Mit "geo:" sucht Android selbst eine App aus - wer lieber mit einer
    // anderen faehrt, bekommt sie zur Auswahl.
    final titel = (name ?? '').trim();
    if (ort != null) {
      final klammer = titel.isEmpty ? '' : '(${Uri.encodeComponent(titel)})';
      return Uri.parse('geo:$ort?q=$ort$klammer');
    }
    return Uri.parse('geo:0,0?q=${Uri.encodeComponent(a)}');
  }

  /// Der Weg ueber Google Maps - und der einzige mit Zwischenstopps.
  ///
  /// `google.navigation:` kennt nur **ein** Ziel. Wer unterwegs irgendwo
  /// halten will, braucht diesen Link: Maps zeigt die ganze Route, und man
  /// tippt dort einmal auf "Start".
  ///
  /// Er ist zugleich der Rueckfall, wenn keine App den direkten Link nimmt.
  static Uri netz({
    String? adresse,
    GeoPoint? punkt,
    List<Haltepunkt> zwischen = const [],
    Fortbewegung mittel = Fortbewegung.auto,
  }) {
    final ziel = punkt != null
        ? '${punkt.latitude},${punkt.longitude}'
        : (adresse ?? '').trim();
    // Google nimmt im Link hoechstens neun Zwischenstopps.
    final halte = zwischen.take(9).map((h) => h.fuerLink).toList();
    final wegpunkte = halte.map(Uri.encodeComponent).join('|');
    return Uri.parse('https://www.google.com/maps/dir/?api=1'
        '&destination=${Uri.encodeComponent(ziel)}'
        '${halte.isEmpty ? '' : '&waypoints=$wegpunkte'}'
        '&travelmode=${mittel.maps}');
  }

  /// Hoechstens so viele Zwischenstopps nimmt der Link.
  static const int hoechstensHalte = 9;

  /// Macht die Navigation auf. Wirft nie; false heisst "ging nicht".
  static Future<bool> starten({
    String? adresse,
    GeoPoint? punkt,
    String? name,
    List<Haltepunkt> zwischen = const [],
    Fortbewegung mittel = Fortbewegung.auto,
  }) async {
    // Mit Stopps gibt es nur einen Weg: die Karte mit der ganzen Route.
    if (zwischen.isNotEmpty) {
      final auf = starter ?? _auf;
      try {
        return await auf(netz(
            adresse: adresse,
            punkt: punkt,
            zwischen: zwischen,
            mittel: mittel));
      } catch (e) {
        FeedbackService.log('Navigation mit Stopps ging nicht: $e');
        return false;
      }
    }
    final ziel = link(
        adresse: adresse, punkt: punkt, name: name, art: await art());
    if (ziel == null) return false;
    final auf = starter ?? _auf;
    try {
      if (await auf(ziel)) return true;
    } catch (e) {
      FeedbackService.log('Navigation ($ziel) ging nicht: $e');
    }
    // Kein Kartendienst auf dem Geraet, oder er mag den Link nicht:
    // dann eben im Browser, statt gar nichts zu tun.
    try {
      return await auf(netz(adresse: adresse, punkt: punkt, mittel: mittel));
    } catch (e) {
      FeedbackService.log('Navigation im Browser ging auch nicht: $e');
      return false;
    }
  }

  static Future<bool> _auf(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);
}
