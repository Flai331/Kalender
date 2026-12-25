import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/todo.dart';
import 'feedback_service.dart';
import 'local_service.dart';
import 'reminder_service.dart';
import 'todo_lauf.dart';

/// Anstehende To-dos auf dem Sperrbildschirm starten, pausieren, beenden.
///
/// Wer gerade anfaengt, hat das Handy in der Hand und nicht die App offen.
/// Darum steht zu jedem To-do, das in den naechsten Stunden ansteht, eine
/// Meldung mit zwei Knoepfen auf dem Sperrbildschirm — und die druecken,
/// ohne dass die App aufgeht.
///
/// Wie viele Stunden vorher, ist einstellbar (Vorgabe [stundenVorgabe],
/// `0` = aus).
class SperrbildschirmService {
  const SperrbildschirmService._();

  /// Wie viele Stunden im Voraus ein To-do auf den Sperrbildschirm kommt.
  static const prefStunden = 'todo_sperr_stunden';

  /// Zwei Stunden: weit genug, um sich darauf einzustellen, nah genug, dass
  /// nicht der ganze Tag auf dem Sperrbildschirm steht.
  static const stundenVorgabe = 2;

  /// Die Kennungen der Meldungen, die gerade stehen oder gestellt sind.
  ///
  /// Ohne diese Liste bliebe eine Meldung zu einem geloeschten oder
  /// verschobenen To-do fuer immer auf dem Sperrbildschirm stehen.
  static const _prefGezeigt = 'todo_sperr_meldungen';

  /// Wie lange eine Meldung nach dem geplanten Ende noch stehen bleibt.
  ///
  /// Etwas Nachlauf, weil man selten auf die Minute fertig ist — aber nicht
  /// endlos: was gestern anstand und nie angefasst wurde, gehoert nicht auf
  /// den Sperrbildschirm.
  static const nachlaufMinuten = 60;

  /// Wie weit nach vorn ueberhaupt gestellt wird.
  static const _horizont = Duration(days: 7);

  static const _kanalId = 'todo_sperre';

