import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/services/geraete_kalender_service.dart';
import 'package:kalender/services/geraete_schreiber.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/services/todo_freigabe_service.dart';
import 'package:kalender/week/event_edit_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Schalter „To-dos dürfen hier hinein" am **eigenen** Termin.
///
/// Bisher konnte nur ein importierter Kalender blockieren. Wer sich zwei
/// Stunden Werkstatt einträgt, will dort aber auch kein To-do
/// hineingeschoben bekommen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  CalendarEvent termin({String id = 'e1'}) => CalendarEvent(
        id: id,
        title: 'Werkstatt',
        startTime: DateTime(2026, 3, 10, 9),
        endTime: DateTime(2026, 3, 10, 11),
        source: 'app',
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await LocalService.init(db);
    await TodoFreigabe.load();
  });

  tearDown(() async => db.close());

  Future<void> oeffne(WidgetTester tester, CalendarEvent? e) async {
    // Gross genug, damit die Liste nicht unterwegs abbricht: das Formular
    // ist eine ListView, und was nicht gebaut ist, findet der Test nicht.
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: EventEditScreen(event: e)));
    await tester.pumpAndSettle();
  }

  const titel = 'To-dos dürfen hier hinein';
  final schalter = find.text(titel);

  /// Den Schalter ueber seine Aufschrift finden: `find.ancestor` liefert
  /// keinen `Finder`, mit dem sich tippen laesst.
  SwitchListTile? kachel(WidgetTester tester) {
    for (final w in tester.widgetList<SwitchListTile>(
        find.byType(SwitchListTile))) {
      final t = w.title;
      if (t is Text && t.data == titel) return w;
    }
    return null;
  }

  bool wert(WidgetTester tester) => kachel(tester)!.value;

  testWidgets('steht am eigenen Termin auf erlaubt', (tester) async {
    await oeffne(tester, termin());
    expect(schalter, findsOneWidget);
    expect(wert(tester), isTrue);
  });

  testWidgets('ausgeschaltet blockiert der Termin ab dem Speichern',
      (tester) async {
    await oeffne(tester, termin());
    await tester.tap(schalter);
    await tester.pump();
    expect(wert(tester), isFalse);

    // Vor dem Speichern gilt noch nichts: wer abbricht, hat nichts geaendert.
    expect(TodoFreigabe.fuerTermin('e1'), isNull);

    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(TodoFreigabe.fuerTermin('e1'), isFalse);
    expect(TodoFreigabe.darfHinein(termin(), kalender: true), isFalse);
  });

  testWidgets('wieder eingeschaltet wird der Eintrag weggeraeumt',
      (tester) async {
    // Nur was vom Ueblichen abweicht, soll in der Tabelle stehen.
    await TodoFreigabe.setTermin('e1', false);
    await oeffne(tester, termin());
    expect(wert(tester), isFalse);

    await tester.tap(schalter);
    await tester.pump();
    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    expect(TodoFreigabe.fuerTermin('e1'), isNull);
    expect(TodoFreigabe.darfHinein(termin(), kalender: true), isTrue);
  });

  testWidgets('bei „nur zur Info" ist der Schalter weg', (tester) async {
    // Ein Termin zur Kenntnis verhindert ohnehin nichts.
    await oeffne(tester, termin());
    await tester.tap(find.text('Nur zur Info'));
    await tester.pump();
    expect(kachel(tester), isNull);
  });

  group('In welchen Kalender des Handys', () {
    setUp(() async {
      GeraeteKalenderService.kalenderHaken = () async => [
            const dc.Calendar(id: 'kal-7', name: 'Privat', readOnly: false),
            const dc.Calendar(id: 'kal-9', name: 'Arbeit', readOnly: false),
            const dc.Calendar(id: 'abo', name: 'Dienstplan', readOnly: true),
          ];
      GeraeteSchreiber.resetForTesting();
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
    });

    tearDown(() {
      GeraeteKalenderService.haekenZurueck();
      GeraeteSchreiber.resetForTesting();
    });

    DropdownButton<String> auswahl(WidgetTester tester) =>
        tester.widget<DropdownButton<String>>(
            find.byType(DropdownButton<String>));

    testWidgets('steht auf der Vorgabe, mit ihrem Namen', (tester) async {
      await oeffne(tester, termin());
      expect(find.text('Im Handy-Kalender'), findsOneWidget);
      expect(auswahl(tester).value, '*');
      expect(find.text('Vorgabe (Privat)'), findsOneWidget);
    });

    testWidgets('ein Abo steht nicht zur Wahl', (tester) async {
      // In einen abonnierten Kalender kann niemand schreiben.
      await oeffne(tester, termin());
      final werte =
          auswahl(tester).items!.map((e) => e.value).toList();
      expect(werte, ['*', 'kal-7', 'kal-9', '']);
    });

    testWidgets('gewählt und gespeichert gilt der andere Kalender',
        (tester) async {
      await oeffne(tester, termin());
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arbeit').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(GeraeteSchreiber.zielFuer('e1'), 'kal-9');
      expect(GeraeteSchreiber.folgtVorgabe('e1'), isFalse);
    });

    testWidgets('„Gar nicht" laesst diesen einen weg', (tester) async {
      await oeffne(tester, termin());
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Gar nicht').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(GeraeteSchreiber.zielFuer('e1'), isNull);
    });

    testWidgets('auch ohne Vorgabe steht die Wahl offen', (tester) async {
      // Eine Vorgabe ist eine Bequemlichkeit, keine Bedingung: wer hier
      // einen Kalender waehlt, hat damit einen gewaehlt.
      await GeraeteSchreiber.setZiel(null);
      await oeffne(tester, termin());
      expect(find.text('Im Handy-Kalender'), findsOneWidget);
      expect(find.text('Keiner (keine Vorgabe)'), findsOneWidget);
      final werte = auswahl(tester).items!.map((e) => e.value).toList();
      expect(werte, ['*', 'kal-7', 'kal-9', '']);
    });

    testWidgets('und ein so gewaehlter Kalender gilt', (tester) async {
      await GeraeteSchreiber.setZiel(null);
      await oeffne(tester, termin());
      await tester.tap(find.byType(DropdownButton<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Arbeit').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Speichern'));
      await tester.pumpAndSettle();
      expect(GeraeteSchreiber.zielFuer('e1'), 'kal-9',
          reason: 'ohne eingestellte Vorgabe, nur aus dem Formular heraus');
    });

    testWidgets('ohne Leserecht bleibt die Zeile weg', (tester) async {
      // Dann gibt es nichts zu waehlen, und eine leere Auswahl waere nur
      // eine Zeile, die nichts tut.
      GeraeteKalenderService.kalenderHaken =
          () async => throw Exception('kein Recht');
      await GeraeteSchreiber.setZiel(null);
      await oeffne(tester, termin());
      expect(find.text('Im Handy-Kalender'), findsNothing);
    });
  });
}
