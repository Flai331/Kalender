import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/week/week_day_column.dart';
import 'package:kalender/week/zeit_griffe.dart';

/// Einen Termin an seinen Rändern in der Zeit verziehen.
///
/// Lange drücken verschiebt den ganzen Block — das war schon so. Nach dem
/// Loslassen stehen für ein paar Sekunden zwei Griffe bereit: oben für den
/// Anfang, unten für das Ende.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SnapState.stop();
    ZeitGriffe.resetForTesting();
  });
  tearDown(() {
    SnapState.stop();
    ZeitGriffe.resetForTesting();
  });

  // 8 bis 14 Uhr bei 60 px je Stunde: 1 px = 1 Minute, oben ist 8:00.
  const breite = 300.0;
  const hoehe = 360.0;

  CalendarEvent termin() => CalendarEvent(
        id: 'e1',
        title: 'Training',
        startTime: DateTime(2026, 11, 23, 10),
        endTime: DateTime(2026, 11, 23, 12),
      );

  Todo todo() => Todo(
        id: 't1',
        title: 'Rechnungen',
        createdAt: DateTime(2026, 11, 20),
        estimatedMinutes: 60,
        scheduledDate: DateTime(2026, 11, 23),
        scheduledStartHour: 10,
        scheduledStartMinute: 0,
      );

  /// Baut die Spalte und sammelt, was das Ziehen ergeben hat.
  Future<List<(DateTime, DateTime)>> baue(
    WidgetTester t, {
    List<CalendarEvent> events = const [],
    List<Todo> todos = const [],
    void Function(Todo, DateTime, int)? aufTodo,
  }) async {
    final gezogen = <(DateTime, DateTime)>[];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: breite,
          height: hoehe,
          child: WeekDayColumn(
            day: DateTime(2026, 11, 23),
            events: events,
            todos: todos,
            isToday: true,
            hourHeight: 60,
            startHour: 8,
            endHour: 14,
            onTodoDrop: (_, _, _, _) {},
            onEventDrop: (_, _, _, _) {},
            onEventTap: (_) {},
            onTodoTap: (_) {},
            onTodoToggleDone: (_) {},
            onEventZiehen: (_, a, e) => gezogen.add((a, e)),
            onTodoZiehen: aufTodo,
            showHeader: false,
          ),
        ),
      ),
    ));
    await t.pump();
    return gezogen;
  }

  /// Drückt lange auf den Block und lässt wieder los — danach sind die
  /// Griffe da.
  Future<void> wecken(WidgetTester t, {double auf = 150}) async {
    final geste = await t.startGesture(Offset(breite / 2, auf));
    await t.pump(kLongPressTimeout);
    await geste.up();
    await t.pump();
  }

  testWidgets('ohne Zutun gibt es keine Griffe', (tester) async {
    await baue(tester, events: [termin()]);
    expect(find.byType(Griff), findsNothing,
        reason: 'ein dauerhafter Griff frisst die Fläche zum Antippen');
  });

  testWidgets('nach dem Loslassen stehen zwei Griffe bereit', (tester) async {
    await baue(tester, events: [termin()]);
    await wecken(tester);
    expect(find.byType(Griff), findsNWidgets(2));
  });

  testWidgets('nach ein paar Sekunden sind sie wieder weg', (tester) async {
    await baue(tester, events: [termin()]);
    await wecken(tester);
    await tester.pump(ZeitGriffe.sichtbar + const Duration(seconds: 1));
    await tester.pump();
    expect(find.byType(Griff), findsNothing);
  });

  testWidgets('am oberen Griff wandert der Anfang', (tester) async {
    final gezogen = await baue(tester, events: [termin()]);
    await wecken(tester);
    // 120 px ist 10:00, der obere Griff liegt dort. 30 px nach unten sind
    // 30 Minuten.
    await tester.drag(find.byType(Griff).first, const Offset(0, 30));
    await tester.pump();
    expect(gezogen, [
      (DateTime(2026, 11, 23, 10, 30), DateTime(2026, 11, 23, 12))
    ]);
  });

  testWidgets('am unteren Griff wandert das Ende', (tester) async {
    final gezogen = await baue(tester, events: [termin()]);
    await wecken(tester);
    await tester.drag(find.byType(Griff).last, const Offset(0, 45));
    await tester.pump();
    expect(gezogen, [
      (DateTime(2026, 11, 23, 10), DateTime(2026, 11, 23, 12, 45))
    ]);
  });

  testWidgets('gerastert wird auf fünf Minuten', (tester) async {
    final gezogen = await baue(tester, events: [termin()]);
    await wecken(tester);
    // 17 Pixel sind 17 Minuten - gerundet also eine Viertelstunde.
    await tester.drag(find.byType(Griff).last, const Offset(0, 17));
    await tester.pump();
    expect(gezogen.single.$2, DateTime(2026, 11, 23, 12, 15));
  });

  testWidgets('kürzer als fünf Minuten wird es nicht', (tester) async {
    final gezogen = await baue(tester, events: [termin()]);
    await wecken(tester);
    // Weit über das Ende hinaus nach oben gezogen.
    await tester.drag(find.byType(Griff).first, const Offset(0, 300));
    await tester.pump();
    expect(gezogen.single.$1, DateTime(2026, 11, 23, 11, 55),
        reason: 'fünf Minuten vor dem Ende ist Schluss');
  });

  testWidgets('ein Zug um nichts meldet nichts', (tester) async {
    final gezogen = await baue(tester, events: [termin()]);
    await wecken(tester);
    await tester.drag(find.byType(Griff).last, const Offset(0, 1));
    await tester.pump();
    expect(gezogen, isEmpty, reason: 'ein Pixel ist keine Änderung');
  });

  testWidgets('auch ein eingeplantes To-do lässt sich ziehen',
      (tester) async {
    final gezogen = <(DateTime, int)>[];
    await baue(tester,
        todos: [todo()], aufTodo: (_, a, m) => gezogen.add((a, m)));
    await wecken(tester);
    await tester.drag(find.byType(Griff).last, const Offset(0, 30));
    await tester.pump();
    expect(gezogen, [(DateTime(2026, 11, 23, 10), 90)]);
  });
}
