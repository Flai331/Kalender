import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart'
    show ValueNotifier, visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../models/calendar_event.dart';
import '../models/ics_source.dart';
import 'beschreibung.dart';
import 'geraete_kalender_service.dart';

const _uuid = Uuid();

/// Was ein Abruf ergeben hat: die Termine und die Namen der Kalender, die
/// nicht geantwortet haben.
///
/// Die Fehler stehen dabei, weil [IcsService.fetchEvents] sie sonst
/// verschluckt: ein Kalender, der nicht antwortet, sieht aus wie einer ohne
/// Termine. Beim Zeichnen ist das richtig so — der alte Stand bleibt besser
/// stehen, als dass die Woche leer wirkt. Wer aber **selbst** auf
/// „Aktualisieren" getippt hat, wartet auf eine Antwort und darf nicht mit
/// einem stillen „fertig" abgespeist werden.
/// In [fehler] stehen die Quellen selbst, nicht nur ihre Namen: wer den
/// Abruf anzeigt, braucht den Namen fuer die Meldung — und die Kennung, um
/// den alten Stand genau dieses Kalenders stehen zu lassen.
typedef Abruf = ({List<CalendarEvent> events, List<IcsSource> fehler});

class IcsService {
  static const String _sourcesKey = 'ics_sources';

  /// Kennungen der Abo-Termine, die als **eigener** Termin uebernommen
  /// wurden (verschoben, bearbeitet, abgehakt).
  ///
  /// Sie kommen beim Abruf weiter aus dem Abonnement mit — der fremde
  /// Kalender weiss ja nichts davon. Wer die Termine benutzt, muss sie
  /// herausnehmen, sonst steht derselbe Dienst zweimal da. Der Schluessel
  /// liegt hier und nicht in der Wochenansicht, weil auch die
  /// Abfahrt-Erinnerung ihn braucht: zwei Kopien hiessen dort zweimal
  /// klingeln.
  static const String overriddenKey = 'overridden_ics_ids';

  /// Einen ausgeblendeten Termin wieder zeigen.
  ///
  /// Ausblenden loescht drueben nichts - es merkt sich nur eine Kennung.
  /// Sie wieder zu vergessen reicht: beim naechsten Lesen steht der Termin
  /// wieder da.
  static Future<void> wiederZeigen(String id) async {
    final prefs = await SharedPreferences.getInstance();
    final ids = (prefs.getStringList(overriddenKey) ?? const []).toList()
      ..remove(id);
    await prefs.setStringList(overriddenKey, ids);
  }

