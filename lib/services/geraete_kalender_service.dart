import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;
import 'package:flutter/foundation.dart' show visibleForTesting;

import '../models/calendar_event.dart';
import '../models/reichweite.dart';
import 'beschreibung.dart';
import 'geraete_schreiber.dart';
import '../models/ics_source.dart';

/// Ein Kalender, der auf dem Handy selbst liegt.
///
/// [versteckt] heisst: auf dem Handy selbst ausgeblendet — der Mensch hat
/// ihn in seiner Kalender-App abgeschaltet. Er wird trotzdem angeboten,
/// sonst suchte man ihn hier vergebens.
typedef Geraetekalender = ({
  String id,
  String name,
  int? farbe,
  String? konto,
  bool nurLesen,
  bool versteckt,
});

/// Wie es um das Recht steht, die Kalender des Handys zu lesen.
///
/// [ungefragt] ist der Zustand vor der ersten Frage: da hilft ein Dialog.
/// Bei [nein] hilft keiner mehr — Android fragt nicht noch einmal, das geht
/// dann nur noch in den Einstellungen der App.
enum Kalenderrecht { da, nein, ungefragt }

/// Die Kalender des Handys — Google, Samsung, SIM, was dort eingerichtet
/// ist.
///
/// Sie kommen nicht aus dem Netz, sondern aus dem Kalenderspeicher von
/// Android. Fuer den Rest der App sind sie trotzdem eine [IcsSource] wie
/// jedes Abo: ihre Adresse lautet `device:<kalenderId>` statt `https://…`.
/// So erben sie ohne eine Zeile neuen Code die Farbe, das Ausblenden, „nur
/// zur Info", die An- und Abfahrtszeiten je Kalender, das Zusammenfuehren
/// in der Wochenansicht und den Aktualisieren-Knopf.
///
/// Gelesen wird **nur**. Termine der App landen nicht im Handy-Kalender —
/// das waere ein eigener Schritt: zwei Richtungen, Konflikte, und die
/// Frage, in welchen Kalender ueberhaupt.
class GeraeteKalenderService {
  /// Daran erkennt man die Adresse eines Geraetekalenders.
  static const String praefix = 'device:';

  static bool istGeraet(IcsSource quelle) => quelle.url.startsWith(praefix);

  static String urlFuer(String kalenderId) => '$praefix$kalenderId';

  static String kalenderIdAus(String url) =>
      url.startsWith(praefix) ? url.substring(praefix.length) : url;

  /// Wie weit zurueck und wie weit voraus gelesen wird.
  ///
  /// Ein Abo bringt immer alles mit, ein Handy-Kalender muss gefragt
  /// werden — und „alles" waere bei einer taeglichen Serie ueber zehn Jahre
  /// eine Zumutung fuer Speicher und Zeichnen. Ein halbes Jahr zurueck
  /// deckt den Rueckblick, gut ein Jahr voraus alles, was man plant.
  static const Duration rueckblick = Duration(days: 180);
  static const Duration vorausschau = Duration(days: 400);

  // ── Rechte ─────────────────────────────────────────────────

  /// Fragt Android nach dem Recht. Zeigt beim ersten Mal einen Dialog.
  static Future<Kalenderrecht> rechtHolen() async {
    try {
      final stand = await (rechtHolenHaken?.call() ??
          dc.DeviceCalendar.instance
              .requestPermissions(level: dc.CalendarAccessLevel.full));
      return _recht(stand);
    } catch (_) {
      return Kalenderrecht.nein;
    }
  }

  /// Sagt, wie es steht, ohne zu fragen.
  static Future<Kalenderrecht> rechtStand() async {
    try {
      final stand = await (rechtStandHaken?.call() ??
          dc.DeviceCalendar.instance.hasPermissions());
      return _recht(stand);
    } catch (_) {
      return Kalenderrecht.nein;
    }
  }

  /// Oeffnet die Einstellungen der App — der einzige Weg zurueck, wenn das
  /// Recht einmal abgelehnt wurde.
  static Future<void> einstellungenOeffnen() async {
    try {
      await dc.DeviceCalendar.instance.openAppSettings();
    } catch (_) {
      // Mehr als anbieten kann die App nicht.
    }
  }

  /// „Nur schreiben" zaehlt als nein: zum Lesen reicht es nicht.
  static Kalenderrecht _recht(dc.CalendarPermissionStatus stand) =>
      switch (stand) {
        dc.CalendarPermissionStatus.granted => Kalenderrecht.da,
        dc.CalendarPermissionStatus.notDetermined => Kalenderrecht.ungefragt,
        _ => Kalenderrecht.nein,
      };

  // ── Kennungen ──────────────────────────────────────

