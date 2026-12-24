import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/todos/todo_status_dialog.dart';
import 'package:kalender/week/event_status_dialog.dart';

/// Die Leiste unten am Handy.
///
/// Auf einem Gerät mit Navigationsleiste lagen die unteren Knöpfe der
/// Blätter dahinter und waren nur halb zu sehen — aufgefallen auf einem
/// Pixel 9 Pro XL.
void main() {
  const leiste = 48.0;

  Todo todo({List<SubTask> teile = const []}) => Todo(
        id: 't1',
        title: 'Roller Etiketten Zeichnen',
        estimatedMinutes: 90,
        scheduledDate: DateTime(2026, 12, 24),
        scheduledStartHour: 20,
        scheduledStartMinute: 30,
        subTasks: teile,
        createdAt: DateTime(2026, 12, 1),
      );

  /// Das Blatt so oeffnen, wie es wirklich aufgeht: als Modal ueber dem
  /// Navigator. Von Hand hingestellt sitzt es sonst ganz woanders, und der
  /// Test pruefte nichts.
  Future<void> zeige(WidgetTester tester, Todo t) async {
    // Die Flaeche wirklich so gross machen: die MediaQuery allein aendert
    // nur, was die App glaubt, nicht wohin gezeichnet wird.
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (ctx, child) => MediaQuery(
        data: const MediaQueryData(
          size: Size(400, 800),
          padding: EdgeInsets.only(bottom: leiste),
          viewPadding: EdgeInsets.only(bottom: leiste),
        ),
        child: child!,
      ),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () => TodoStatusDialog.show(context: ctx, todo: t),
              child: const Text('auf'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
  }

  testWidgets('der unterste Knopf bleibt über der Leiste', (tester) async {
    await zeige(tester, todo());
    final unten = tester.getBottomRight(find.text('Löschen')).dy;
    expect(unten, lessThan(800 - leiste),
        reason: 'sonst liegt er hinter der Leiste des Handys');
  });

  testWidgets('mit vielen Teilschritten läuft nichts über', (tester) async {
    // Vorher war das Blatt eine Spalte ohne Scroller: zu viele Zeilen und
    // Flutter malt den gelb-schwarzen Balken.
    await zeige(
      tester,
      todo(teile: [
        for (var i = 0; i < 20; i++)
          SubTask(id: 's$i', title: 'Schritt $i', isDone: false),
      ]),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
  });

  testWidgets('auch das Blatt am Termin', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final event = CalendarEvent(
      id: 'e1',
      title: 'Werkstatt',
      startTime: DateTime(2026, 12, 24, 20, 30),
      endTime: DateTime(2026, 12, 24, 22),
      source: 'app',
    );
    await tester.pumpWidget(MaterialApp(
      builder: (ctx, child) => MediaQuery(
        data: const MediaQueryData(
          size: Size(400, 800),
          padding: EdgeInsets.only(bottom: leiste),
          viewPadding: EdgeInsets.only(bottom: leiste),
        ),
        child: child!,
      ),
      home: Builder(
        builder: (ctx) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () =>
                  EventStatusDialog.show(context: ctx, event: event),
              child: const Text('auf'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(find.text('Löschen')).dy,
        lessThan(800 - leiste));
  });
}