  /// Die eingestellte Vorlaufzeit in Stunden.
  static Future<int> stunden() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(prefStunden) ?? stundenVorgabe;
  }

  static Future<void> setStunden(int wert) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(prefStunden, wert);
    await aktualisieren();
  }

  // ── Wer gehoert dorthin ──────────────────────────────────────────────

  /// Der geplante Anfang eines To-dos — null, wenn es nicht eingeplant ist.
  static DateTime? beginn(Todo t) {
    final tag = t.scheduledDate;
    final std = t.scheduledStartHour;
    if (tag == null || std == null) return null;
    return DateTime(
        tag.year, tag.month, tag.day, std, t.scheduledStartMinute ?? 0);
  }

  /// Minuten dazurechnen statt eine Dauer addieren: in der Nacht der
  /// Zeitumstellung traefe eine addierte Dauer die falsche Uhrzeit.
  static DateTime _plusMinuten(DateTime t, int minuten) =>
      DateTime(t.year, t.month, t.day, t.hour, t.minute + minuten);

  /// Welche To-dos jetzt auf den Sperrbildschirm gehoeren.
  ///
  /// Reine Rechnung, damit sie sich pruefen laesst. Drei Regeln:
  /// - was laeuft oder pausiert, bleibt — sonst liesse es sich nicht mehr
  ///   beenden, und genau das ist der Knopf, den man dann braucht
  /// - was in den naechsten [stunden] Stunden anfaengt, kommt dazu
  /// - was laengst vorbei ist, faellt nach [nachlaufMinuten] wieder weg
  static List<Todo> anstehende(
      List<Todo> todos, DateTime jetzt, int stunden) {
    if (stunden <= 0) return const [];
    final out = <Todo>[];

    for (final t in todos) {
      if (t.status == TodoStatus.done || t.isCompleted) continue;
      if (t.status == TodoStatus.started || t.status == TodoStatus.paused) {
        out.add(t);
        continue;
      }
      final start = beginn(t);
      if (start == null) continue;
      if (start.isAfter(_plusMinuten(jetzt, stunden * 60))) continue;
      final weg = _plusMinuten(start, t.estimatedMinutes + nachlaufMinuten);
      if (weg.isBefore(jetzt)) continue;
      out.add(t);
    }

    out.sort((a, b) {
      final sa = beginn(a), sb = beginn(b);
      if (sa == null || sb == null) return sa == null ? 1 : -1;
      return sa.compareTo(sb);
    });
    return out;
  }

  /// Wann die Meldung zu einem To-do von selbst erscheinen soll — null,
  /// wenn das schon vorbei ist oder zu weit weg.
  ///
  /// Dass die App gerade laeuft, ist nicht die Regel: ohne gestellten Wecker
  /// erschiene die Meldung erst, wenn man die App zufaellig oeffnet — also
  /// genau dann nicht, wenn sie gebraucht wird.
  static DateTime? wecker(Todo t, DateTime jetzt, int stunden) {
    if (stunden <= 0) return null;
    if (t.status == TodoStatus.done || t.isCompleted) return null;
    if (t.status != TodoStatus.pending) return null;
    final start = beginn(t);
    if (start == null) return null;
    final at = _plusMinuten(start, -stunden * 60);
    if (!at.isAfter(jetzt)) return null;
    if (at.isAfter(jetzt.add(_horizont))) return null;
    return at;
  }

  // ── Kennungen ────────────────────────────────────────────────────────

  /// Die Kennung der Meldung zu einem To-do.
  ///
  /// Aus einem eigenen Wort gerechnet: dasselbe To-do kann auch einen
  /// Hinweis zum Anstehen und einen Wecker zum Losfahren haben, und zwei
  /// Meldungen mit derselben Zahl ueberschreiben einander.
  static int meldungsId(String todoId) =>
      'sperre:$todoId'.hashCode & 0x3FFFFFFF;

  /// Was als Nutzlast mitgeht, damit der Knopf weiss, welches To-do gemeint
  /// ist.
  static String nutzlast(String todoId) => 'sperre:$todoId';

  /// Das To-do aus der Nutzlast — null, wenn die Meldung nicht von hier ist.
  static String? todoAus(String? nutzlast) =>
      nutzlast != null && nutzlast.startsWith('sperre:') && nutzlast.length > 7
          ? nutzlast.substring(7)
          : null;

  // ── Die Meldung ──────────────────────────────────────────────────────

  static String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:'
      '${t.minute.toString().padLeft(2, '0')}';

  /// Was unter dem Titel steht.
  static String text(Todo t) {
    switch (t.status) {
      case TodoStatus.started:
        final seit = t.actualStart;
        return seit == null ? 'Läuft' : 'Läuft seit ${_hm(seit)}';
      case TodoStatus.paused:
        final seit = t.pauseStart;
        return seit == null ? 'Pausiert' : 'Pausiert seit ${_hm(seit)}';
      case TodoStatus.pending:
      case TodoStatus.done:
        final start = beginn(t);
        final dauer = '${t.estimatedMinutes} Min.';
        return start == null
            ? dauer
            : 'Steht um ${_hm(start)} an · $dauer';
    }
  }

  /// Die Angaben fuer Android.
  ///
  /// Leise und ohne Klingeln: das ist keine Erinnerung, sondern eine
  /// Schaltflaeche. `visibility: public` ist der Punkt, an dem der Text auf
  /// dem **gesperrten** Bildschirm ueberhaupt lesbar wird; ohne das steht
  /// dort nur, dass es eine Meldung gibt. `ongoing` nur, solange wirklich
  /// etwas laeuft — was bloss ansteht, darf man wegwischen.
  static AndroidNotificationDetails angaben(Todo t) {
    final laeuft =
        t.status == TodoStatus.started || t.status == TodoStatus.paused;
    return AndroidNotificationDetails(
      _kanalId,
      'To-dos steuern',
      channelDescription:
          'Anstehende To-dos auf dem Sperrbildschirm starten und beenden.',
      importance: Importance.low,
      priority: Priority.low,
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      ongoing: laeuft,
      autoCancel: false,
      visibility: NotificationVisibility.public,
      category: AndroidNotificationCategory.progress,
      actions: [
        for (final a in TodoLauf.knoepfe(t))
          AndroidNotificationAction(
            a.id,
            a.label,
            // Beides ist der eigentliche Zweck: der Druck soll etwas tun,
            // ohne die App aufzureissen, und die Meldung soll danach
            // stehen bleiben — mit den Knoepfen, die jetzt passen.
            showsUserInterface: false,
            cancelNotification: false,
          ),
      ],
    );
  }

  // ── Stellen und Aufraeumen ───────────────────────────────────────────

  /// Bringt den Sperrbildschirm auf den Stand der Dinge.
  ///
  /// Laeuft nach jeder Aenderung an einem To-do mit — zeigt, was ansteht,
  /// stellt Wecker fuer das, was erst spaeter ansteht, und nimmt weg, was
  /// keiner mehr braucht. Wirft nie: eine Meldung, die Android ablehnt,
  /// darf weder den Start noch die anderen Meldungen kippen.
  static Future<void> aktualisieren({DateTime? jetzt}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final std = prefs.getInt(prefStunden) ?? stundenVorgabe;
      final alt = (prefs.getStringList(_prefGezeigt) ?? const <String>[])
          .map(int.tryParse)
          .whereType<int>()
          .toSet();

      final neu = <int>{};
      if (std > 0) {
        final zeit = jetzt ?? DateTime.now();
        final todos = await LocalService.getAllTodos();

        for (final t in anstehende(todos, zeit, std)) {
          final id = meldungsId(t.id);
          try {
            await ReminderService.zeigen(
              id: id,
              title: t.title,
              body: text(t),
              android: angaben(t),
              payload: nutzlast(t.id),
            );
            neu.add(id);
          } catch (e) {
            FeedbackService.log(
                'To-do "${t.title}" nicht auf den Sperrbildschirm: $e');
          }
        }

        for (final t in todos) {
          final at = wecker(t, zeit, std);
          if (at == null) continue;
          final id = meldungsId(t.id);
          if (neu.contains(id)) continue;
          try {
            await ReminderService.planenMit(
              id: id,
              title: t.title,
              body: text(t),
              scheduledAt: at,
              android: angaben(t),
              payload: nutzlast(t.id),
            );
            neu.add(id);
          } catch (e) {
            FeedbackService.log(
                'To-do "${t.title}" nicht fuer den Sperrbildschirm '
                'stellbar: $e');
          }
        }
      }

      for (final id in alt.difference(neu)) {
        await ReminderService.cancel(id);
      }
      await prefs.setStringList(
          _prefGezeigt, neu.map((i) => i.toString()).toList());
    } catch (e) {
      FeedbackService.log('Sperrbildschirm nicht aktualisierbar: $e');
    }
  }

  /// Ein Knopf wurde gedrueckt.
  ///
  /// Kommt aus zwei Richtungen: laeuft die App, aus ihrem eigenen Rueckruf;
  /// laeuft sie nicht, aus der Hintergrund-Maschine, die Android dafuer
  /// startet. Beide Wege enden hier, damit es nur eine Rechnung gibt.
  static Future<void> behandeln(String? aktionsId, String? payload) async {
    final aktion = Lauf.ausId(aktionsId);
    final todoId = todoAus(payload);
    if (aktion == null || todoId == null) return;
    try {
      final neu = await TodoLauf.nachId(todoId, aktion);
      if (neu == null) {
        // Das To-do gibt es nicht mehr, oder der Knopf passt nicht mehr zu
        // seinem Zustand: die Meldung ist von gestern, also weg damit.
        await ReminderService.cancel(meldungsId(todoId));
        return;
      }
      if (aktion == Lauf.fertig) {
        await ReminderService.cancel(meldungsId(todoId));
        return;
      }
      // Dieselbe Kennung, neue Knoepfe: aus „Start" wird „Pause".
      await ReminderService.zeigen(
        id: meldungsId(todoId),
        title: neu.title,
        body: text(neu),
        android: angaben(neu),
        payload: nutzlast(todoId),
      );
    } catch (e) {
      FeedbackService.log('Knopf "$aktionsId" nicht ausfuehrbar: $e');
    }
  }
}