  /// Kommt der Termin aus dem Kalenderspeicher des Handys?
  ///
  /// Ein Abo aus dem Netz sieht fuer die App genauso aus (`source: 'ics'`),
  /// laesst sich aber nicht beschreiben. Die Kennung unterscheidet sie.
  static bool istGeraeteTermin(CalendarEvent e) =>
      e.source == 'ics' && e.id.startsWith('dev_');

  /// Die Kennung drueben: aus `dev_<instanceId>` wird `<instanceId>`.
  ///
  /// Genau die will das Plugin zum Aendern und Loeschen haben.
  static String? instanzAus(String appId) =>
      appId.startsWith('dev_') && appId.length > 4
          ? appId.substring(4)
          : null;

  /// Eine Wiederholung aus einer Serie?
  ///
  /// Das Plugin haengt an die Kennung der Serie den Zeitpunkt dieser einen
  /// Wiederholung: `eventId@timestamp`. Wer so einen aendert, aendert nur
  /// diesen einen Termin — das Plugin loest ihn dafuer aus der Serie
  /// heraus.
  static bool istWiederholung(String appId) =>
      (instanzAus(appId) ?? '').contains('@');

  /// Die Kennung der Serie in `dev_<eventId>@<zeitpunkt>`, ohne Zeitpunkt.
  /// Null, wenn es keine Wiederholung ist.
  static String? serieAus(String appId) {
    final instanz = instanzAus(appId);
    final i = instanz?.indexOf('@') ?? -1;
    return i < 0 ? null : instanz!.substring(0, i);
  }

  /// Welche Termine ein Loeschen mit dieser [Reichweite] wegnimmt.
  ///
  /// Die Ansicht braucht das, um sie sofort herauszunehmen: das Loeschen
  /// selbst geht schnell, das Neulesen aller Kalender danach nicht, und so
  /// lange stuenden sie sonst noch da, obwohl sie weg sind.
  ///
  /// Bei "nur dieser" genau der eine. Bei "alle folgenden" die Geschwister
  /// ab diesem Beginn - die davor bleiben drueben stehen, also auch hier.
  static List<String> betroffene(Iterable<CalendarEvent> alle,
      CalendarEvent event, Reichweite weite) {
    final serie = serieAus(event.id);
    if (!weite.trifftSerie || serie == null) return [event.id];
    return alle
        .where((e) =>
            serieAus(e.id) == serie &&
            (weite == Reichweite.ganzeSerie ||
                !e.startTime.isBefore(event.startTime)))
        .map((e) => e.id)
        .toList();
  }

  // ── Lesen ──────────────────────────────────────────────────

