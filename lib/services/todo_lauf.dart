import '../models/calendar_event.dart';
import '../models/todo.dart';
import 'departure_reminder_service.dart';
import 'local_service.dart';
import 'sperr_uebersicht.dart';
import 'sperrbildschirm_service.dart';
import 'widget_service.dart';
import 'shift_service.dart';

/// Was man mit einem eingeplanten To-do machen kann.
///
/// Die Beschriftung steht hier und nicht an den Knoepfen: dasselbe
/// „Pause" soll im Dialog und auf dem Sperrbildschirm stehen, und die
/// Kennung geht als Wort zur Meldung hinaus und kommt von dort zurueck.
enum Lauf {
  start('Start', 'todo_start'),
  pause('Pause', 'todo_pause'),
  weiter('Weiter', 'todo_weiter'),
  fertig('Fertig', 'todo_fertig');

  const Lauf(this.label, this.id);

  /// Was auf dem Knopf steht.
  final String label;

  /// Die Kennung, die ein Knopf der Meldung zurueckmeldet.
  final String id;

  /// Welche Aktion eine Knopf-Kennung meint — null bei allem anderen.
  ///
  /// Android darf eine Meldung beliebig lange liegen lassen: was
  /// zurueckkommt, kann aus einer alten App-Fassung stammen. Darum erst
  /// nachsehen, statt blind zu rechnen.
  static Lauf? ausId(String? id) {
    for (final a in Lauf.values) {
      if (a.id == id) return a;
    }
    return null;
  }
}

/// Anfangen, pausieren, weitermachen, fertig — an einer Stelle.
///
/// Vorher stand das in `week_screen._onTodoTap`, also im Bildschirm. Der
/// Sperrbildschirm kennt aber keinen Bildschirm: seine Knoepfe druecken
/// auch, wenn die App gar nicht laeuft. Beides aus derselben Rechnung, sonst
/// zaehlt die eine Stelle Pausen mit und die andere nicht.
class TodoLauf {
  const TodoLauf._();

  /// Welche Knoepfe zu einem Zustand gehoeren.
  ///
  /// Hoechstens zwei: mehr zeigt Android auf dem Sperrbildschirm ohnehin
  /// nicht verlaesslich an, und mehr braucht es auch nicht.
  static List<Lauf> knoepfe(Todo t) {
    if (t.status == TodoStatus.done || t.isCompleted) return const [];
    return switch (t.status) {
      TodoStatus.pending => const [Lauf.start, Lauf.fertig],
      TodoStatus.started => const [Lauf.pause, Lauf.fertig],
      TodoStatus.paused => const [Lauf.weiter, Lauf.fertig],
      TodoStatus.done => const [],
    };
  }

  /// Was die Dauer dieses Durchgangs fuer kuenftige lehrt.
  ///
  /// Nur bei Wiederholungen, und nur wenn Anfang und Ende bekannt sind:
  /// aus der tatsaechlich gebrauchten Zeit (ohne Pausen) wird der
  /// Durchschnitt der letzten zehn Male die neue Schaetzung.
  static Todo lernzeit(Todo t) {
    if (t.repeatType == RepeatType.none) return t;
    if (t.actualStart == null || t.actualEnd == null) return t;

    final echt =
        t.actualEnd!.difference(t.actualStart!).inMinutes - t.pausedMinutes;
    if (echt <= 0) return t;

    final verlauf = [...t.durationHistory, echt];
    final letzte =
        verlauf.length > 10 ? verlauf.sublist(verlauf.length - 10) : verlauf;
    final schnitt = (letzte.reduce((a, b) => a + b) / letzte.length).round();

    return t.copyWith(durationHistory: letzte, estimatedMinutes: schnitt);
  }

  /// Wie das To-do nach der Aktion aussieht. Reine Rechnung, speichert
  /// nichts.
  static Todo naechster(Todo t, Lauf aktion, DateTime jetzt) =>
      switch (aktion) {
        Lauf.start =>
          t.copyWith(status: TodoStatus.started, actualStart: jetzt),
        Lauf.pause => t.copyWith(
            status: TodoStatus.paused,
            pausedMinutes: t.pausedMinutes +
                (t.pauseStart != null
                    ? jetzt.difference(t.pauseStart!).inMinutes
                    : 0),
            pauseStart: jetzt,
          ),
        Lauf.weiter =>
          t.copyWith(status: TodoStatus.started, pauseStart: null),
        Lauf.fertig => lernzeit(t.markDone(jetzt)),
      };

  /// Alles, was dasselbe To-do noch woanders zeigt.
  ///
  /// Drei Stellen, und keine merkt von selbst etwas: die Knoepfe auf dem
  /// Sperrbildschirm, die Uebersicht darueber und das Widget auf dem
  /// Startbildschirm. Wer hier anfaengt, bekommt dort "Pause"; wer abhakt
  /// oder loescht, sieht es ueberall verschwinden. Jede fuer sich wirft
  /// nicht.
  static Future<void> _nachziehen() async {
    await SperrbildschirmService.aktualisieren();
    await SperrUebersicht.aktualisieren();
    await WidgetService.aktualisieren();
  }

  /// Um wie viele Minuten der Dialog verschieben will - null, wenn es
  /// gar keine Verschiebung war.
  ///
  /// Als Wort statt als eigener Rueckgabewert, weil der Dialog nur eine
  /// Zeichenkette zurueckgibt. Negativ zieht vor.
  static int? minutenAus(String? ergebnis) {
    if (ergebnis == null || !ergebnis.startsWith('shift:')) return null;
    return int.tryParse(ergebnis.substring(6));
  }

