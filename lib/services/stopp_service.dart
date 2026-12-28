import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/stopp.dart';

/// Die Zwischenstopps zu Terminen und To-dos.
///
/// Sie liegen hier und nicht am Termin, aus demselben Grund wie die
/// An- und Abfahrtszeiten importierter Termine: ein Abo-Termin wird bei
/// jedem Abruf neu gelesen, alles an ihm Geschriebene waere weg. So haengt
/// der Stopp an der Kennung und ueberlebt den naechsten Abruf.
///
/// Geladen wird einmal in den Speicher, damit [fuer] ohne `await` auskommt
/// und in `build` benutzt werden kann.
class StoppService {
  StoppService._();

  static const String prefStopps = 'zwischenstopps';

  static Map<String, List<Stopp>> _je = {};
  static bool _geladen = false;

  /// Zaehlt bei jeder Aenderung hoch - die Ansichten hoeren darauf.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static bool get istGeladen => _geladen;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _je = _aus(prefs.getString(prefStopps));
    _geladen = true;
    revision.value++;
  }

  @visibleForTesting
  static void resetForTesting({Map<String, List<Stopp>>? stopps}) {
    _je = stopps ?? {};
    _geladen = true;
  }

  /// Die Stopps zu einer Kennung - leer, wenn keine da sind.
  static List<Stopp> fuer(String id) => _je[id] ?? const [];

  /// Ob es ueberhaupt welche gibt. Spart der Fahrzeit-Rechnung die Arbeit,
  /// jeden Termin einzeln nachzusehen.
  static bool get leer => _je.isEmpty;

  static Future<void> setzen(String id, List<Stopp> stopps) async {
    // Leere Listen nicht behalten, sonst waechst die Einstellung mit jedem
    // Zuruecksetzen weiter.
    if (stopps.isEmpty) {
      _je.remove(id);
    } else {
      _je[id] = stopps;
    }
    await _sichern();
  }

  static Future<void> hinzufuegen(String id, Stopp stopp) =>
      setzen(id, [...fuer(id), stopp]);

  static Future<void> entfernen(String id, String stoppId) =>
      setzen(id, fuer(id).where((s) => s.id != stoppId).toList());

  static Future<void> aendern(String id, Stopp stopp) => setzen(
      id, fuer(id).map((s) => s.id == stopp.id ? stopp : s).toList());

  /// Merkt einen nachgeschlagenen Punkt am Stopp, damit er nicht jedes Mal
  /// neu gesucht wird.
  static Future<void> punktMerken(
      String id, String stoppId, double lat, double lon) async {
    final liste = fuer(id);
    if (!liste.any((s) => s.id == stoppId)) return;
    await setzen(
        id,
        liste
            .map((s) => s.id == stoppId ? s.copyWith(lat: lat, lon: lon) : s)
            .toList());
  }

  static Future<void> _sichern() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        prefStopps,
        jsonEncode(_je.map(
            (k, v) => MapEntry(k, v.map((s) => s.toJson()).toList()))));
    revision.value++;
  }

  /// Unlesbares bleibt leer: ein kaputter Eintrag soll nicht den Start
  /// verhindern.
  static Map<String, List<Stopp>> _aus(String? roh) {
    if (roh == null || roh.isEmpty) return {};
    try {
      final karte = jsonDecode(roh) as Map<String, dynamic>;
      return karte.map((k, v) => MapEntry(
          k,
          (v as List)
              .map((e) => Stopp.fromJson(e as Map<String, dynamic>))
              .toList()));
    } catch (_) {
      return {};
    }
  }
}