  /// Alle Kalender des Handys. Bei Fehlern eine leere Liste — eine Liste,
  /// die nicht kommt, soll die Einstellungen nicht sprengen.
  static Future<List<Geraetekalender>> kalender() async {
    try {
      final roh = await (kalenderHaken?.call() ??
          dc.DeviceCalendar.instance.listCalendars());
      return [
        for (final k in roh)
          (
            id: k.id,
            name: k.name.trim().isEmpty ? 'Kalender' : k.name.trim(),
            farbe: farbeAus(k.colorHex),
            konto: k.accountName?.trim(),
            nurLesen: k.readOnly,
            versteckt: k.hidden,
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// Die Termine eines Geraetekalenders, schon als [CalendarEvent].
  ///
  /// [ok] ist falsch, wenn der Kalenderspeicher nicht geantwortet hat oder
  /// das Recht fehlt — genau wie bei einem Abo, das stumm bleibt. Ein
  /// leerer Kalender ist dagegen in Ordnung.
  static Future<({List<CalendarEvent> events, bool ok})> events(
      IcsSource quelle) async {
    final jetzt = DateTime.now();
    try {
      final roh = await _lies(
        jetzt.subtract(rueckblick),
        jetzt.add(vorausschau),
        [kalenderIdAus(quelle.url)],
      );
      return (
        events: ohneDoppelte(
            roh.map((e) => ausEvent(e, quelle)).whereType<CalendarEvent>()),
        ok: true,
      );
    } catch (_) {
      return (events: const <CalendarEvent>[], ok: false);
    }
  }

  static Future<List<dc.Event>> _lies(
          DateTime von, DateTime bis, List<String> kalender) =>
      eventsHaken?.call(von, bis, kalender) ??
      dc.DeviceCalendar.instance.listEvents(von, bis, calendarIds: kalender);

  /// Ein Termin des Handys wird ein Termin der App. Rein gerechnet.
  ///
  /// Abgesagte Termine fallen weg — sie stehen im Kalenderspeicher noch
  /// drin, gelten aber nicht mehr.
  @visibleForTesting
  static CalendarEvent? ausEvent(dc.Event e, IcsSource quelle) {
    if (e.status == dc.EventStatus.canceled) return null;
    // Was die App selbst hinuebergeschrieben hat, kommt nicht zurueck:
    // sonst stuende jeder eigene Termin zweimal da, einmal als eigener
    // und einmal als importierter.
    if (GeraeteSchreiber.istEigen(e.eventId)) return null;
    final titel = e.title.trim();
    final ort = (e.location ?? '').trim();
    // Ein Termin ohne Dauer waere in der Woche ein unsichtbarer Strich.
    final ende = e.endDate.isAfter(e.startDate)
        ? e.endDate
        : e.startDate.add(const Duration(hours: 1));
    return CalendarEvent(
      // Je Wiederholung eine eigene Kennung: das Plugin loest Serien schon
      // in einzelne Termine auf, und `instanceId` unterscheidet sie.
      id: 'dev_${e.instanceId}',
      title: titel.isEmpty ? 'Kein Titel' : titel,
      description: Beschreibung.lesbar(e.description ?? ''),
      // Der Ort ist die Adresse, aus der die Fahrzeit gerechnet wird. Ohne
      // sie waere der Termin fuer den Fahrtplaner kein Kandidat.
      address: ort.isEmpty ? null : ort,
      startTime: e.startDate,
      endTime: ende,
      isAllDay: e.isAllDay,
      // „ics" heisst in dieser App schlicht: importiert. Der Termin gehoert
      // der App nicht, seine An- und Abfahrtszeiten liegen deshalb im
      // TravelService statt am Termin.
      source: 'ics',
      // Alle Wiederholungen einer Serie teilen sich `eventId` — daran
      // haengt die Zeit der ganzen Serie.
      outlookEventId: e.eventId,
      category: 'work',
      calendarColor: quelle.color,
      icsSourceId: quelle.id,
      infoOnly: quelle.infoOnly,
    );
  }

  /// Wirft die Kopien weg, die der Kalenderspeicher doppelt herausgibt.
  ///
  /// Auf manchen Geraeten steht dieselbe Wiederholung mehrfach in der
  /// Instances-Tabelle von Android: nach einem Abgleich, oder weil ein
  /// einzeln geaendertes Vorkommen neben dem urspruenglichen stehen
  /// bleibt. In der Woche lagen dann mehrere gleiche Bloecke
  /// uebereinander, aus **einem** Kalender und in derselben Farbe.
  ///
  /// Zwei Schluessel, weil einer nicht reicht:
  ///
  /// * die Kennung des Vorkommens — sie faengt dieselbe Zeile zweimal
  /// * Titel, Anfang und Ende — sie faengt das einzeln geaenderte
  ///   Vorkommen, das als eigener Termin mit eigener Kennung kommt
  ///
  /// Der zweite Schluessel gilt nur innerhalb eines Kalenders, und das ist
  /// Absicht: zwei Termine mit demselben Titel zur selben Minute im selben
  /// Kalender waeren auch fuer einen Menschen nicht zu unterscheiden. Ueber
  /// zwei Kalender hinweg wird **nicht** zusammengeworfen — derselbe
  /// Termin im eigenen und im Dienstplan eines anderen ist zweierlei.
  @visibleForTesting
  static List<CalendarEvent> ohneDoppelte(Iterable<CalendarEvent> termine) {
    final kennungen = <String>{};
    final inhalte = <String>{};
    final out = <CalendarEvent>[];
    for (final t in termine) {
      if (!kennungen.add(t.id)) continue;
      final wie = '${t.title}|${t.startTime.millisecondsSinceEpoch}'
          '|${t.endTime.millisecondsSinceEpoch}';
      if (!inhalte.add(wie)) continue;
      out.add(t);
    }
    return out;
  }

  /// `#RRGGBB` oder `#AARRGGBB` als ARGB-Zahl, sonst null.
  @visibleForTesting
  static int? farbeAus(String? hex) {
    if (hex == null) return null;
    final ziffern = hex.startsWith('#') ? hex.substring(1) : hex;
    final wert = int.tryParse(ziffern, radix: 16);
    if (wert == null) return null;
    if (ziffern.length == 6) return wert | 0xFF000000;
    if (ziffern.length == 8) return wert;
    return null;
  }

  // ── Test-Naehte ────────────────────────────────────────────
  // Unter dem Plugin liegt ein echtes Android. Im Test gibt es keins,
  // deshalb laesst sich jeder Aufruf dorthin hier umlenken.

  @visibleForTesting
  static Future<dc.CalendarPermissionStatus> Function()? rechtHolenHaken;
  @visibleForTesting
  static Future<dc.CalendarPermissionStatus> Function()? rechtStandHaken;
  @visibleForTesting
  static Future<List<dc.Calendar>> Function()? kalenderHaken;
  @visibleForTesting
  static Future<List<dc.Event>> Function(
      DateTime von, DateTime bis, List<String> kalender)? eventsHaken;

  @visibleForTesting
  static void haekenZurueck() {
    rechtHolenHaken = null;
    rechtStandHaken = null;
    kalenderHaken = null;
    eventsHaken = null;
  }
}
