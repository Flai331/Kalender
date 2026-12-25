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

  /// Welche Meldung zuletzt die obere war.
  ///
  /// Noetig, weil Android den **Kanal** einer Meldung, die schon steht, bei
  /// einer Aktualisierung nicht zuverlaessig wechselt: aus der oberen wird
  /// eine untere, indem die alte erst weggenommen und dann neu gestellt
  /// wird. Ohne das bliebe das, was einmal oben stand, fuer immer oben.
  static const _prefOben = 'todo_sperr_oben';

  /// Wie lange eine Meldung nach dem geplanten Ende noch stehen bleibt.
  ///
  /// Etwas Nachlauf, weil man selten auf die Minute fertig ist — aber nicht
  /// endlos: was gestern anstand und nie angefasst wurde, gehoert nicht auf
  /// den Sperrbildschirm.
  static const nachlaufMinuten = 60;

  /// Wie weit nach vorn ueberhaupt gestellt wird.
  static const _horizont = Duration(days: 7);

  /// Unter diesem Namen meldet die laufende App ihren Briefkasten an.
  ///
  /// Der Knopfdruck landet in einer eigenen Flutter-Maschine, und die
  /// schreibt durch eine eigene Verbindung in die Datenbank. Drift meldet
  /// nur eigene Schreibvorgaenge: ohne eine Nachricht hierher faerbt sich
  /// der Block im Kalender erst, wenn die App das naechste Mal von vorn
  /// liest. Genau das war zu sehen — gedrueckt, aber nichts passiert.
  static const portName = 'kalender_sperrbildschirm';

  static const _kanalId = 'todo_sperre';

  /// Eigener Kanal fuer das, was als naechstes dran ist.
  ///
  /// Die Stufe gehoert bei Android zum Kanal, nicht zur einzelnen Meldung.
  /// Zwei Stufen brauchen also zwei Kanaele — und genau daran haengt, dass
  /// das naechste To-do oben steht und die uebrigen darunter.
  static const _kanalIdNaechst = 'todo_sperre_naechst';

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

  static bool _laeuft(Todo t) =>
      t.status == TodoStatus.started || t.status == TodoStatus.paused;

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

    // Die Reihenfolge ist die der To-dos selbst: was laeuft, steht vorn —
    // das ist das, woran man gerade sitzt — dann der Rest nach Anfangszeit.
    // Der erste aus dieser Liste ist "am naechsten dran" und bekommt die
    // aufgeklappte Meldung.
    out.sort((a, b) {
      final ra = _laeuft(a) ? 0 : 1, rb = _laeuft(b) ? 0 : 1;
      if (ra != rb) return ra - rb;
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

  /// Woher die Reihenfolge auf dem Sperrbildschirm kommt.
  ///
  /// Android sortiert innerhalb einer Stufe nach `when`, und zwar das
  /// **neueste** zuerst. Gewollt ist das Gegenteil: was als naechstes
  /// ansteht, soll oben stehen. Also wird die Anfangszeit umgedreht — je
  /// frueher der Anfang, desto groesser die Zahl. Angezeigt wird sie nicht
  /// (`showWhen: false`), sie ordnet nur.
  static final int _wendepunkt = DateTime(2100).millisecondsSinceEpoch;

  static int reihung(Todo t) {
    final start = beginn(t);
    if (start == null) return 0;
    return _wendepunkt - start.millisecondsSinceEpoch;
  }

  /// Die Angaben fuer Android.
  ///
  /// Leise und ohne Klingeln: das ist keine Erinnerung, sondern eine
  /// Schaltflaeche. `visibility: public` ist der Punkt, an dem der Text auf
  /// dem **gesperrten** Bildschirm ueberhaupt lesbar wird; ohne das steht
  /// dort nur, dass es eine Meldung gibt. `ongoing` nur, solange wirklich
  /// etwas laeuft — was bloss ansteht, darf man wegwischen.
  /// [naechstes] ist das, was als naechstes dran ist: es bekommt einen
  /// **eigenen Kanal** mit normaler Stufe und einen aufklappbaren Text.
  /// Beides zusammen macht den Unterschied: Android stellt leise Meldungen
  /// (`Importance.low`) ab Android 12 in einen eigenen Abschnitt *unter* die
  /// uebrigen, und nur ein aufgeklappter Eintrag zeigt seine Knoepfe, ohne
  /// dass man ihn erst auseinanderzieht. Die anderen stehen darunter, in der
  /// Reihenfolge ihrer Anfangszeit.
  static AndroidNotificationDetails angaben(Todo t,
      {bool naechstes = false}) {
    final laeuft = _laeuft(t);
    return AndroidNotificationDetails(
      naechstes ? _kanalIdNaechst : _kanalId,
      naechstes ? 'Naechstes To-do' : 'Weitere anstehende To-dos',
      channelDescription:
          'Anstehende To-dos auf dem Sperrbildschirm starten und beenden.',
      importance: naechstes ? Importance.defaultImportance : Importance.low,
      priority: naechstes ? Priority.defaultPriority : Priority.low,
      // Auch das naechste bleibt still: der Hinweis vorher ist eine andere
      // Meldung, diese hier ist nur zum Druecken da.
      playSound: false,
      enableVibration: false,
      onlyAlertOnce: true,
      ongoing: laeuft,
      autoCancel: false,
      visibility: NotificationVisibility.public,
      category: AndroidNotificationCategory.progress,
      when: reihung(t),
      showWhen: false,
      styleInformation:
          naechstes ? BigTextStyleInformation(text(t)) : null,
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

        final dran = anstehende(todos, zeit, std);
        // Wechselt die obere Meldung, muessen beide Betroffenen einmal weg:
        // die alte obere, die nach unten rutscht, und die neue obere, die
        // bisher unten stand. Ein Kanalwechsel an Ort und Stelle greift
        // nicht.
        final obenNeu = dran.isEmpty ? null : meldungsId(dran.first.id);
        final obenAlt = prefs.getInt(_prefOben);
        if (obenAlt != obenNeu) {
          final bleiben = dran.map((t) => meldungsId(t.id)).toSet();
          for (final id in [obenAlt, obenNeu]) {
            // Nur fuer die, die gleich wieder gestellt werden. Was ganz
            // wegfaellt, nimmt weiter unten ohnehin seinen Abschied.
            if (id != null && alt.contains(id) && bleiben.contains(id)) {
              await ReminderService.cancel(id);
            }
          }
        }
        if (obenNeu == null) {
          await prefs.remove(_prefOben);
        } else {
          await prefs.setInt(_prefOben, obenNeu);
        }

        for (var i = 0; i < dran.length; i++) {
          final t = dran[i];
          final id = meldungsId(t.id);
          try {
            await ReminderService.zeigen(
              id: id,
              title: t.title,
              body: text(t),
              android: angaben(t, naechstes: i == 0),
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
      // Neu gezeichnet wird alles, nicht nur diese eine Meldung — das
      // besorgt [TodoLauf.anwenden] selbst, von hier aus wie aus der App.
      // Aus "Start" wird dabei "Pause", was gerade angefangen hat, rueckt
      // nach oben und klappt auf, und ein abgehaktes verschwindet. Wer nur
      // die eine Meldung ersetzt, haette zwei aufgeklappte oder gar keine.
    } catch (e) {
      FeedbackService.log('Knopf "$aktionsId" nicht ausfuehrbar: $e');
    }
  }
}