  /// Das To-do um [minuten] spaeter (oder frueher). Reine Rechnung.
  ///
  /// Gerechnet wird in Minuten auf ein DateTime: das traegt den
  /// Tageswechsel von selbst mit, und in der Nacht der Zeitumstellung
  /// traefe eine addierte Dauer die falsche Uhrzeit. Was nicht eingeplant
  /// ist, bleibt wie es ist - es gibt keine Zeit, die sich verschieben
  /// liesse.
  static Todo verschoben(Todo t, int minuten) {
    final tag = t.scheduledDate;
    final std = t.scheduledStartHour;
    if (tag == null || std == null) return t;
    final neu = DateTime(tag.year, tag.month, tag.day, std,
        (t.scheduledStartMinute ?? 0) + minuten);
    return t.copyWith(
      scheduledDate: DateTime(neu.year, neu.month, neu.day),
      scheduledStartHour: neu.hour,
      scheduledStartMinute: neu.minute,
    );
  }

  /// Verschiebt und speichert.
  static Future<void> verschieben(Todo t, int minuten) async {
    final neu = verschoben(t, minuten);
    if (identical(neu, t)) return;
    await LocalService.saveTodo(neu);
    await _nachziehen();
  }

  /// Nimmt eine Verschiebung zurueck.
  ///
  /// Nicht einfach LocalService.saveTodo: sonst stuende auf dem
  /// Sperrbildschirm und im Widget weiter die neue Zeit.
  static Future<void> zurueck(Todo vorher) async {
    await LocalService.saveTodo(vorher);
    await _nachziehen();
  }

  /// Was der Status-Dialog zurueckgibt, auf das To-do angewendet.
  ///
  /// `true`, wenn es eine Lauf-Aktion war und sie erledigt ist. `edit`,
  /// `delete` und `unschedule` gehoeren nicht hierher: die braucht jeder
  /// Bildschirm anders.
  static Future<bool> ausDialog(String? ergebnis, Todo t) async {
    final minuten = minutenAus(ergebnis);
    if (minuten != null) {
      await verschieben(t, minuten);
      return true;
    }
    final aktion = switch (ergebnis) {
      'start' => Lauf.start,
      'pause' => Lauf.pause,
      'resume' => Lauf.weiter,
      'done' => Lauf.fertig,
      _ => null,
    };
    if (aktion == null) return false;
    await anwenden(t, aktion);
    return true;
  }

  /// Ein To-do ganz weg — mit allem, was von ihm noch irgendwo steht.
  ///
  /// Nicht `LocalService.deleteTodo` allein: ein geloeschtes To-do liess
  /// vorher seine Meldungen stehen. Der Wecker zum Losfahren wurde an einer
  /// Stelle abgesagt und an zwei anderen nicht, und auf dem Sperrbildschirm
  /// blieb es bis zum naechsten Durchgang einfach liegen.
  static Future<void> loeschen(String todoId) async {
    await LocalService.deleteTodo(todoId);
    await DepartureReminderService.cancelFor(todoId);
    await _nachziehen();
  }

  /// Wendet die Aktion an und speichert.
  ///
  /// Gibt zurueck, um wie viele Minuten der Zeitplan dahinter verschoben
  /// wurde — 0, wenn nichts verschoben wurde. Der Bildschirm sagt es dem
  /// Benutzer, der Sperrbildschirm schweigt darueber.
  static Future<int> anwenden(Todo t, Lauf aktion, {DateTime? jetzt}) async {
    final zeit = jetzt ?? DateTime.now();
    await LocalService.saveTodo(naechster(t, aktion, zeit));
    // Der Sperrbildschirm zeigt denselben Zustand: wer hier anfaengt,
    // bekommt dort "Pause", und wer abhakt, sieht die Meldung gehen —
    // egal, ob gerade der Dialog, der Haken im Block oder ein Knopf auf dem
    // Sperrbildschirm gedrueckt wurde.
    await _nachziehen();
    if (aktion != Lauf.fertig) return 0;

    // Mit dem **alten** To-do gerechnet: die Verschiebung ergibt sich aus
    // geplantem und echtem Ende, und das geplante Ende steht nur dort noch.
    final delta = ShiftService.computeDelta(todo: t, actualEnd: zeit);
    if (delta.abs() < 2) return 0;
    await ShiftService.shiftAfterTodo(completedTodo: t, deltaMinutes: delta);
    return delta;
  }

  /// Dasselbe, aber das To-do wird erst geholt.
  ///
  /// Fuer die Knoepfe der Meldung: von dort kommt nur eine Kennung zurueck,
  /// und der Stand in der Datenbank kann inzwischen ein anderer sein.
  /// Gibt das geaenderte To-do zurueck, oder null, wenn es das nicht mehr
  /// gibt oder die Aktion zu seinem Zustand nicht passt.
  static Future<Todo?> nachId(String todoId, Lauf aktion,
      {DateTime? jetzt}) async {
    final t = await LocalService.getTodoById(todoId);
    if (t == null) return null;
    if (!knoepfe(t).contains(aktion)) return null;
    final zeit = jetzt ?? DateTime.now();
    await anwenden(t, aktion, jetzt: zeit);
    return naechster(t, aktion, zeit);
  }
}
