import 'dart:convert';

import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;
import 'package:flutter/foundation.dart' show ValueNotifier, visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/calendar_event.dart';
import '../models/reichweite.dart';
import 'geraete_kalender_service.dart';

/// Schreibt die eigenen Termine in **einen** Kalender des Handys.
///
/// Damit steht, was man hier plant, auch in der Kalender-App, auf der Uhr
/// und im Auto. Je Termin in genau einen Kalender: in den der Vorgabe aus
/// den Einstellungen, oder in einen eigenen, der am Termin steht
/// ([zielFuer]). Denselben Termin in mehrere zu schreiben hiesse, ihn
/// mehrfach zu haben — es geht um welchen, nicht um wie viele. In einen
/// fremden Dienstplan zu schreiben waere ohnehin dreist, darum stehen nur
/// beschreibbare Kalender zur Wahl.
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
  static const String paareKalenderKey = 'geraete_geschriebene_kal';
  static const String jeTerminKey = 'geraete_ziel_je_termin';

  static String? _ziel;
  static String? _zielName;
  static Map<String, String> _paare = {};
  static Set<String> _drueben = {};

  /// In welchem Kalender die Kopie eines Termins liegt.
  ///
  /// Getrennt von [_paare], damit ein alter Stand ohne diese Angabe weiter
  /// gelesen werden kann: fehlt sie, gilt der Kalender der Vorgabe.
  static Map<String, String> _paareKalender = {};

  /// Wohin ein einzelner Termin geht, wenn nicht in den Vorgabe-Kalender.
  /// Ein leerer Wert heisst: dieser eine gar nicht.
  static Map<String, String> _jeTermin = {};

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
    _paareKalender = _lesen(prefs.getString(paareKalenderKey));
    _jeTermin = _lesen(prefs.getString(jeTerminKey));
    _drueben = _paare.values.toSet();
  }

  @visibleForTesting
  static void resetForTesting() {
    _ziel = null;
    _zielName = null;
    _paare = {};
    _paareKalender = {};
    _jeTermin = {};
    _drueben = {};
    anlegenHaken = null;
    aendernHaken = null;
    loeschenHaken = null;
    serieLoeschenHaken = null;
    serieAendernHaken = null;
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
    await prefs.setString(paareKalenderKey, jsonEncode(_paareKalender));
    _drueben = _paare.values.toSet();
  }

  /// Wohin dieser eine Termin geht. Null heisst: gar nicht.
  ///
  /// Ohne eigene Wahl gilt die Vorgabe — wer nichts einstellt, bekommt
  /// das, was in den Einstellungen steht.
  static String? zielFuer(String appId) {
    final eigen = _jeTermin[appId];
    if (eigen == null) return _ziel;
    return eigen.isEmpty ? null : eigen;
  }

  /// Folgt dieser Termin der Vorgabe?
  static bool folgtVorgabe(String appId) => !_jeTermin.containsKey(appId);

  /// Stellt ein, wohin dieser eine Termin geht.
  ///
  /// `null`: der Vorgabe folgen. Leer: diesen einen gar nicht schreiben.
  /// Umgezogen wird beim naechsten [schreiben] — dort steht, wie die
  /// alte Kopie wegkommt.
  static Future<void> setZielFuer(String appId, String? kalenderId) async {
    if (kalenderId == null) {
      if (!_jeTermin.containsKey(appId)) return;
      _jeTermin.remove(appId);
    } else {
      if (_jeTermin[appId] == kalenderId) return;
      _jeTermin[appId] = kalenderId;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(jeTerminKey, jsonEncode(_jeTermin));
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

  /// Sucht in den Zielkalendern nach Kopien desselben Termins und nimmt die
  /// ueberzaehligen weg. Gibt zurueck, wie viele es waren.
  ///
  /// Fuers Aufraeumen nach dem Fehler, bei dem jedes Speichern eine neue
  /// Kopie anlegte: die Kennungen der alten Kopien kennt niemand mehr, nur
  /// ihr Titel und ihr Beginn verraten sie. Durchsucht wird jeder Kalender,
  /// in den ueberhaupt etwas geht — seit es ein Ziel je Termin gibt,
  /// koennen das mehrere sein.
  static Future<int> doppelteAufraeumen(Iterable<CalendarEvent> eigene) async {
    final meine = eigene.where(gehoertHinueber).toList();
    if (meine.isEmpty) return 0;

    // Je Kalender: wohin welche Termine gehen, und von wann bis wann.
    final nach = <String, List<CalendarEvent>>{};
    for (final e in meine) {
      final ziel = zielFuer(e.id);
      if (ziel == null) continue;
      nach.putIfAbsent(ziel, () => []).add(e);
    }
    if (nach.isEmpty) return 0;

    var zahl = 0;
    for (final eintrag in nach.entries) {
      final liste = eintrag.value;
      var von = liste.first.startTime;
      var bis = liste.first.startTime;
      for (final e in liste) {
        if (e.startTime.isBefore(von)) von = e.startTime;
        if (e.startTime.isAfter(bis)) bis = e.startTime;
      }
      final da = await _lesenDrueben(eintrag.key, von, bis);
      if (da.isEmpty) continue;

      for (final e in liste) {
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
          _merken(e.id, bleibt, eintrag.key);
          await _sichern();
        }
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
      _paareKalender.remove(appId);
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
      String? kalender, DateTime von, DateTime bis) async {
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
  static Future<String?> _findeDrueben(
      String kalender, CalendarEvent event) async {
    final da =
        await _lesenDrueben(kalender, event.startTime, event.startTime);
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
    if (!gehoertHinueber(event)) return false;
    final kalender = zielFuer(event.id);

    // Dieser eine soll gar nicht (mehr) hinueber: steht er noch drueben,
    // kommt er weg. Sonst bliebe eine Kopie stehen, die nicht mehr
    // nachgefuehrt wird.
    if (kalender == null) {
      if (_paare.containsKey(event.id)) await loeschen(event.id);
      return false;
    }

    // Er soll in einen anderen Kalender als bisher: erst dort weg, dann
    // hier neu. Eine Kennung aus dem einen Kalender gilt im anderen nicht.
    final bisher = _paareKalender[event.id];
    if (_paare.containsKey(event.id) && bisher != null && bisher != kalender) {
      await loeschen(event.id);
    }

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
    final gefunden = await _findeDrueben(kalender, event);
    if (gefunden != null && gefunden != alt) {
      try {
        await _aendern(gefunden, event, ende);
        _merken(event.id, gefunden, kalender);
        await _sichern();
        return true;
      } catch (_) {
        // Dann eben anlegen.
      }
    }

    // 3. Wirklich neu.
    try {
      final neu = await _anlegen(kalender, event, ende);
      _merken(event.id, neu, kalender);
      await _sichern();
      return true;
    } catch (_) {
      return false;
    }
  }

  // ── Drueben aendern, wo er liegt ─────────────────────────

  /// Aendert einen Termin **in seinem eigenen** Handy-Kalender.
  ///
  /// Das ist der andere Weg als [schreiben]: dort geht ein eigener Termin
  /// der App in einen gewaehlten Kalender hinueber, hier bleibt ein Termin
  /// des Handys, wo er ist, und wird dort geaendert. Keine Kopie, kein
  /// Ziel, keine Paartabelle — die Kennung steht im Termin selbst.
  ///
  /// Bei einer Wiederholung aus einer Serie aendert das Plugin nur diesen
  /// einen Termin und loest ihn dafuer aus der Serie heraus.
  static Future<bool> druebenAendern(CalendarEvent event,
      {Reichweite reichweite = Reichweite.nurDieser}) async {
    final instanz = GeraeteKalenderService.instanzAus(event.id);
    if (instanz == null) return false;
    final serie = reichweite.trifftSerie &&
        GeraeteKalenderService.istWiederholung(event.id);
    try {
      if (serie) {
        await (serieAendernHaken ?? _serieAendern)(instanz, event, reichweite);
      } else {
        await _aendern(instanz, event, event.endTime);
      }
      return true;
    } catch (_) {
      // Nur lesbar, von Hand geloescht, oder die Kennung ist nach einer
      // Verschiebung nicht mehr gueltig.
      return false;
    }
  }

  /// Nimmt einen Termin aus dem Handy-Kalender weg, in dem er liegt.
  ///
  /// [reichweite] gilt nur fuer eine Wiederholung aus einer Serie: ein
  /// einzelner Termin kennt kein "alle folgenden". Der Aufrufer fragt
  /// vorher (siehe `week/serien_frage.dart`) - hier wird nur ausgefuehrt.
  static Future<bool> druebenEntfernen(String appId,
      {Reichweite reichweite = Reichweite.nurDieser}) async {
    final instanz = GeraeteKalenderService.instanzAus(appId);
    if (instanz == null) return false;
    final serie =
        reichweite.trifftSerie && GeraeteKalenderService.istWiederholung(appId);
    try {
      if (serie) {
        await (serieLoeschenHaken ?? _serieLoeschen)(instanz, reichweite);
      } else {
        await (loeschenHaken ?? _loeschen)(instanz);
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  static void _merken(String appId, String drueben, String kalender) {
    _paare[appId] = drueben;
    _paareKalender[appId] = kalender;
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
    _paareKalender.remove(appId);
    await _sichern();
  }

  /// Schreibt alles auf einmal hinueber und sagt, wie viele es wurden.
  ///
  /// Fuer den Moment, in dem der Mensch das Schreiben einschaltet: die
  /// Termine, die er schon hat, sollen nicht erst beim naechsten Bearbeiten
  /// drueben auftauchen.
  static Future<int> alleSchreiben(Iterable<CalendarEvent> events) async {
    if (_ziel == null && _jeTermin.isEmpty) return 0;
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
  static Future<void> Function(String drueben, Reichweite reichweite)?
      serieLoeschenHaken;
  @visibleForTesting
  static Future<void> Function(
      String drueben, CalendarEvent event, Reichweite reichweite)?
      serieAendernHaken;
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

  static dc.EventSpan _span(Reichweite r) =>
      r == Reichweite.ganzeSerie
          ? dc.EventSpan.allEvents
          : dc.EventSpan.thisAndFollowing;

  static Future<void> _serieLoeschen(String drueben, Reichweite r) =>
      dc.DeviceCalendar.instance.deleteRecurring(drueben, _span(r));

  /// Aendert die Serie, nicht nur diese Wiederholung.
  ///
  /// Die Uhrzeit geht mit ([start] verschiebt den ganzen Bereich um
  /// dieselbe Spanne). Ein Verschieben auf einen Wochentag, den die Regel
  /// nicht hergibt, weist das Plugin zurueck - dann bleibt nur "nur dieser
  /// Termin", und der Aufrufer sagt das.
  static Future<void> _serieAendern(
          String drueben, CalendarEvent event, Reichweite r) =>
      dc.DeviceCalendar.instance.updateRecurring(
        drueben,
        _span(r),
        title: event.title.trim().isEmpty ? 'Termin' : event.title.trim(),
        start: event.startTime,
        duration: event.isAllDay
            ? null
            : event.endTime.difference(event.startTime),
        description: event.description.isEmpty
            ? const dc.Patch<String>.clear()
            : dc.Patch<String>.set(event.description),
        location: event.address == null
            ? const dc.Patch<String>.clear()
            : dc.Patch<String>.set(event.address!),
      );

  static Future<List<Drueben>> _vonDrueben(
          String kalender, DateTime von, DateTime bis) async =>
      (await dc.DeviceCalendar.instance
              .listEvents(von, bis, calendarIds: [kalender]))
          .where((e) => e.status != dc.EventStatus.canceled)
          .map((e) => (id: e.eventId, titel: e.title, start: e.startDate))
          .toList();
}
