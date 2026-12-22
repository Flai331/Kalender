import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/week/todo_blatt.dart';

/// Bei vielen To-dos hiess Einplanen: seitwärts durch die Leiste suchen,
/// dann im Kalender zur Stunde scrollen, hin und her. Das Blatt zeigt alle
/// auf einmal, untereinander und mit Suche.
void main() {
  Todo todo(String titel, {String? beschreibung, int minuten = 30}) => Todo(
        id: titel,
        title: titel,
        description: beschreibung ?? '',
        estimatedMinutes: minuten,
        createdAt: DateTime(2026, 1, 1),
      );

  group('Die Suche im Blatt', () {
    final alle = [
      todo('Keller aufräumen'),
      todo('Rechnung bezahlen', beschreibung: 'Stadtwerke'),
      todo('Roller Etiketten zeichnen'),
    ];

    test('ohne Eingabe steht alles da', () {
      expect(TodoBlatt.gefiltert(alle, ''), hasLength(3));
      expect(TodoBlatt.gefiltert(alle, '   '), hasLength(3));
    });

    test('nach einem Stück des Titels', () {
      final treffer = TodoBlatt.gefiltert(alle, 'roll');
      expect(treffer.single.title, 'Roller Etiketten zeichnen');
    });

    test('groß und klein ist egal', () {
      // Wer schnell tippt, tippt klein.
      expect(TodoBlatt.gefiltert(alle, 'KELLER'), hasLength(1));
      expect(TodoBlatt.gefiltert(alle, 'keller'), hasLength(1));
    });

    test('die Beschreibung zählt mit', () {
      final treffer = TodoBlatt.gefiltert(alle, 'stadtwerke');
      expect(treffer.single.title, 'Rechnung bezahlen');
    });

    test('ohne Treffer bleibt die Liste leer', () {
      expect(TodoBlatt.gefiltert(alle, 'Segelboot'), isEmpty);
    });
  });

  group('Das Blatt auf dem Bildschirm', () {
    Future<Todo?> zeige(WidgetTester tester, List<Todo> todos) async {
      Todo? gewaehlt;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                gewaehlt = await TodoBlatt.zeigen(ctx, todos);
              },
              child: const Text('auf'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
      return gewaehlt;
    }

    testWidgets('zeigt jedes offene To-do', (tester) async {
      await zeige(tester, [todo('Keller aufräumen'), todo('Müll raus')]);
      expect(find.text('Keller aufräumen'), findsOneWidget);
      expect(find.text('Müll raus'), findsOneWidget);
    });

    testWidgets('ein Tipp wählt es aus und schließt das Blatt',
        (tester) async {
      final liste = [todo('Keller aufräumen'), todo('Müll raus')];
      Todo? gewaehlt;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                gewaehlt = await TodoBlatt.zeigen(ctx, liste);
              },
              child: const Text('auf'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Müll raus'));
      await tester.pumpAndSettle();
      expect(gewaehlt?.title, 'Müll raus');
      expect(find.text('Keller aufräumen'), findsNothing);
    });

    testWidgets('das Suchfeld siebt aus', (tester) async {
      await zeige(tester, [todo('Keller aufräumen'), todo('Müll raus')]);
      await tester.enterText(find.byType(TextField), 'müll');
      await tester.pumpAndSettle();
      expect(find.text('Keller aufräumen'), findsNothing);
      expect(find.text('Müll raus'), findsOneWidget);
    });

    testWidgets('ohne Treffer sagt es das', (tester) async {
      await zeige(tester, [todo('Keller aufräumen')]);
      await tester.enterText(find.byType(TextField), 'Segelboot');
      await tester.pumpAndSettle();
      expect(find.text('Nichts gefunden'), findsOneWidget);
    });

    testWidgets('eine lange Liste läuft nicht über', (tester) async {
      await zeige(tester,
          [for (var i = 0; i < 40; i++) todo('Aufgabe Nummer $i')]);
      expect(tester.takeException(), isNull);
    });
  });
}
