import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/week/week_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Was die Tagesansicht zeigt, wenn man aus der Woche umschaltet.
///
/// Heute, solange heute in der gezeigten Woche liegt — wer dort steht,
/// meint meistens heute. Sonst der Montag dieser Woche: ein Tag, den man
/// gar nicht sieht, wäre eine Überraschung.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const wochentage = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  String marke(DateTime t) =>
      '${wochentage[t.weekday - 1]}, ${t.day}.${t.month}.${t.year}';

  Future<void> baue(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await LocalService.init(db);
    addTearDown(db.close);

    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: WeekScreen()));
    await tester.pump(const Duration(milliseconds: 300));
  }

  Future<void> aufTag(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Ansicht'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tag').last);
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('aus dieser Woche heraus steht die Tagesansicht auf heute',
      (tester) async {
    await baue(tester);
    await aufTag(tester);

    expect(find.text(marke(DateTime.now())), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('aus einer anderen Woche heraus auf deren Montag',
      (tester) async {
    await baue(tester);
    // Eine Woche weiter: heute kommt dort nicht mehr vor.
    await tester.tap(find.byIcon(Icons.chevron_right));
    await tester.pump(const Duration(milliseconds: 300));
    await aufTag(tester);

    final heute = DateTime.now();
    final montag = DateTime(heute.year, heute.month, heute.day)
        .subtract(Duration(days: heute.weekday - 1))
        .add(const Duration(days: 7));
    expect(find.text(marke(montag)), findsOneWidget,
        reason: 'der Montag der gezeigten Woche');
    expect(find.text(marke(heute)), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('und eine Woche zurueck ebenso', (tester) async {
    await baue(tester);
    await tester.tap(find.byIcon(Icons.chevron_left));
    await tester.pump(const Duration(milliseconds: 300));
    await aufTag(tester);

    final heute = DateTime.now();
    final montag = DateTime(heute.year, heute.month, heute.day)
        .subtract(Duration(days: heute.weekday - 1 + 7));
    expect(find.text(marke(montag)), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
