import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/calendar_event.dart';
import '../models/todo.dart';
import 'feedback_service.dart';
import 'geraete_schreiber.dart';
import 'ics_service.dart';
import 'local_service.dart';
import 'reminder_service.dart';
import 'travel_service.dart';
import 'widget_service.dart';
import 'stopp_service.dart';

/// Eine Zeile der Uebersicht: wann, was, und ob es ein To-do ist.
///
/// [text] ist beides in einer Zeile ("14:00  Zahnarzt") - so braucht es
/// die Meldung. [zeit] und [titel] stehen zusaetzlich einzeln da, weil das
/// Widget sie in zwei Spalten setzt.
///
/// [fahrt] sagt, wann man losfahren muss und wann man zurueck ist
/// ("losfahren 17:31") - leer, wenn keine Fahrzeit dranhaengt. Das ist die
/// Uhrzeit, nach der man sich wirklich richtet.
typedef Zeile = ({
  DateTime wann,
  String zeit,
  String titel,
  String text,
  String fahrt,
  bool istTodo,
});

/// Was als naechstes ansteht - Termine und To-dos - auf dem
/// Sperrbildschirm.
///
/// **Zweimal dasselbe, an zwei Stellen.** Seit Android 16 gibt es auf dem
/// Pixel wieder einen Widget-Streifen links neben dem Sperrbildschirm -
/// dafuer schreibt [aktualisieren] dieselben Zeilen ins Widget
/// "Was ansteht". Wer das nicht hat oder nicht will, bekommt sie als
/// stille, bleibende Meldung mit `visibility: public`, aufklappbar, mit bis
/// zu [maxZeilen] Eintraegen. Das Widget haengt nicht am Schalter fuer die
/// Meldung: beides geht einzeln.
///
/// Getrennt von den Knoepfen zum Starten und Beenden: das hier ist zum
/// Lesen, das andere zum Druecken.
class SperrUebersicht {
  const SperrUebersicht._();

  /// Ob die Uebersicht gezeigt wird.
  static const prefAn = 'sperr_uebersicht_an';

  /// Ob nur To-dos dastehen - ohne Termine. Vorgabe: ja.
  ///
  /// Auf dem Sperrbildschirm geht es um das, was man gleich tun soll;
  /// die Termine stehen ohnehin im Kalender. Wer beides will, schaltet
  /// es in den Einstellungen um.
  static const prefNurTodos = 'sperr_uebersicht_nur_todos';

  /// Wie weit nach vorn sie schaut.
  static const vorschau = Duration(hours: 24);

  /// Wie viele Eintraege hoechstens dastehen. Mehr zeigt Android in einer
  /// aufgeklappten Meldung ohnehin nicht.
  static const maxZeilen = 6;

  static const _kanalId = 'sperr_uebersicht';

  /// Eine eigene Kennung, die keiner anderen Meldung in die Quere kommt.
  static int get meldungsId => 'sperr_uebersicht'.hashCode & 0x3FFFFFFF;

