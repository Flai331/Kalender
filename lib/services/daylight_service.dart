import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:kalender/models/sonnenlauf.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';

class DaylightService {
  static double? _cachedLat;
  static double? _cachedLng;
  static DateTime? _cacheTime;

  /// Ob der Farbverlauf im Kalender gezeigt wird.
  ///
  /// Die Einstellungen sind ein Reiter neben der Wochenansicht, nicht ein
  /// Blatt darueber: die Ansicht wird also nicht neu aufgebaut, wenn man
  /// zurueckwechselt. Darum haengt sie hier dran.
  static final sonneAn = ValueNotifier<bool>(true);

  static const sonneKey = 'week_sonne';

  static Future<void> setSonneAn(bool an) async {
    sonneAn.value = an;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(sonneKey, an);
  }

  static int fallbackSunriseHour = 6;
  static int fallbackSunsetHour = 20;

  static Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    fallbackSunriseHour = prefs.getInt('daylight_sunrise') ?? 6;
    fallbackSunsetHour = prefs.getInt('daylight_sunset') ?? 20;
    sonneAn.value = prefs.getBool(sonneKey) ?? true;
    // Der zuletzt bekannte Standort ueberdauert den Neustart. Sonst stuende
    // der Kalender nach jedem Start erst einmal ohne Sonne da, bis das GPS
    // antwortet \u2014 und in der Wohnung antwortet es manchmal gar nicht.
    final lat = prefs.getDouble(_latKey);
    final lng = prefs.getDouble(_lngKey);
    if (lat != null && lng != null && _cachedLat == null) {
      _cachedLat = lat;
      _cachedLng = lng;
    }
  }

  static const _latKey = 'daylight_lat';
  static const _lngKey = 'daylight_lng';

  /// Merkt sich den Standort grob \u2014 auf drei Nachkommastellen, rund
  /// hundert Meter. Genauer braucht es die Sonne nicht, und es steht in den
  /// Einstellungen der App, nicht auf einem Server.
  static Future<void> _merkeStandort(double lat, double lng) async {
    _cachedLat = lat;
    _cachedLng = lng;
    _cacheTime = DateTime.now();
    _laeufe.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_latKey, double.parse(lat.toStringAsFixed(3)));
      await prefs.setDouble(_lngKey, double.parse(lng.toStringAsFixed(3)));
    } catch (_) {
      // Ohne Merken geht es auch, nur eben nicht ueber den Neustart.
    }
  }

  /// Fuer Tests: alles zuruecksetzen.
  static void zuruecksetzenFuerTests() {
    _cachedLat = null;
    _cachedLng = null;
    _cacheTime = null;
    _laeufe.clear();
  }

  /// Setzt den Standort von Hand \u2014 fuer Tests und fuer den Fall, dass
  /// er aus einer anderen Quelle kommt.
  static void standortSetzen(double lat, double lng) {
    _cachedLat = lat;
    _cachedLng = lng;
    _cacheTime = DateTime.now();
    _laeufe.clear();
  }

  static bool get hatStandort => _cachedLat != null;

  static Future<void> saveSettings(int sunrise, int sunset) async {
    fallbackSunriseHour = sunrise;
    fallbackSunsetHour = sunset;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('daylight_sunrise', sunrise);
    await prefs.setInt('daylight_sunset', sunset);
  }

  static Future<(int, int)> getDaylightWindow(DateTime day) async {
    final pos = await _getPosition();
    if (pos == null) {
      // Kein frischer GPS — Cache verwenden falls vorhanden
      if (_cachedLat != null) {
        return _calculate(_cachedLat!, _cachedLng!, day);
      }
      return (fallbackSunriseHour * 60, fallbackSunsetHour * 60);
    }
    unawaited(_merkeStandort(pos.latitude, pos.longitude));
    return _calculate(pos.latitude, pos.longitude, day);
  }

  static (int, int) getDaylightWindowSync(DateTime day) {
    if (_cachedLat == null) {
      return (fallbackSunriseHour * 60, fallbackSunsetHour * 60);
    }
    return _calculate(_cachedLat!, _cachedLng!, day);
  }

  static Future<void> prefetchLocation() async {
    if (_cachedLat != null &&
        _cacheTime != null &&
        DateTime.now().difference(_cacheTime!).inHours < 1) {
      return;
    }
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
      ).timeout(const Duration(seconds: 5));
      await _merkeStandort(pos.latitude, pos.longitude);
    } catch (_) {
      // Fallback bleibt aktiv
    }
  }

  static Future<Position?> _getPosition() async {
    if (_cachedLat != null &&
        _cacheTime != null &&
        DateTime.now().difference(_cacheTime!).inHours < 1) {
      return null;
    }
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.low),
      ).timeout(const Duration(seconds: 5));
    } catch (_) {
      return null;
    }
  }

  /// Der ganze Lauf eines Tages, fuer den Farbverlauf im Kalender.
  ///
  /// `null`, solange kein Standort bekannt ist: lieber keine Sonne zeigen
  /// als eine erfundene. Die Ersatzzeiten aus den Einstellungen gelten nur
  /// fuer To-dos, die Tageslicht brauchen \u2014 dort ist eine grobe Angabe
  /// besser als gar keine, hier waere sie eine Luege im Bild.
  static Sonnenlauf? sonnenlauf(DateTime tag) {
    if (_cachedLat == null) return null;
    final lat = _cachedLat!;
    final lng = _cachedLng!;
    final schluessel = '${tag.year}-${tag.month}-${tag.day}'
        '|${lat.toStringAsFixed(2)}|${lng.toStringAsFixed(2)}';
    final gemerkt = _laeufe[schluessel];
    if (gemerkt != null) return gemerkt;

    final tagsueber = _grenzen(lat, lng, tag, 90.833);
    final daemmerung = _grenzen(lat, lng, tag, 96.0);
    final licht = _grenzen(lat, lng, tag, 102.0);
    final lauf = Sonnenlauf(
      aufgang: tagsueber.von,
      untergang: tagsueber.bis,
      daemmerungAb: daemmerung.von,
      daemmerungBis: daemmerung.bis,
      erstesLicht: licht.von,
      letztesLicht: licht.bis,
      durchgehendHell: tagsueber.immerOben,
      durchgehendDunkel: daemmerung.immerUnten,
    );
    // Ein Tag je Spalte, eine Woche je Ansicht: die Karte bleibt winzig,
    // wird aber bei jedem Bildlauf abgefragt.
    if (_laeufe.length > 60) _laeufe.clear();
    _laeufe[schluessel] = lauf;
    return lauf;
  }

  static final Map<String, Sonnenlauf> _laeufe = {};

  /// Wann die Sonne den Winkel `zenitGrad` durchlaeuft, in Minuten nach
  /// Mitternacht Ortszeit.
  ///
  /// 90.833° ist der Augenblick, in dem der obere Rand den Horizont
  /// beruehrt (der halbe Sonnendurchmesser plus die Brechung der Luft),
  /// 96° das Ende der buergerlichen Daemmerung \u2014 da reicht das Licht
  /// gerade noch zum Lesen draussen.
  ///
  /// Noerdlich des Polarkreises erreicht sie den Winkel im Sommer nie
  /// (`immerOben`) und im Winter nicht (`immerUnten`); dann gibt es keine
  /// Zeiten, nur den Zustand.
  static ({int? von, int? bis, bool immerOben, bool immerUnten}) _grenzen(
      double lat, double lng, DateTime date, double zenitGrad) {
    final n =
        date.toUtc().difference(DateTime.utc(2000, 1, 1, 12)).inDays.toDouble();
    final L = (280.460 + 0.9856474 * n) % 360;
    final g = (357.528 + 0.9856003 * n) % 360 * math.pi / 180;
    final lambda =
        (L + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g)) * math.pi / 180;
    final eps = 23.439 * math.pi / 180;
    final sinDec = math.sin(eps) * math.sin(lambda);
    final dec = math.asin(sinDec);
    final latRad = lat * math.pi / 180;
    final cosH = (math.cos(zenitGrad * math.pi / 180) -
            math.sin(latRad) * sinDec) /
        (math.cos(latRad) * math.cos(dec));
    if (cosH < -1) {
      return (von: null, bis: null, immerOben: true, immerUnten: false);
    }
    if (cosH > 1) {
      return (von: null, bis: null, immerOben: false, immerUnten: true);
    }
    final H = math.acos(cosH) * 180 / math.pi;
    final eqTime = (L - lambda * 180 / math.pi) / 15.0;
    final lonOffset = lng / 15.0 * 60;
    final mittag =
        720 - lonOffset - eqTime * 60 + date.timeZoneOffset.inMinutes;
    return (
      von: (mittag - H * 4).round().clamp(0, 24 * 60 - 1),
      bis: (mittag + H * 4).round().clamp(0, 24 * 60 - 1),
      immerOben: false,
      immerUnten: false,
    );
  }

  /// NOAA vereinfachter Sonnenauf/-untergang-Algorithmus. Genauigkeit ±1 Min.
  static (int, int) _calculate(double lat, double lng, DateTime date) {
    final n = date.toUtc().difference(DateTime.utc(2000, 1, 1, 12)).inDays.toDouble();
    final L = (280.460 + 0.9856474 * n) % 360;
    final g = (357.528 + 0.9856003 * n) % 360 * math.pi / 180;
    final lambda = (L + 1.915 * math.sin(g) + 0.020 * math.sin(2 * g)) * math.pi / 180;
    final eps = 23.439 * math.pi / 180;
    final sinDec = math.sin(eps) * math.sin(lambda);
    final dec = math.asin(sinDec);
    final latRad = lat * math.pi / 180;
    final cosH = (math.cos(90.833 * math.pi / 180) - math.sin(latRad) * sinDec) /
        (math.cos(latRad) * math.cos(dec));
    if (cosH < -1) return (0, 24 * 60);      // Mitternachtssonne
    if (cosH > 1) return (0, 0); // Polarnacht: kein Tageslicht
    final H = math.acos(cosH) * 180 / math.pi;
    final eqTime = (L - lambda * 180 / math.pi) / 15.0;
    final utcOffsetMin = date.timeZoneOffset.inMinutes;
    final lonOffset = lng / 15.0 * 60;
    final noon = 720 - lonOffset - eqTime * 60 + utcOffsetMin;
    final rise = (noon - H * 4).round().clamp(0, 24 * 60 - 1);
    final set = (noon + H * 4).round().clamp(0, 24 * 60 - 1);
    return (rise, set);
  }
}
