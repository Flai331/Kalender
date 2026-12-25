import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/calendar_event.dart';
import '../models/todo.dart';
import 'feedback_service.dart';
import 'geraete_schreiber.dart';
import 'ics_service.dart';
import 'local_service.dart';
import 'reminder_service.dart';

/// Eine Zeile der Uebersicht: wann, was, und ob es ein To-do ist.
typedef Zeile = ({DateTime wann, String text, bool istTodo});

/// Was als naechstes ansteht \u2014 Termine und To-dos \u2014 auf dem
/// Sperrbildschirm.
///
/// **Warum eine Meldung und kein Widget.** Echte Sperrbildschirm-Widgets
/// gibt es auf Android-Telefonen nicht: Android hat sie mit 5.0 abgeschafft,
/// und was Samsung und Android 16 dort zeigen, ist dem Hersteller
/// vorbehalten. Eine stille, bleibende Meldung mit `visibility: public` ist
/// die Stelle, an der eine App auf dem gesperrten Bildschirm etwas
/// hinschreiben kann \u2014 aufklappbar, mit bis zu [maxZeilen] Eintraegen.
///
/// Getrennt von den Knoepfen zum Starten und Beenden: das hier ist zum
/// Lesen, das andere zum Druecken.
class SperrUebersicht {
  const SperrUebersicht._();

  /// Ob die Uebersicht gezeigt wird.
  static const prefAn = 'sperr_uebersicht_an';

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

  // ── Was dasteht ──────────────────────────────────────────────────────

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  /// Die Uhrzeit, und bei morgen auch der Tag.
  ///
  /// Ohne das stuende \u002208:00\u0022 fuer etwas, das erst in sechzehn Stunden
  /// anfaengt \u2014 auf einem gesperrten Bildschirm liest das niemand richtig.
  static String _wann(DateTime t, DateTime jetzt) {
    final heute = DateTime(jetzt.year, jetzt.month, jetzt.day);
    final tag = DateTime(t.year, t.month, t.day);
    if (tag == heute) return _hm(t);
    if (tag == DateTime(heute.year, heute.month, heute.day + 1)) {
      return 'morgen ${_hm(t)}';
    }
    return '${t.day}.${t.month}. ${_hm(t)}';
  }

  /// Der geplante Anfang eines To-dos \u2014 null, wenn es nicht eingeplant ist.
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
      {Duration? fenster}) {
    final bis = jetzt.add(fenster ?? vorschau);
    final out = <Zeile>[];

    for (final e in termine) {
      if (e.infoOnly) continue;
      if (!e.startTime.isBefore(bis)) continue;
      if (e.endTime.isBefore(jetzt)) continue;
      final wann = e.isAllDay ? 'ganztägig' : _wann(e.startTime, jetzt);
      out.add((wann: e.startTime, text: '$wann  ${e.title}', istTodo: false));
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
      out.add((
        wann: start,
        text: '${_wann(start, jetzt)}  ${t.title} (To-do)',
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

  /// Schreibt die Uebersicht neu \u2014 oder nimmt sie weg.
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
      if (!await istAn()) {
        await ReminderService.cancel(meldungsId);
        return;
      }
      final zeit = jetzt ?? DateTime.now();
      final alleTodos = todos ?? await LocalService.getAllTodos();
      final alleTermine = termine ?? await _termine();
      final alle = zeilen(alleTermine, alleTodos, zeit);
      if (alle.isEmpty) {
        // Nichts anzuzeigen heisst nichts anzeigen: eine Meldung
        // \u0022nichts steht an\u0022 waere nur im Weg.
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

  /// Eigene Termine und die aus den Abos \u2014 ohne die, die als Kopie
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
