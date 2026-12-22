import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/week/week_day_column.dart';

/// Ein Zug mit dem Finger kann nicht scrollen. Bei vielen To-dos hieß das:
/// in der Leiste suchen, im Kalender zur Stunde scrollen, hin und her.
/// Jetzt nimmt ein Tipp das To-do in die Hand, und ein zweiter Tipp im
/// Kalender setzt es ab — dazwischen darf man scrollen.
void main() {
  final tag = DateTime(2026, 3, 10);

  Future<List<(DateTime, int, int)>> zeige(
    WidgetTester tester, {
    required bool tippModus,
  }) async {
    final getippt = <(DateTime, int, int)>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 200,
          height: 240,
          child: WeekDayColumn(
            day: tag,
            events: const [],
            todos: const [],
            isToday: false,
            hourHeight: 60,
            startHour: 8,
            endHour: 12,
            showHeader: false,
            onTodoDrop: (_, __, ___, ____) {},
            onEventDrop: (_, __, ___, ____) {},
            onEventTap: (_) {},
            onTodoTap: (_) {},
            onTodoToggleDone: (_) {},
            tippModus: tippModus,
            onLeerTipp: (d, h, m) => getippt.add((d, h, m)),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    return getippt;
  }

  testWidgets('mit einem To-do in der Hand setzt ein Tipp es ab',
      (tester) async {
    final getippt = await zeige(tester, tippModus: true);
    final feld = tester.getRect(find.byType(WeekDayColumn));
    // 60 px unter dem Anfang sind bei 60 px je Stunde genau eine Stunde:
    // aus 8 Uhr wird 9 Uhr.
    await tester.tapAt(feld.topLeft + const Offset(100, 60));
    await tester.pump();
    expect(getippt, hasLength(1));
    expect(getippt.single.$1, tag);
    expect(getippt.single.$2, 9);
  });

  testWidgets('die Uhrzeit rastet wie beim Ziehen', (tester) async {
    final getippt = await zeige(tester, tippModus: true);
    final feld = tester.getRect(find.byType(WeekDayColumn));
    // 70 px sind 9:10 — wer dorthin tippt, meint nicht zehn nach.
    await tester.tapAt(feld.topLeft + const Offset(100, 70));
    await tester.pump();
    expect(getippt.single.$3 % 5, 0,
        reason: 'gerastet wird auf volle Schritte, nicht auf die Minute');
  });

  testWidgets('ohne etwas in der Hand passiert beim Tippen nichts',
      (tester) async {
    // Sonst wäre jeder Tipp in den Kalender ein Versehen.
    final getippt = await zeige(tester, tippModus: false);
    final feld = tester.getRect(find.byType(WeekDayColumn));
    await tester.tapAt(feld.topLeft + const Offset(100, 60));
    await tester.pump();
    expect(getippt, isEmpty);
  });
}
