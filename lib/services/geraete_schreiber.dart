import 'dart:convert';

import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/calendar_event.dart';

/// Schreibt die eigenen Termine in **einen** Kalender des Handys.
///
/// Damit steht, was man hier plant, auch in der Kalender-App, auf der Uhr
/// und im Auto. Nur in einen einzigen, vom Menschen gewaehlten Kalender:
/// mehrere waeren ein Verteilproblem ohne Gewinn, und in einen fremden
/// Dienstplan zu schreiben waere dreist.
///
/// **Nur in eine Richtung.** Was in der Kalender-App geaendert wird, kommt
/// nicht zurueck \u2014 sonst muesste die App entscheiden, welche von zwei
/// Fassungen gilt, und das kann sie nicht wissen. Der Handy-Kalender ist
/// hier ein Schaufenster, keine zweite Datenbank.
///
/// Was hinuebergeschrieben wurde, steht in einer Tabelle neben den
/// Terminen (Kennung hier \u2192 Kennung dort). Sie ist aus zwei Gruenden
/// noetig: zum Aendern und Loeschen braucht es die Kennung drueben, und
/// beim Lesen desselben Kalenders muss die App ihre eigenen Termine
/// wiedererkennen \u2014 sonst stuende jeder zweimal da, einmal als eigener
/// und einmal als importierter.
/// Was von einem Termin drueben zaehlt, um ihn wiederzufinden.
typedef Drueben = ({String id, String titel, DateTime start});

class GeraeteSchreiber {
  static const String zielKey = 'geraete_ziel_kalender';
  static const String zielNameKey = 'geraete_ziel_name';
  static const String paareKey = 'geraete_geschriebene';

  static String? _ziel;
  static String? _zielName;
  static Map<String, String> _paare = {};
  static Set<String> _drueben = {};

  /// Zaehlt hoch, wenn sich das Ziel aendert.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// In welchen Kalender geschrieben wird. Null heisst: in keinen.
  static String? get ziel => _ziel;

  /// Wie er heisst — die Kennung sagt keinem Menschen etwas.
  ///
  /// Steht hier und nicht in den Einstellungen, damit niemand den
  /// Kalenderspeicher fragen muss, nur um eine Zeile zu beschriften.
  static String? get zielName => _zielName;

