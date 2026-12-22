import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/services/todo_freigabe_service.dart';
import 'package:kalender/week/todo_freigabe_zeile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Schalter am Termin, so wie man ihn sieht.
///
/// Die Fälle, die man beim bloßen Lesen des Codes übersieht: auf welcher
/// Ebene der Schalter aufgeht (ein einzelnes Vorkommen oder die ganze
/// Serie), und dass eine Einstellung an der Serie nicht wirkungslos bleibt,
/// weil am einzelnen Vorkommen noch etwas Älteres steht.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TodoFreigabe.resetForTesting();
  });

  CalendarEvent termin({String id = 'ics_1', String? uid = 'serie-1'}) =>
      CalendarEvent(
        id: id,
        title: 'Dienst',
        startTime: DateTime(2026, 3, 10, 9),
        endTime: DateTime(2026, 3, 10, 10),
        source: 'ics',
        outlookEventId: uid,
      );

  Future<void> zeige(WidgetTester tester, CalendarEvent e,
          {bool kalenderErlaubt = false}) =>
      tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TodoFreigabeZeile(
            event: e,
            kalenderName: 'Arbeit',
            kalenderErlaubt: kalenderErlaubt,
          ),
        ),
      ));

  testWidgets('ohne Serie gibt es keine Ebenen zu waehlen', (tester) async {
    await zeige(tester, termin(uid: null));

    expect(find.text('Ganze Serie'), findsNothing);
    expect(find.text('Vorgabe'), findsOneWidget);
    expect(find.text('Erlaubt'), findsOneWidget);
    expect(find.text('Blockiert'), findsOneWidget);
  });

  testWidgets('die Vorgabe nennt den Kalender und was er sagt',
      (tester) async {
    await zeige(tester, termin(uid: null));
    expect(find.text('Vorgabe: blockiert (Arbeit)'), findsOneWidget);

    await zeige(tester, termin(uid: null), kalenderErlaubt: true);
    expect(find.text('Vorgabe: erlaubt (Arbeit)'), findsOneWidget);
  });

  testWidgets('bei einer Serie ist die Serie vorgewaehlt', (tester) async {
    await zeige(tester, termin());

    await tester.tap(find.text('Erlaubt'));
    await tester.pumpAndSettle();

    expect(TodoFreigabe.fuerSerie('ics:serie-1'), isTrue);
    expect(TodoFreigabe.fuerTermin('ics_1'), isNull,
        reason: 'die Serie war gemeint, nicht dieses eine Vorkommen');
  });

  testWidgets('steht am Vorkommen etwas, geht der Schalter dort auf',
      (tester) async {
    await TodoFreigabe.setTermin('ics_1', false);
    await zeige(tester, termin());

    await tester.tap(find.text('Erlaubt'));
    await tester.pumpAndSettle();

    expect(TodoFreigabe.fuerTermin('ics_1'), isTrue);
    expect(TodoFreigabe.fuerSerie('ics:serie-1'), isNull);
  });

  testWidgets('die Serie hebt eine alte Einstellung am Vorkommen auf',
      (tester) async {
    await TodoFreigabe.setTermin('ics_1', false);
    await zeige(tester, termin());

    await tester.tap(find.text('Ganze Serie'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Erlaubt'));
    await tester.pumpAndSettle();

    expect(TodoFreigabe.fuerSerie('ics:serie-1'), isTrue);
    // Sonst stuende am Vorkommen weiter „blockiert" und der Schalter sähe
    // aus, als täte er nichts.
    expect(TodoFreigabe.fuerTermin('ics_1'), isNull);
    expect(TodoFreigabe.darfHinein(termin(), kalender: false), isTrue);
  });

  testWidgets('zurueck auf Vorgabe raeumt den Eintrag weg', (tester) async {
    await zeige(tester, termin(uid: null));

    await tester.tap(find.text('Blockiert'));
    await tester.pumpAndSettle();
    expect(TodoFreigabe.fuerTermin('ics_1'), isFalse);

    await tester.tap(find.text('Vorgabe'));
    await tester.pumpAndSettle();
    expect(TodoFreigabe.fuerTermin('ics_1'), isNull);
  });

  testWidgets('im Dialog selbst laeuft nichts ueber', (tester) async {
    // Der Schalter sitzt im Inhalt eines AlertDialog, und der misst seine
    // Breite selbst. Eine Reihe, die sich dort ausdehnen will, fliegt auf
    // einem schmalen Handy aus dem Rahmen — dieser Test faengt das ab.
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (ctx) => TextButton(
            onPressed: () => showDialog<void>(
              context: ctx,
              builder: (_) => AlertDialog(
                title: const Text('Dienst'),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('09:00 - 10:00'),
                    TodoFreigabeZeile(
                      event: termin(),
                      kalenderName: 'Arbeit',
                      kalenderErlaubt: false,
                    ),
                  ],
                ),
              ),
            ),
            child: const Text('auf'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('auf'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('Ganze Serie'), findsOneWidget);
  });

  testWidgets('was gilt, steht als Satz darunter', (tester) async {
    await zeige(tester, termin(uid: null));

    await tester.tap(find.text('Erlaubt'));
    await tester.pumpAndSettle();
    expect(find.text('To-dos lassen sich über diesen Termin legen.'),
        findsOneWidget);

    await tester.tap(find.text('Blockiert'));
    await tester.pumpAndSettle();
    expect(find.text('Über diesen Termin lässt sich nichts legen.'),
        findsOneWidget);
  });
}
