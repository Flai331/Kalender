import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/services/todo_lauf.dart';
import 'package:kalender/todos/todo_status_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// To-dos um 5, 10, 15 oder eine eigene Zahl Minuten verschieben.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Todo todo({int stunde = 9, int minute = 0, bool geplant = true}) => Todo(
        id: 't1',
        createdAt: DateTime(2026, 11, 1),
        title: 'Keller',
        description: '',
        estimatedMinutes: 30,
        scheduledDate: geplant ? DateTime(2026, 11, 23) : null,
        scheduledStartHour: geplant ? stunde : null,
        scheduledStartMinute: geplant ? minute : null,
      );

  group('Die Rechnung', () {
    test('spaeter, auch ueber die volle Stunde', () {
      final a = TodoLauf.verschoben(todo(minute: 50), 15);
      expect(a.scheduledStartHour, 10);
      expect(a.scheduledStartMinute, 5);
      expect(a.scheduledDate, DateTime(2026, 11, 23));
    });

    test('minus zieht vor', () {
      final a = TodoLauf.verschoben(todo(stunde: 9, minute: 5), -10);
      expect(a.scheduledStartHour, 8);
      expect(a.scheduledStartMinute, 55);
    });

    test('ueber Mitternacht wechselt der Tag mit', () {
      final a = TodoLauf.verschoben(todo(stunde: 23, minute: 55), 10);
      expect(a.scheduledDate, DateTime(2026, 11, 24));
      expect(a.scheduledStartHour, 0);
      expect(a.scheduledStartMinute, 5);
    });

    test('und zurueck ueber Mitternacht genauso', () {
      final a = TodoLauf.verschoben(todo(stunde: 0, minute: 5), -10);
      expect(a.scheduledDate, DateTime(2026, 11, 22));
      expect(a.scheduledStartHour, 23);
      expect(a.scheduledStartMinute, 55);
    });

    test('was nicht eingeplant ist, bleibt wie es ist', () {
      final roh = todo(geplant: false);
      expect(identical(TodoLauf.verschoben(roh, 10), roh), isTrue,
          reason: 'ohne Zeit gibt es nichts zu verschieben');
    });

    test('der Dialog gibt die Zahl im Ergebnis mit', () {
      expect(TodoLauf.minutenAus('shift:15'), 15);
      expect(TodoLauf.minutenAus('shift:-20'), -20);
      expect(TodoLauf.minutenAus('start'), isNull);
      expect(TodoLauf.minutenAus(null), isNull);
      expect(TodoLauf.minutenAus('shift:gleich'), isNull);
    });
  });

  group('Gespeichert wird', () {
    late AppDatabase db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({'sperr_uebersicht_an': false});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await LocalService.init(db);
    });

    tearDown(() async => db.close());

    test('was der Dialog sagt, und das Zurueck bringt es wieder', () async {
      final t = todo(stunde: 9, minute: 30);
      await LocalService.saveTodo(t);

      expect(await TodoLauf.ausDialog('shift:10', t), isTrue);
      var jetzt = (await LocalService.getTodoById('t1'))!;
      expect(jetzt.scheduledStartHour, 9);
      expect(jetzt.scheduledStartMinute, 40);

      await TodoLauf.zurueck(t);
      jetzt = (await LocalService.getTodoById('t1'))!;
      expect(jetzt.scheduledStartMinute, 30);
    });

    test('der Zustand bleibt, was er war', () async {
      final t = todo().copyWith(status: TodoStatus.started);
      await LocalService.saveTodo(t);
      await TodoLauf.verschieben(t, 15);
      final jetzt = (await LocalService.getTodoById('t1'))!;
      expect(jetzt.status, TodoStatus.started,
          reason: 'verschieben ist kein Anfangen und kein Abhaken');
      expect(jetzt.scheduledStartMinute, 15);
    });
  });

  group('Im Dialog', () {
    // Der Dialog liest beim Aufgehen seine Teilschritte - ohne offene
    // Datenbank wirft er, auch wenn es gar keine gibt.
    late AppDatabase db;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await LocalService.init(db);
    });

    tearDown(() async => db.close());

    Future<String?> tippe(WidgetTester tester, Todo t, String knopf) async {
      String? ergebnis;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                ergebnis =
                    await TodoStatusDialog.show(context: ctx, todo: t);
              },
              child: const Text('auf'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
      if (knopf.isEmpty) return null;
      await tester.tap(find.text(knopf));
      await tester.pumpAndSettle();
      return ergebnis;
    }

    testWidgets('stehen die drei Zahlen und die eigene', (tester) async {
      await tippe(tester, todo(), '');
      expect(find.text('Verschieben um'), findsOneWidget);
      expect(find.text('+5'), findsOneWidget);
      expect(find.text('+10'), findsOneWidget);
      expect(find.text('+15'), findsOneWidget);
      expect(find.text('… Min'), findsOneWidget);
    });

    testWidgets('gibt +10 die Verschiebung zurueck', (tester) async {
      expect(await tippe(tester, todo(), '+10'), 'shift:10');
    });

    testWidgets('fragt … nach einer Zahl', (tester) async {
      String? ergebnis;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                ergebnis = await TodoStatusDialog.show(
                    context: ctx, todo: todo());
              },
              child: const Text('auf'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('auf'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('… Min'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '25');
      await tester.tap(find.text('Verschieben'));
      await tester.pumpAndSettle();
      expect(ergebnis, 'shift:25');
    });

    testWidgets('bleibt die Zeile weg, wenn nichts eingeplant ist',
        (tester) async {
      await tippe(tester, todo(geplant: false), '');
      expect(find.text('Verschieben um'), findsNothing);
      expect(find.text('+5'), findsNothing);
    });
  });
}