  static Future<bool> istAn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefAn) ?? true;
  }

  static Future<void> setAn(bool an) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefAn, an);
    await aktualisieren();
  }

  static Future<bool> nurTodos() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefNurTodos) ?? true;
  }

  static Future<void> setNurTodos(bool nur) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefNurTodos, nur);
    await aktualisieren();
  }

  // ── Was dasteht ──────────────────────────────────────────────────────

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  /// Die Uhrzeit, und bei morgen auch der Tag.
  ///
  /// Ohne das stuende "08:00" fuer etwas, das erst in sechzehn Stunden
  /// anfaengt - auf einem gesperrten Bildschirm liest das niemand richtig.
  static String _wann(DateTime t, DateTime jetzt) {
    final heute = DateTime(jetzt.year, jetzt.month, jetzt.day);
    final tag = DateTime(t.year, t.month, t.day);
    if (tag == heute) return _hm(t);
    if (tag == DateTime(heute.year, heute.month, heute.day + 1)) {
      return 'morgen ${_hm(t)}';
    }
    return '${t.day}.${t.month}. ${_hm(t)}';
  }

  /// Wann man losfahren muss, und wann man zurueck ist.
  ///
  /// Gerechnet auf dem Zeitpunkt, damit es ueber Mitternacht stimmt.
  static String _fahrt(DateTime start, DateTime ende, int vor, int nach) {
    return [
      if (vor > 0) 'losfahren ${_hm(start.subtract(Duration(minutes: vor)))}',
      if (nach > 0) 'zur\u00fcck ${_hm(ende.add(Duration(minutes: nach)))}',
    ].join(', ');
  }

  /// Der geplante Anfang eines To-dos - null, wenn es nicht eingeplant ist.
  static DateTime? _beginn(Todo t) {
    final tag = t.scheduledDate;
    final std = t.scheduledStartHour;
    if (tag == null || std == null) return null;
    return DateTime(
        tag.year, tag.month, tag.day, std, t.scheduledStartMinute ?? 0);
  }

  /// Die Zeilen der Uebersicht. Reine Rechnung.
  ///
  /// Termine und To-dos in einer Reihe, nach Zeit sortiert: auf dem
  /// Sperrbildschirm interessiert nicht, was wovon ist, sondern was als
  /// naechstes kommt. Ein Termin, der gerade laeuft, bleibt stehen, bis er
  /// vorbei ist.
  static List<Zeile> zeilen(
      List<CalendarEvent> termine, List<Todo> todos, DateTime jetzt,
      {Duration? fenster, bool nurTodos = false}) {
    final bis = jetzt.add(fenster ?? vorschau);
    final out = <Zeile>[];

    for (final e in nurTodos ? const <CalendarEvent>[] : termine) {
      if (e.infoOnly) continue;
      if (!e.startTime.isBefore(bis)) continue;
      if (e.endTime.isBefore(jetzt)) continue;
      final wann = e.isAllDay ? 'ganztägig' : _wann(e.startTime, jetzt);
      // Zu einem ganztaegigen Termin faehrt man nicht um 00:00 los.
      final fahrt = e.isAllDay
          ? ''
          : _fahrt(e.startTime, e.endTime, e.travelMinutesBefore,
              e.travelMinutesAfter);
      out.add((
        wann: e.startTime,
        zeit: wann,
        titel: e.title,
        text: fahrt.isEmpty
            ? '$wann  ${e.title}'
            : '$wann  ${e.title} · $fahrt',
        fahrt: fahrt,
        istTodo: false,
      ));
    }

    for (final t in todos) {
      if (t.status == TodoStatus.done || t.isCompleted) continue;
      final start = _beginn(t);
      if (start == null) continue;
      if (!start.isBefore(bis)) continue;
      // Was laeuft, bleibt stehen; was vorbei ist und nie angefasst wurde,
      // verschwindet nach seiner geplanten Dauer.
      final ende = start.add(Duration(minutes: t.estimatedMinutes));
      if (ende.isBefore(jetzt) && t.status == TodoStatus.pending) continue;
      final fahrt = _fahrt(
          start, ende, t.travelMinutesBefore, t.travelMinutesAfter);
      out.add((
        wann: start,
        zeit: _wann(start, jetzt),
        titel: t.title,
        text: fahrt.isEmpty
            ? '${_wann(start, jetzt)}  ${t.title} (To-do)'
            : '${_wann(start, jetzt)}  ${t.title} (To-do) · $fahrt',
        fahrt: fahrt,
        istTodo: true,
      ));
    }

    out.sort((a, b) => a.wann.compareTo(b.wann));
    return out;
  }

  /// Die Ueberschrift: wie viel heute noch kommt.
  static String titel(List<Zeile> alle) {
    final todos = alle.where((z) => z.istTodo).length;
    final termine = alle.length - todos;
    String stueck(int n, String eins, String viele) =>
        '$n ${n == 1 ? eins : viele}';
    if (termine > 0 && todos > 0) {
      return '${stueck(termine, 'Termin', 'Termine')} und '
          '${stueck(todos, 'To-do', 'To-dos')}';
    }
    if (termine > 0) return stueck(termine, 'Termin', 'Termine');
    return stueck(todos, 'To-do', 'To-dos');
  }

  /// Die Angaben fuer Android.
  ///
  /// Still und bleibend, wie ein Widget: `visibility: public`, damit der
  /// Text auf dem gesperrten Bildschirm steht, und `InboxStyle`, damit
  /// mehrere Zeilen hineinpassen, sobald man sie aufzieht.
  static AndroidNotificationDetails angaben(List<Zeile> alle) {
    final sichtbar = alle.take(maxZeilen).map((z) => z.text).toList();
    final rest = alle.length - sichtbar.length;
    return AndroidNotificationDetails(
      _kanalId,
      'Uebersicht auf dem Sperrbildschirm',
      channelDescription:
          'Was als naechstes ansteht: Termine und eingeplante To-dos.',
      importance: Importance.low,
      priority: Priority.low,
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      ongoing: true,
      autoCancel: false,
      showWhen: false,
      visibility: NotificationVisibility.public,
      category: AndroidNotificationCategory.status,
      styleInformation: InboxStyleInformation(
        sichtbar,
        contentTitle: titel(alle),
        summaryText: rest > 0 ? 'und $rest weitere' : null,
      ),
    );
  }

  // ── Stellen ──────────────────────────────────────────────────────────

  /// Schreibt die Uebersicht neu - oder nimmt sie weg.
  ///
  /// Ohne Argumente holt sie sich alles selbst, und zwar nur aus dem, was
  /// auf dem Geraet liegt: der Abo-Puffer wird hoechstens alle 15 Minuten
  /// erneuert, und eine Uebersicht ist kein Grund, ins Netz zu gehen.
  /// Wirft nie.
  static Future<void> aktualisieren({
    List<CalendarEvent>? termine,
    List<Todo>? todos,
    DateTime? jetzt,
  }) async {
    try {
      final zeit = jetzt ?? DateTime.now();
      // Die Fahrzeiten stehen nicht am Datensatz, sie werden aufgeloest
      // (TravelService.resolve). Ohne das stuende hier nie eine.
      if (!TravelService.isLoaded) await TravelService.load();
      if (!StoppService.istGeladen) await StoppService.load();
      final alleTodos = TravelService.resolveTodos(
          todos ?? await LocalService.getAllTodos());
      final alleTermine =
          TravelService.resolveAll(termine ?? await _termine());
      final alle = zeilen(alleTermine, alleTodos, zeit,
          nurTodos: await nurTodos());

      // Erst das Widget, dann die Meldung: seit Android 16 gibt es den
      // Streifen links neben dem Sperrbildschirm wirklich, und der haengt
      // nicht am Schalter fuer die Meldung.
      await WidgetService.anstehend([
        for (final z in alle)
          {
            'zeit': z.zeit,
            'titel': z.titel,
            'fahrt': z.fahrt,
            'istTodo': z.istTodo
          },
      ]);

      if (!await istAn()) {
        await ReminderService.cancel(meldungsId);
        return;
      }
      if (alle.isEmpty) {
        // Nichts anzuzeigen heisst nichts anzeigen: eine Meldung
        // "nichts steht an" waere nur im Weg.
        await ReminderService.cancel(meldungsId);
        return;
      }
      await ReminderService.zeigen(
        id: meldungsId,
        title: titel(alle),
        body: alle.first.text,
        android: angaben(alle),
        payload: 'sperr_uebersicht',
      );
    } catch (e) {
      FeedbackService.log('Uebersicht nicht schreibbar: $e');
    }
  }

  /// Eigene Termine und die aus den Abos - ohne die, die als Kopie
  /// zurueckkommen.
  static Future<List<CalendarEvent>> _termine() async {
    final eigene = await LocalService.getAllEvents();
    try {
      return [
        ...eigene,
        ...GeraeteSchreiber.ohneZurueckgekommene(
            await IcsService.gepufferteEvents(), eigene),
      ];
    } catch (_) {
      return eigene;
    }
  }
}