  static bool get an => _ziel != null;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _ziel = prefs.getString(zielKey);
    _zielName = prefs.getString(zielNameKey);
    _paare = _lesen(prefs.getString(paareKey));
    _drueben = _paare.values.toSet();
  }

  @visibleForTesting
  static void resetForTesting() {
    _ziel = null;
    _zielName = null;
    _paare = {};
    _drueben = {};
    anlegenHaken = null;
    aendernHaken = null;
    loeschenHaken = null;
    lesenHaken = null;
  }

  static Map<String, String> _lesen(String? roh) {
    if (roh == null || roh.isEmpty) return {};
    try {
      final map = jsonDecode(roh);
      if (map is! Map) return {};
      return {
        for (final e in map.entries)
          if (e.value is String) '${e.key}': e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _sichern() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(paareKey, jsonEncode(_paare));
    _drueben = _paare.values.toSet();
  }

  /// Stellt das Ziel ein. Null schaltet das Schreiben ab.
  ///
  /// Die Tabelle bleibt stehen: wer wieder einschaltet, soll nicht lauter
  /// zweite Kopien bekommen. Beim Wechsel auf einen **anderen** Kalender
  /// wird sie geleert \u2014 die Kennungen von drueben gelten dort nicht.
  static Future<void> setZiel(String? kalenderId, {String? name}) async {
    final vorher = _ziel;
    _ziel = kalenderId;
    _zielName = kalenderId == null ? null : name;
    final prefs = await SharedPreferences.getInstance();
    if (kalenderId == null) {
      await prefs.remove(zielKey);
      await prefs.remove(zielNameKey);
    } else {
      await prefs.setString(zielKey, kalenderId);
      if (name == null) {
        await prefs.remove(zielNameKey);
      } else {
        await prefs.setString(zielNameKey, name);
      }
      if (vorher != null && vorher != kalenderId) {
        _paare = {};
        await _sichern();
      }
    }
    revision.value++;
  }

  /// Die Kennung drueben zu einem eigenen Termin, falls er dort steht.
  static String? geraeteId(String appId) => _paare[appId];

  /// Steht dieser Termin aus dem Kalenderspeicher von uns?
  ///
  /// Wird beim Lesen gebraucht: wer in denselben Kalender schreibt, den er
  /// auch abonniert hat, saehe seine Termine sonst doppelt.
  static bool istEigen(String geraeteId) => _drueben.contains(geraeteId);

  /// Wie viele Termine die App drueben stehen hat.
  static int get anzahlGeschrieben => _paare.length;

  /// Ein Schluessel aus Titel und Beginn, auf die Minute genau.
  ///
  /// Kleingeschrieben und ohne Rand: derselbe Termin kommt aus einem
  /// Exchange-Server nicht immer buchstabengleich zurueck.
  static String _schluessel(String titel, DateTime start) {
    final m = start.minute.toString().padLeft(2, '0');
    final h = start.hour.toString().padLeft(2, '0');
    return '${titel.trim().toLowerCase()}@'
        '${start.year}-${start.month}-${start.day}T$h:$m';
  }

  /// Nimmt aus den importierten Terminen heraus, was die App selbst
  /// hinuebergeschrieben hat.
  ///
  /// Die Kennung allein reicht dafuer nicht. Wer in seinen Outlook-Kalender
  /// schreibt, bekommt den Termin auf drei Wegen zurueck, und nur auf einem
  /// davon traegt er noch die Kennung von damals:
  ///
  /// * aus dem Kalenderspeicher des Handys — dort passt sie ([istEigen]),
  /// * aus einem **Abonnement** desselben Kalenders (webcal/ICS) — dort
  ///   heisst er `ics_<Hash>`,
  /// * aus dem Kalenderspeicher, nachdem der Server die Zeile ersetzt hat
  ///   — dann hat er eine neue Kennung bekommen.
  ///
  /// Darum wird hier nach Titel und Beginn verglichen, und nur bei Terminen,
  /// die die App wirklich hinuebergeschrieben hat: ein fremder Termin, der
  /// zufaellig gleich heisst und gleich anfaengt, ist ohnehin derselbe.
  static List<CalendarEvent> ohneZurueckgekommene(
      List<CalendarEvent> importiert, List<CalendarEvent> eigene) {
    if (_paare.isEmpty) return importiert;
    final meine = <String>{
      for (final e in eigene)
        if (_paare.containsKey(e.id)) _schluessel(e.title, e.startTime),
    };
    if (meine.isEmpty) return importiert;
    return importiert
        .where((e) => !meine.contains(_schluessel(e.title, e.startTime)))
        .toList();
  }

  /// Sucht im Zielkalender nach Kopien desselben Termins und nimmt die
  /// ueberzaehligen weg. Gibt zurueck, wie viele es waren.
  ///
  /// Fuers Aufraeumen nach dem Fehler, bei dem jedes Speichern eine neue
  /// Kopie anlegte: die Kennungen der alten Kopien kennt niemand mehr, nur
  /// ihr Titel und ihr Beginn verraten sie.
  static Future<int> doppelteAufraeumen(Iterable<CalendarEvent> eigene) async {
    if (_ziel == null) return 0;
    final meine = eigene.where(gehoertHinueber).toList();
    if (meine.isEmpty) return 0;

    var von = meine.first.startTime;
    var bis = meine.first.startTime;
    for (final e in meine) {
      if (e.startTime.isBefore(von)) von = e.startTime;
      if (e.startTime.isAfter(bis)) bis = e.startTime;
    }
    final da = await _lesenDrueben(von, bis);
    if (da.isEmpty) return 0;

    var zahl = 0;
    for (final e in meine) {
      final treffer = da[_schluessel(e.title, e.startTime)];
      if (treffer == null || treffer.length < 2) continue;
      // Einer bleibt stehen: der aus der Tabelle, sonst der erste.
      final bleibt = treffer.firstWhere(_drueben.contains,
          orElse: () => treffer.first);
      for (final id in treffer) {
        if (id == bleibt) continue;
        try {
          await (loeschenHaken ?? _loeschen)(id);
          zahl++;
        } catch (_) {
          // Steht er drueben nicht mehr, ist das Ziel erreicht.
        }
      }
      if (_paare[e.id] != bleibt) {
        _paare[e.id] = bleibt;
        await _sichern();
      }
    }
    return zahl;
  }

  /// Nimmt alles wieder weg, was die App drueben angelegt hat.
  ///
  /// Fuer den Moment, in dem der Mensch das Schreiben abschaltet oder den
  /// Kalender wechselt: sonst blieben die Kopien fuer immer dort stehen,
  /// veralten still und tauchen als fremde Termine wieder auf.
  static Future<int> alleLoeschen() async {
    final ids = _paare.keys.toList();
    var zahl = 0;
    for (final appId in ids) {
      final drueben = _paare[appId];
      if (drueben == null) continue;
      try {
        await (loeschenHaken ?? _loeschen)(drueben);
        zahl++;
      } catch (_) {
        // Weg ist weg: steht er drueben nicht mehr, ist das Ziel erreicht.
        zahl++;
      }
      _paare.remove(appId);
    }
    await _sichern();
    return zahl;
  }

  /// Gehoert dieser Termin ueberhaupt hinueber?
  ///
  /// Nur eigene: ein importierter steht in seinem Kalender schon, und ihn
  /// zu kopieren hiesse, ihn zweimal zu haben.
  static bool gehoertHinueber(CalendarEvent e) => e.source == 'app';

  /// Was im Zielkalender rund um [start] schon steht: Schluessel →
  /// Kennungen.
  ///
  /// Mit einem Tag Luft nach beiden Seiten: der Server kann die Zeitzone
  /// anders ausdruecken, und ein ganztaegiger Termin faengt drueben auch
  /// mal eine Stunde frueher an.
  static Future<Map<String, List<String>>> _lesenDrueben(
      DateTime von, DateTime bis) async {
    final kalender = _ziel;
    if (kalender == null) return const {};
    try {
      final liste = await (lesenHaken ?? _vonDrueben)(kalender,
          von.subtract(const Duration(days: 1)),
          bis.add(const Duration(days: 1)));
      final out = <String, List<String>>{};
      for (final e in liste) {
        out.putIfAbsent(_schluessel(e.titel, e.start), () => []).add(e.id);
      }
      return out;
    } catch (_) {
      // Ohne Leserecht bleibt es beim Anlegen — schlimmstenfalls eine
      // Kopie zu viel, aber kein Absturz.
      return const {};
    }
  }

  /// Steht dieser Termin drueben vielleicht schon?
  ///
  /// Der Fall, der die Doppelten machte: Exchange ersetzt die Zeile, die
  /// die App angelegt hat, durch seine eigene. Die gemerkte Kennung geht
  /// damit ins Leere, und jedes weitere Speichern legte eine neue Kopie an.
  /// Darum wird erst nachgesehen und nur angelegt, was wirklich fehlt.
  static Future<String?> _findeDrueben(CalendarEvent event) async {
    final da = await _lesenDrueben(event.startTime, event.startTime);
    final treffer = da[_schluessel(event.title, event.startTime)];
    if (treffer == null || treffer.isEmpty) return null;
    // Steht einer davon schon in der Tabelle, ist es der.
    for (final id in treffer) {
      if (_drueben.contains(id)) return id;
    }
    return treffer.first;
  }

  /// Schreibt [event] in den Zielkalender \u2014 oder aendert ihn dort.
  ///
  /// Wirft nie: ein Termin, der nicht hinuebergeschrieben werden konnte,
  /// ist aergerlich, aber kein Grund, das Speichern scheitern zu lassen.
  /// Gibt zurueck, ob es geklappt hat.
  static Future<bool> schreiben(CalendarEvent event) async {
    final kalender = _ziel;
    if (kalender == null || !gehoertHinueber(event)) return false;
    final ende = event.endTime.isAfter(event.startTime)
        ? event.endTime
        : event.startTime.add(const Duration(minutes: 30));

    // 1. Die gemerkte Kennung.
    final alt = _paare[event.id];
    if (alt != null) {
      try {
        await _aendern(alt, event, ende);
        return true;
      } catch (_) {
        // Sie geht ins Leere: von Hand geloescht, oder der Server hat die
        // Zeile ersetzt. Weiter mit Schritt 2.
      }
    }

    // 2. Nachsehen, ob er drueben unter anderer Kennung schon steht.
    final gefunden = await _findeDrueben(event);
    if (gefunden != null && gefunden != alt) {
      try {
        await _aendern(gefunden, event, ende);
        _paare[event.id] = gefunden;
        await _sichern();
        return true;
      } catch (_) {
        // Dann eben anlegen.
      }
    }

    // 3. Wirklich neu.
    try {
      final neu = await _anlegen(kalender, event, ende);
      _paare[event.id] = neu;
      await _sichern();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Nimmt einen Termin drueben wieder weg.
  static Future<void> loeschen(String appId) async {
    final drueben = _paare[appId];
    if (drueben == null) return;
    try {
      await (loeschenHaken ?? _loeschen)(drueben);
    } catch (_) {
      // Weg ist weg: steht er drueben nicht mehr, ist das Ziel erreicht.
    }
    _paare.remove(appId);
    await _sichern();
  }

  /// Schreibt alles auf einmal hinueber und sagt, wie viele es wurden.
  ///
  /// Fuer den Moment, in dem der Mensch das Schreiben einschaltet: die
  /// Termine, die er schon hat, sollen nicht erst beim naechsten Bearbeiten
  /// drueben auftauchen.
  static Future<int> alleSchreiben(Iterable<CalendarEvent> events) async {
    if (_ziel == null) return 0;
    var zahl = 0;
    for (final e in events.where(gehoertHinueber)) {
      if (await schreiben(e)) zahl++;
    }
    return zahl;
  }

  // ── Naehte fuer die Tests ──────────────────────────────────

  @visibleForTesting
  static Future<String> Function(
      String kalender, CalendarEvent event, DateTime ende)? anlegenHaken;
  @visibleForTesting
  static Future<void> Function(
      String drueben, CalendarEvent event, DateTime ende)? aendernHaken;
  @visibleForTesting
  static Future<void> Function(String drueben)? loeschenHaken;
  @visibleForTesting
  static Future<List<Drueben>> Function(
      String kalender, DateTime von, DateTime bis)? lesenHaken;

  static Future<String> _anlegen(
      String kalender, CalendarEvent event, DateTime ende) {
    final haken = anlegenHaken;
    if (haken != null) return haken(kalender, event, ende);
    return dc.DeviceCalendar.instance.createEvent(
      calendarId: kalender,
      title: event.title.trim().isEmpty ? 'Termin' : event.title.trim(),
      startDate: event.startTime,
      endDate: ende,
      isAllDay: event.isAllDay,
      description: event.description.isEmpty ? null : event.description,
      location: event.address,
    );
  }

  static Future<void> _aendern(
      String drueben, CalendarEvent event, DateTime ende) {
    final haken = aendernHaken;
    if (haken != null) return haken(drueben, event, ende);
    return dc.DeviceCalendar.instance.updateEvent(
      instanceId: drueben,
      title: event.title.trim().isEmpty ? 'Termin' : event.title.trim(),
      startDate: event.startTime,
      endDate: ende,
      isAllDay: event.isAllDay,
      description: event.description.isEmpty
          ? const dc.Patch<String>.clear()
          : dc.Patch<String>.set(event.description),
      location: event.address == null
          ? const dc.Patch<String>.clear()
          : dc.Patch<String>.set(event.address!),
    );
  }

  static Future<void> _loeschen(String drueben) =>
      dc.DeviceCalendar.instance.deleteEvent(instanceId: drueben);

  static Future<List<Drueben>> _vonDrueben(
          String kalender, DateTime von, DateTime bis) async =>
      (await dc.DeviceCalendar.instance
              .listEvents(von, bis, calendarIds: [kalender]))
          .where((e) => e.status != dc.EventStatus.canceled)
          .map((e) => (id: e.eventId, titel: e.title, start: e.startDate))
          .toList();
}