  /// Alle ausgeblendeten wieder zeigen.
  static Future<void> alleWiederZeigen() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(overriddenKey, const []);
  }

  static Future<Set<String>> overriddenIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(overriddenKey) ?? const []).toSet();
  }

  /// Nimmt die uebernommenen aus einer Liste Abo-Termine heraus.
  ///
  /// Getrennt von [fetchEventsOhneUebernommene], damit die Regel ohne Netz
  /// und ohne Einstellungen pruefbar ist.
  static List<CalendarEvent> ohneUebernommene(
          List<CalendarEvent> alle, Set<String> uebernommen) =>
      alle.where((e) => !uebernommen.contains(e.id)).toList();

  /// Die Abo-Termine ohne die uebernommenen.
  static Future<List<CalendarEvent>> fetchEventsOhneUebernommene() async {
    final uebernommen = await overriddenIds();
    return ohneUebernommene(await fetchEvents(), uebernommen);
  }

  // ── Puffer ─────────────────────────────────────────────────

  /// Wie lange ein Abruf wiederverwendet wird.
  static const Duration pufferFrist = Duration(minutes: 15);

  /// Wie lange, wenn **kein einziger** Kalender geantwortet hat.
  ///
  /// Kurz: ein Funkloch dauert selten eine Viertelstunde, und solange der
  /// Puffer gilt, versucht es die App gar nicht erst wieder.
  static const Duration fehlerFrist = Duration(minutes: 1);

  static Abruf? _letzter;
  static DateTime? _pufferStand;
  static bool _ganzStumm = false;

  /// Zaehlt bei jedem neuen Abruf hoch.
  ///
  /// Die Planung laeuft jede Minute und frischt den Puffer dabei von selbst
  /// auf. Ohne dieses Signal saehe die Wochenansicht davon nichts und
  /// zeigte bis zum naechsten Blaettern den alten Stand.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Der letzte Abruf, ohne zu warten — null, wenn es noch keinen gab.
  ///
  /// Dafuer da, dass die Wochenansicht sofort etwas zeichnen kann und erst
  /// danach nachholt, was sich geaendert hat.
  static Abruf? get letzterStand => _letzter;

  /// Wie alt der letzte Abruf ist. Null, wenn es keinen gibt.
  static Duration? get pufferAlter => _pufferStand == null
      ? null
      : DateTime.now().difference(_pufferStand!);

  /// Die Abo-Termine aus dem Puffer, hoechstens [pufferFrist] alt.
  ///
  /// Fuer alles, was **regelmaessig** rechnet statt zu zeichnen: die Planung
  /// laeuft jede Minute, ein Abruf je Minute waere unverschaemt.
  static Future<List<CalendarEvent>> gepufferteEvents() async {
    final uebernommen = await overriddenIds();
    try {
      return ohneUebernommene((await abrufen()).events, uebernommen);
    } catch (_) {
      // Letzter Stand bleibt: mit alten Terminen zu rechnen ist besser,
      // als den Kalender fuer leer zu halten.
      return ohneUebernommene(
          List.of(_letzter?.events ?? const <CalendarEvent>[]), uebernommen);
    }
  }

  /// Nur fuer Tests: wirft auch den letzten Stand weg.
  static void pufferLeeren() {
    _letzter = null;
    _pufferStand = null;
    _ganzStumm = false;
  }

  // ── Der letzte Stand auf der Platte ─────────────────────────

  /// Wo der letzte Abruf liegt.
  static const String pufferDateiname = 'ics_puffer.json';

  /// Wie weit zurueck gesichert wird.
  ///
  /// Was laenger vorbei ist, schaut nach einem Start niemand als Erstes an
  /// — und es soll die Datei nicht aufblaehen. Der Abruf gleich danach
  /// bringt es ohnehin wieder mit.
  static const Duration pufferRueckblick = Duration(days: 60);

  @visibleForTesting
  static Directory? pufferOrdner;

  static Future<File?> _pufferDatei() async {
    try {
      final ordner = pufferOrdner ?? await getApplicationSupportDirectory();
      return File('${ordner.path}/$pufferDateiname');
    } catch (_) {
      return null;
    }
  }

  /// Schreibt den letzten Abruf auf die Platte.
  ///
  /// Wirft nie: ein Kalender, der nicht gesichert werden konnte, ist
  /// aergerlich, aber kein Grund, den Abruf scheitern zu lassen.
  static Future<void> pufferSichern() async {
    final abruf = _letzter;
    final stand = _pufferStand;
    if (abruf == null || stand == null) return;
    try {
      final datei = await _pufferDatei();
      if (datei == null) return;
      final grenze = DateTime.now().subtract(pufferRueckblick);
      final events = abruf.events
          .where((e) => e.endTime.isAfter(grenze))
          .map(_alsJson)
          .toList();
      await datei.writeAsString(
          jsonEncode({'stand': stand.toUtc().toIso8601String(),
              'events': events}));
    } catch (_) {
      // Dann eben nicht.
    }
  }

  /// Holt den letzten Abruf von der Platte — fuer den Kaltstart.
  ///
  /// Ohne das stand die Woche nach jedem Start leer da, bis die
  /// Abonnements geantwortet hatten. Jetzt steht erst der letzte Stand da
  /// und wird ersetzt, sobald der Abruf durch ist. Ist die Datei juenger
  /// als [pufferFrist], spart sie den Abruf ganz.
  ///
  /// Termine von Kalendern, die es nicht mehr gibt — oder die ausgeblendet
  /// sind —, bleiben draussen: sonst stuende ein entferntes oder
  /// ausgeblendetes Abonnement nach dem naechsten Start wieder da.
  static Future<void> pufferLaden() async {
    if (_letzter != null) return;
    try {
      final datei = await _pufferDatei();
      if (datei == null || !await datei.exists()) return;
      final roh = jsonDecode(await datei.readAsString());
      if (roh is! Map) return;
      final stand = DateTime.tryParse('${roh['stand']}')?.toLocal();
      final liste = roh['events'];
      if (stand == null || liste is! List) return;
      // Nur **sichtbare**: ein ausgeblendeter Kalender stand nach dem
      // naechsten Start sonst wieder da, und weil die Datei frisch war,
      // blieb er eine Viertelstunde stehen.
      final bekannt = (await getSources())
          .where((s) => s.visible)
          .map((s) => s.id)
          .toSet();
      final events = <CalendarEvent>[];
      for (final e in liste) {
        if (e is! Map) continue;
        final event = _ausJson(Map<String, dynamic>.from(e));
        if (event == null) continue;
        if (event.icsSourceId != null &&
            !bekannt.contains(event.icsSourceId)) {
          continue;
        }
        events.add(event);
      }
      _letzter = (events: events, fehler: const <IcsSource>[]);
      _pufferStand = stand;
      _ganzStumm = false;
    } catch (_) {
      // Eine kaputte Datei ist kein Grund, nicht zu starten.
    }
  }

  /// Ein Termin fuer die Datei.
  ///
  /// `toJson` laesst die Kalenderfarbe aus — in der Datenbank steht sie
  /// nicht, dort haengt sie am Kalender. Hier gehoert sie dazu, sonst
  /// stuenden nach einem Start alle Abo-Termine in der Vorgabefarbe.
  static Map<String, dynamic> _alsJson(CalendarEvent e) => {
        ...e.toJson(),
        'calendarColor': e.calendarColor,
      };

  static CalendarEvent? _ausJson(Map<String, dynamic> j) {
    try {
      return CalendarEvent.fromJson(j)
          .copyWith(calendarColor: j['calendarColor'] as int?);
    } catch (_) {
      return null;
    }
  }

  /// „Jetzt wirklich neu holen" — der naechste [abrufen] fragt wieder an.
  ///
  /// Der letzte Stand bleibt dabei stehen, und das ist der Unterschied zu
  /// [pufferLeeren]: antwortet ein Kalender gerade nicht, haette man seine
  /// Termine sonst ausgerechnet mit dem Aktualisieren-Knopf geloescht.
  static void pufferVeralten() {
    _pufferStand = null;
  }

  static const String _outlookAllowTodoDropKey = 'outlook_allow_todo_drop';

  static Future<bool> getOutlookAllowTodoDrop() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_outlookAllowTodoDropKey) ?? false;
  }

  static Future<void> setOutlookAllowTodoDrop(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_outlookAllowTodoDropKey, value);
  }
  // Legacy-Key für Migration
  static const String _legacyUrlKey = 'ics_calendar_url';

  // ── Quellen verwalten ──────────────────────────────────────

  static Future<List<IcsSource>> getSources() async {
    final prefs = await SharedPreferences.getInstance();

    // Migration: alten Single-URL-Eintrag übernehmen
    if (!prefs.containsKey(_sourcesKey)) {
      final legacy = prefs.getString(_legacyUrlKey);
      if (legacy != null && legacy.isNotEmpty) {
        final migrated = [
          IcsSource(id: _uuid.v4(), name: 'Outlook', url: legacy)
        ];
        await prefs.setString(_sourcesKey, IcsSource.listToJson(migrated));
        await prefs.remove(_legacyUrlKey);
        return migrated;
      }
      return [];
    }

    final raw = prefs.getString(_sourcesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      return IcsSource.listFromJson(raw);
    } catch (_) {
      return [];
    }
  }

  static Future<void> saveSources(List<IcsSource> sources) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sourcesKey, IcsSource.listToJson(sources));
    // Jede Aenderung an der Liste macht den Puffer ungueltig: ein neuer
    // Kalender soll sofort da sein, und Farbe und Name stecken in den
    // geholten Terminen drin.
    //
    // Ausgeblendete fliegen **sofort** heraus, nicht erst beim naechsten
    // Abruf. Sonst stuenden sie weiter in der Woche: der Puffer wird ja
    // gezeigt, waehrend neu geholt wird — und genau das war der Fehler.
    final letzter = _letzter;
    if (letzter != null) {
      _letzter = nurSichtbare(
          letzter, sources.where((s) => s.visible).map((s) => s.id).toSet());
    }
    pufferVeralten();
    revision.value++;
  }

  /// Wirft aus einem Abruf, was zu keinem sichtbaren Kalender gehoert.
  ///
  /// Gibt denselben Abruf zurueck, wenn nichts wegfaellt — dann muss auch
  /// niemand neu zeichnen.
  @visibleForTesting
  static Abruf nurSichtbare(Abruf abruf, Set<String> sichtbar) {
    bool bleibt(CalendarEvent e) =>
        e.icsSourceId == null || sichtbar.contains(e.icsSourceId);
    if (abruf.events.every(bleibt)) return abruf;
    return (
      events: abruf.events.where(bleibt).toList(),
      fehler: abruf.fehler.where((s) => sichtbar.contains(s.id)).toList(),
    );
  }

  static Future<IcsSource> addUrl(String url, String name) async {
    final sources = await getSources();
    final source = IcsSource(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Kalender ${sources.length + 1}' : name.trim(),
      url: normalizeUrl(url),
      isFile: false,
    );
    sources.add(source);
    await saveSources(sources);
    return source;
  }

  static Future<IcsSource> addFile(String filePath, String name) async {
    final sources = await getSources();
    final source = IcsSource(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Kalender ${sources.length + 1}' : name.trim(),
      url: filePath,
      isFile: true,
    );
    sources.add(source);
    await saveSources(sources);
    return source;
  }

  /// Nimmt einen Kalender des Handys in die Liste auf.
  ///
  /// Er bekommt die Farbe, die er auf dem Handy schon hat — so sieht die
  /// Woche gleich vertraut aus. Aendern laesst sie sich danach wie bei
  /// jedem anderen Kalender.
  static Future<IcsSource> addGeraet(String kalenderId, String name,
      {int? farbe}) async {
    final sources = await getSources();
    final source = IcsSource(
      id: _uuid.v4(),
      name: name.trim().isEmpty ? 'Handy-Kalender' : name.trim(),
      url: GeraeteKalenderService.urlFuer(kalenderId),
      color: farbe,
    );
    sources.add(source);
    await saveSources(sources);
    return source;
  }

  /// Welche Kalender des Handys schon in der Liste stehen.
  static Set<String> geraeteIds(Iterable<IcsSource> sources) => {
        for (final s in sources)
          if (GeraeteKalenderService.istGeraet(s))
            GeraeteKalenderService.kalenderIdAus(s.url),
      };

  static Future<void> removeSource(String id) async {
    final sources = await getSources();
    sources.removeWhere((s) => s.id == id);
    await saveSources(sources);
  }

  // ── URL normalisieren ──────────────────────────────────────

  static String normalizeUrl(String url) {
    var u = url.trim();
    u = u.replaceFirst('webcal://', 'https://');
    if (u.contains('outlook.live.com') && u.endsWith('index.html')) {
      u = '${u.substring(0, u.length - 'index.html'.length)}calendar.ics';
    }
    if (u.contains('outlook.live.com') && u.endsWith('index.htm')) {
      u = '${u.substring(0, u.length - 'index.htm'.length)}calendar.ics';
    }
    return u;
  }

  // ── Events laden ───────────────────────────────────────────

  static Future<List<CalendarEvent>> fetchEvents() async =>
      (await abrufen()).events;

  /// Wie [fetchEvents], sagt aber auch, welche Kalender stumm blieben.
  ///
  /// **Holt nicht jedes Mal neu.** Vorher lud jeder Wochenwechsel saemtliche
  /// Abonnements wieder aus dem Netz — bei einem langsamen Server stand die
  /// Woche solange leer da, und das sah aus, als haette man nichts vor. Ist
  /// der letzte Abruf juenger als [frist] (vorgegeben [pufferFrist]), kommt
  /// er unveraendert zurueck, ohne Netz und ohne den Kalenderspeicher des
  /// Handys zu fragen. `frist: Duration.zero` holt wirklich neu, genau wie
  /// [pufferLeeren] davor.
  static Future<Abruf> abrufen({Duration? frist}) async {
    final letzter = _letzter;
    final stand = _pufferStand;
    final gilt = frist ?? (_ganzStumm ? fehlerFrist : pufferFrist);
    if (letzter != null &&
        stand != null &&
        DateTime.now().difference(stand) < gilt) {
      return letzter;
    }

    // Ausgeblendete Kalender werden gar nicht erst geholt: sie sollen weder
    // im Kalender auftauchen noch Zeit und Netz kosten.
    final sources = (await getSources()).where((s) => s.visible).toList();
    if (sources.isEmpty) {
      return _merken(
          (events: const <CalendarEvent>[], fehler: const <IcsSource>[]),
          false);
    }

    final results = await Future.wait(
      sources.map((s) => _fetchSource(s)),
    );
    final fehler = [
      for (var i = 0; i < results.length; i++)
        if (!results[i].ok) sources[i],
    ];
    // Was ein stummer Kalender zuletzt hergab, bleibt stehen. Sonst leerte
    // ein Netz-Aussetzer den Dienstplan, und das sieht genauso aus wie
    // „heute nichts vor". Hier und nicht erst in der Ansicht, weil auch
    // die Planung und die Wecker davon leben.
    final stumm = fehler.map((s) => s.id).toSet();
    final alt = (letzter == null || stumm.isEmpty)
        ? const <CalendarEvent>[]
        : letzter.events.where((e) => stumm.contains(e.icsSourceId));
    return _merken(
      (
        events: [...results.expand((e) => e.events), ...alt],
        fehler: fehler,
      ),
      fehler.length == sources.length,
    );
  }

  static Abruf _merken(Abruf abruf, bool ganzStumm) {
    _letzter = abruf;
    _pufferStand = DateTime.now();
    _ganzStumm = ganzStumm;
    revision.value++;
    // Ohne await: der Abruf soll nicht darauf warten, dass die Platte
    // fertig ist. Geht es schief, steht der Puffer immer noch im Speicher.
    unawaited(pufferSichern());
    return abruf;
  }

  /// Wie der Kalender in einer Meldung heisst.
  ///
  /// Ohne Namen die Adresse, aber nur deren Host: eine Abo-Adresse traegt
  /// oft ein Geheimnis im Pfad, und das gehoert in keine Meldung.
  static String quellenName(IcsSource source) {
    final name = source.name.trim();
    if (name.isNotEmpty) return name;
    if (source.isFile) return 'Datei';
    if (GeraeteKalenderService.istGeraet(source)) return 'Handy-Kalender';
    return Uri.tryParse(source.url)?.host ?? 'Kalender';
  }

  /// Holt einen Kalender. [ok] ist falsch, wenn er nicht geantwortet hat —
  /// eine leere, aber gueltige Antwort ist in Ordnung.
  static Future<({List<CalendarEvent> events, bool ok})> _fetchSource(
      IcsSource source) async {
    // Ein Kalender des Handys kommt nicht aus dem Netz, sondern aus dem
    // Kalenderspeicher von Android. Er bringt seine Termine schon fertig
    // mit — zu parsen gibt es da nichts.
    if (GeraeteKalenderService.istGeraet(source)) {
      return GeraeteKalenderService.events(source);
    }
    try {
      final String raw;
      if (source.isFile) {
        raw = await File(source.url).readAsString();
      } else {
        final response = await http
            .get(Uri.parse(source.url))
            .timeout(const Duration(seconds: 15));
        if (response.statusCode != 200) {
          return (events: const <CalendarEvent>[], ok: false);
        }
        raw = response.body;
      }
      return (
        events: _parseIcs(raw,
            calendarName: source.name,
            calendarColor: source.color,
            sourceId: source.id,
            infoOnly: source.infoOnly),
        ok: true,
      );
    } catch (_) {
      return (events: const <CalendarEvent>[], ok: false);
    }
  }

  // ── ICS parsen ─────────────────────────────────────────────

  /// Termine aus einem ICS-Text, so wie ihn eine andere App schickt.
  ///
  /// Fuer Einladungen aus einer Mail oder einem Anhang - dieselbe
  /// Rechnung wie bei den Abos, nur ohne Kalender dahinter.
  static List<CalendarEvent> ausText(String raw) => _parseIcs(raw);

  static List<CalendarEvent> _parseIcs(String raw,
      {String calendarName = '',
      int? calendarColor,
      String? sourceId,
      bool infoOnly = false}) {
    final events = <CalendarEvent>[];
    final lines = _unfold(raw);

    bool inEvent = false;
    final props = <String, String>{};

    for (final line in lines) {
      if (line == 'BEGIN:VEVENT') {
        inEvent = true;
        props.clear();
      } else if (line == 'END:VEVENT') {
        inEvent = false;
        final ev = _build(props,
            calendarName: calendarName,
            calendarColor: calendarColor,
            sourceId: sourceId,
            infoOnly: infoOnly);
        if (ev != null) events.add(ev);
      } else if (inEvent) {
        final colon = line.indexOf(':');
        if (colon > 0) {
          final rawKey = line.substring(0, colon);
          final key = rawKey.split(';').first;
          final value = line.substring(colon + 1);
          props[key] = value;
          if (rawKey.length > key.length) {
            props['${key}_PARAMS'] = rawKey.substring(key.length + 1).toUpperCase();
          }
        }
      }
    }
    return events;
  }

  static List<String> _unfold(String content) {
    final unfolded = content
        .replaceAll('\r\n ', '')
        .replaceAll('\r\n\t', '')
        .replaceAll('\n ', '')
        .replaceAll('\n\t', '');
    return unfolded
        .split(RegExp(r'\r?\n'))
        .where((l) => l.isNotEmpty)
        .toList();
  }

  static CalendarEvent? _build(Map<String, String> p,
      {String calendarName = '',
      int? calendarColor,
      String? sourceId,
      bool infoOnly = false}) {
    try {
      final uid = p['UID'] ?? DateTime.now().millisecondsSinceEpoch.toString();
      final summary = _decode(p['SUMMARY'] ?? 'Kein Titel');
      final dtstart = p['DTSTART'];
      final dtend = p['DTEND'];

      if (dtstart == null) return null;

      final start = _parseDateTime(dtstart);
      if (start == null) return null;

      final end = dtend != null
          ? _parseDateTime(dtend) ?? start.add(const Duration(hours: 1))
          : start.add(const Duration(hours: 1));

      // Der Ort aus dem Abo ist die Adresse, aus der die Fahrzeit
      // gerechnet wird. Ohne sie war jeder importierte Termin fuer den
      // Fahrtplaner schlicht kein Kandidat — und bekam nie eine Anfahrt.
      final ort = _decode(p['LOCATION'] ?? '').trim();

      final dtStartParams = p['DTSTART_PARAMS'] ?? '';
      final rawEnd = p['DTEND'] ?? '';
      // T000000 at position 9 covers both local (T000000) and UTC (T000000Z)
      final startsAtMidnight = dtstart.length >= 15 && dtstart.substring(9, 15) == '000000';
      final endsAtMidnight = rawEnd.isEmpty || rawEnd.length == 8 ||
          (rawEnd.length >= 15 && rawEnd.substring(9, 15) == '000000');
      final isAllDay = dtstart.length == 8 ||
          dtStartParams.contains('VALUE=DATE') ||
          (startsAtMidnight && endsAtMidnight);

      return CalendarEvent(
        id: 'ics_${uid.hashCode.abs()}',
        title: summary,
        // Exchange schickt die Beschreibung als ganze HTML-Seite. Sie
        // schon hier zu putzen heisst: wer den Termin uebernimmt,
        // schreibt den Quelltext nicht in die eigene Datenbank.
        description: Beschreibung.lesbar(_decode(p['DESCRIPTION'] ?? '')),
        address: ort.isEmpty ? null : ort,
        startTime: start,
        endTime: end,
        isAllDay: isAllDay,
        source: 'ics',
        outlookEventId: uid,
        category: 'work',
        calendarColor: calendarColor,
        icsSourceId: sourceId,
        // Ist der ganze Kalender der Dienstplan eines anderen, dann ist es
        // jeder Termin daraus.
        infoOnly: infoOnly,
      );
    } catch (_) {
      return null;
    }
  }

  static DateTime? _parseDateTime(String value) {
    try {
      if (value.length == 8) {
        return DateTime(
          int.parse(value.substring(0, 4)),
          int.parse(value.substring(4, 6)),
          int.parse(value.substring(6, 8)),
        );
      }
      if (value.length >= 15) {
        final y = int.parse(value.substring(0, 4));
        final mo = int.parse(value.substring(4, 6));
        final d = int.parse(value.substring(6, 8));
        final h = int.parse(value.substring(9, 11));
        final mi = int.parse(value.substring(11, 13));
        final s = int.parse(value.substring(13, 15));
        if (value.endsWith('Z')) {
          return DateTime.utc(y, mo, d, h, mi, s).toLocal();
        }
        return DateTime(y, mo, d, h, mi, s);
      }
    } catch (_) {}
    return null;
  }

  static String _decode(String value) => value
      .replaceAll('\\n', '\n')
      .replaceAll('\\,', ',')
      .replaceAll('\\;', ';')
      .replaceAll('\\\\', '\\');
}
