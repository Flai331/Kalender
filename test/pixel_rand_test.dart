import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/week/week_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Die Wochenansicht auf einem schmalen, hohen Handy mit
/// Navigationsleiste — gemessen am Pixel 9 Pro XL (384 × 854 Punkte,
/// 48 Punkte Leiste). Das ist **schmaler** als das Samsung, mit dem die
/// App gebaut wurde (411 Punkte).
void main() {
  const breite = 384.0;
  const hoehe = 854.0;
  const leiste = 48.0;

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await LocalService.init(db);
  });
  tearDown(() async => db.close());

  Future<List<String>> zeigeWoche(WidgetTester tester) async {
    final meldungen = <String>[];
    final alt = FlutterError.onError;
    FlutterError.onError = (d) => meldungen.add(d.exceptionAsString());

    tester.view.physicalSize = const Size(breite, hoehe);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(
          padding: const EdgeInsets.only(top: 32, bottom: leiste),
          viewPadding: const EdgeInsets.only(top: 32, bottom: leiste),
        ),
        child: child!,
      ),
      home: const WeekScreen(),
    ));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }
    FlutterError.onError = alt;
    return meldungen;
  }

  /// Den Baum wieder abraeumen, sonst haelt ein Zeitgeber den Lauf auf.
  Future<void> abraeumen(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('die To-do-Leiste bleibt über der Leiste des Handys',
      (tester) async {
    // Sie sitzt als bottomNavigationBar am unteren Rand. Ohne SafeArea
    // steckten von ihren 72 Punkten 48 hinter der Navigationsleiste —
    // also fast die ganze Kachelreihe.
    for (var i = 0; i < 5; i++) {
      await LocalService.saveTodo(Todo(
        id: 't$i',
        title: 'Offenes To-do $i',
        estimatedMinutes: 30,
        createdAt: DateTime(2026, 12, 24),
      ));
    }
    await zeigeWoche(tester);

    final kachel = find.textContaining('Offenes To-do');
    expect(kachel, findsWidgets);
    expect(tester.getBottomLeft(kachel.first).dy, lessThan(hoehe - leiste),
        reason: 'sonst steckt die Kachel hinter der Leiste des Handys');
    await abraeumen(tester);
  });

  testWidgets('nichts läuft über, auch mit vollem Kalender', (tester) async {
    final heute = DateTime.now();
    for (var i = 0; i < 4; i++) {
      await LocalService.saveEvent(CalendarEvent(
        id: 'e$i',
        title: 'Ein ziemlich langer Termintitel Nummer $i',
        startTime: DateTime(heute.year, heute.month, heute.day, 8 + i * 2),
        endTime: DateTime(heute.year, heute.month, heute.day, 9 + i * 2),
        source: 'app',
        address: 'Bahnhofstraße 5, 28195 Bremen',
      ));
    }
    for (var i = 0; i < 12; i++) {
      await LocalService.saveTodo(Todo(
        id: 't$i',
        title: 'Offenes To-do mit langem Namen $i',
        estimatedMinutes: 30,
        createdAt: heute,
      ));
    }
    final meldungen = await zeigeWoche(tester);
    expect(meldungen.where((m) => m.contains('overflowed')), isEmpty);
    await abraeumen(tester);
  });

  testWidgets('die Zeile mit dem To-do in der Hand passt auch hier',
      (tester) async {
    // Sie hat Name, Dauer, „Freier Platz" und „Zurück" nebeneinander —
    // auf 384 Punkten wird es eng.
    await LocalService.saveTodo(Todo(
      id: 't1',
      title: 'Ein wirklich sehr langer Name für ein offenes To-do',
      estimatedMinutes: 90,
      createdAt: DateTime(2026, 12, 24),
    ));
    final meldungen = await zeigeWoche(tester);

    await tester.tap(find.textContaining('Ein wirklich sehr langer').first);
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Freier Platz'), findsOneWidget);
    expect(meldungen.where((m) => m.contains('overflowed')), isEmpty);
    expect(tester.getBottomRight(find.text('Freier Platz')).dy,
        lessThan(hoehe - leiste));
    await abraeumen(tester);
  });
}
