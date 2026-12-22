import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/calendar_event.dart';
import 'travel_service.dart';

/// Darf ein To-do in diesen Termin hinein?
///
/// Bis 12/2026 entschied das allein der **Kalender**: ein importierter
/// Termin blockierte den Zeitraum, solange man nicht den ganzen Kalender
/// freigab. Wer ein To-do neben einen einzelnen Termin legen wollte, stand
/// vor der Wahl, entweder gar nichts zu verschieben oder die Schranke fuer
/// alle Termine dieses Kalenders aufzumachen. Jetzt entscheidet es der
/// Termin — und wer nichts einstellt, bekommt weiter, was der Kalender sagt.
///
/// Drei Ebenen, die genauere gewinnt:
///
///   1. der einzelne Termin
///   2. die Serie — bei importierten Terminen alle Vorkommen mit derselben
///      UID
///   3. der Kalender (`IcsSource.allowTodoDrop`, beim eigenen immer ja)
///
/// Die Werte liegen hier und nicht am Termin, aus demselben Grund wie die
/// Fahrzeiten im [TravelService]: ein importierter Termin wird bei jedem
/// Abruf neu aus dem Abonnement gelesen, ein Schreiben daran waere beim
/// naechsten Abruf weg. So bleibt er am Abonnement und folgt weiter
/// Verschiebungen aus dem fremden Kalender.
///
/// Geladen wird einmal beim Start, damit [darfHinein] ohne await auskommt:
/// es wird beim Ziehen und beim Zeichnen gebraucht.
class TodoFreigabe {
  static const String _serienKey = 'todo_drop_series';
  static const String _termineKey = 'todo_drop_events';

  static Map<String, bool> _serien = {};
  static Map<String, bool> _termine = {};
  static bool _geladen = false;

  /// Zaehlt bei jeder Aenderung hoch. Die Wochenansicht hoert darauf und
  /// zeichnet neu.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static bool get istGeladen => _geladen;

  // ── Laden und Speichern ────────────────────────────────────

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _serien = _decode(prefs.getString(_serienKey));
    _termine = _decode(prefs.getString(_termineKey));
    _geladen = true;
    revision.value++;
  }

  /// Nur fuer Tests: setzt den Speicher auf einen bekannten Stand.
  @visibleForTesting
  static void resetForTesting() {
    _serien = {};
    _termine = {};
    _geladen = false;
  }

  static Map<String, bool> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final gelesen = jsonDecode(raw);
      if (gelesen is! Map) return {};
      final out = <String, bool>{};
      gelesen.forEach((schluessel, wert) {
        if (wert is bool) out['$schluessel'] = wert;
      });
      return out;
    } catch (_) {
      // Eine unlesbare Einstellung darf die App nicht aufhalten.
      return {};
    }
  }

  static Future<void> _store(String key, Map<String, bool> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(map));
    revision.value++;
  }

  /// `null` heisst „nichts eingestellt" und wird deshalb nicht behalten —
  /// sonst waechst die Einstellung mit jedem Zuruecksetzen weiter.
  static void _put(Map<String, bool> map, String schluessel, bool? wert) {
    if (wert == null) {
      map.remove(schluessel);
    } else {
      map[schluessel] = wert;
    }
  }

  // ── Was eingestellt ist ────────────────────────────────────

  /// Was an diesem einen Termin steht. `null` = nichts, es gilt die Ebene
  /// darunter.
  static bool? fuerTermin(String eventId) => _termine[eventId];

  static bool? fuerSerie(String serienSchluessel) =>
      _serien[serienSchluessel];

  static Future<void> setTermin(String eventId, bool? wert) async {
    _put(_termine, eventId, wert);
    await _store(_termineKey, _termine);
  }

  static Future<void> setSerie(String serienSchluessel, bool? wert) async {
    _put(_serien, serienSchluessel, wert);
    await _store(_serienKey, _serien);
  }

  // ── Die Kette ──────────────────────────────────────────────

  /// Die Entscheidung. [kalender] ist, was der Kalender des Termins sagt —
  /// die Wochenansicht kennt die Quellen, dieser Dienst nicht.
  static bool darfHinein(CalendarEvent event, {required bool kalender}) {
    // Ein Termin, der nur zur Kenntnis dasteht, verbietet gar nichts: er
    // nimmt an der Planung ueberhaupt nicht teil.
    if (event.infoOnly) return true;
    final eigen = fuerTermin(event.id);
    if (eigen != null) return eigen;
    return geerbt(event, kalender: kalender, serienEbene: false);
  }

  /// Was gelten wuerde, wenn auf der gewaehlten Ebene nichts stuende — fuer
  /// die Zeile „Vorgabe: …" im Dialog.
  ///
  /// Auf der Serien-Ebene ist das der Kalender, am einzelnen Termin erst die
  /// Serie und dann der Kalender.
  static bool geerbt(CalendarEvent event,
      {required bool kalender, required bool serienEbene}) {
    if (serienEbene) return kalender;
    final serie = TravelService.seriesKeyOf(event);
    if (serie != null) {
      final wert = fuerSerie(serie);
      if (wert != null) return wert;
    }
    return kalender;
  }

  /// Steht zu diesem Termin oder seiner Serie etwas Eigenes?
  static bool hatEigenes(CalendarEvent event) {
    if (fuerTermin(event.id) != null) return true;
    final serie = TravelService.seriesKeyOf(event);
    return serie != null && fuerSerie(serie) != null;
  }
}
