import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:drift/native.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/week/week_day_column.dart';
import 'package:kalender/week/week_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Lange auf eine freie Stelle druecken legt dort einen Termin an.
///
/// Wie in Outlook: beim Halten erscheint ein durchscheinendes Abbild,
/// beim Loslassen geht das Formular auf — eine Stunde lang, zur Uhrzeit
/// unter dem Finger.
/// Der Abstand zweier Stundenmarken auf der Zeitachse — also wie hoch
/// eine Stunde gerade gezeichnet wird.
double _stundenhoehe(WidgetTester t) {
  final zehn = t.getTopLeft(find.text('10:00').first).dy;
  final elf = t.getTopLeft(find.text('11:00').first).dy;
  return elf - zehn;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SnapState.stop();
    Haltestelle.weg();
  });
  tearDown(() {
    SnapState.stop();
    Haltestelle.weg();
  });

  const stelle = Key('einfuegestelle');

  // 8 bis 14 Uhr bei 60 px je Stunde: 1 px = 1 Minute, oben ist 8:00.
  // Jede Pixelzahl unten ist damit direkt eine Uhrzeit.
  const breite = 300.0;
  const hoehe = 360.0;

  /// Baut die Spalte und sammelt, wofuer das Formular aufgehen soll.
  Future<List<DateTime>> baue(
    WidgetTester t, {
    List<CalendarEvent> events = const [],
    List<Todo> todos = const [],
  }) async {
    final neu = <DateTime>[];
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
            onNeuerTermin: neu.add,
            showHeader: false,
          ),
        ),
      ),
    ));
    await t.pump();
    return neu;
  }

  /// Der Punkt, auf den man druecken muss, damit es diese Minute nach
  /// 8:00 wird. Die Stelle liegt um [WeekDayColumn.fingerLuft] ueber dem
  /// Finger — der Finger also um dieselbe Strecke darunter.
  Offset fuer(double minute) =>
      Offset(breite / 2, minute + WeekDayColumn.fingerLuft);

  testWidgets('beim Halten erscheint das Abbild, beim Loslassen das Formular',
      (tester) async {
    final neu = await baue(tester);

    final geste = await tester.startGesture(fuer(150));
    // Noch nichts: ein kurzer Druck ist ein Tipp, kein neuer Termin.
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(stelle), findsNothing);

    await tester.pump(kLongPressTimeout);
    expect(find.byKey(stelle), findsOneWidget,
        reason: 'das durchscheinende Abbild fehlt');
    expect(find.text('10:30 – 11:30'), findsOneWidget,
        reason: 'eine Stunde ab der Stelle unter dem Finger');
    expect(neu, isEmpty, reason: 'solange gehalten wird, geht nichts auf');

    await geste.up();
    await tester.pump();
    expect(neu, [DateTime(2026, 11, 23, 10, 30)]);
    expect(find.byKey(stelle), findsNothing, reason: 'Abbild wieder weg');
  });

  testWidgets('das Abbild folgt dem Finger und rastet ein', (tester) async {
    final neu = await baue(tester);

    final geste = await tester.startGesture(fuer(150));
    await tester.pump(kLongPressTimeout);
    await geste.moveTo(fuer(188));
    await tester.pump();
    // 188 Minuten nach 8:00 ist 11:08 — gerastet auf die halbe Stunde,
    // mit der jeder Zug anfaengt, wird daraus 11:00.
    expect(find.text('11:00 – 12:00'), findsOneWidget);

    await geste.up();
    await tester.pump();
    expect(neu, [DateTime(2026, 11, 23, 11, 0)]);
  });

  testWidgets('ein kurzer Tipp legt nichts an', (tester) async {
    final neu = await baue(tester);
    await tester.tapAt(fuer(150));
    await tester.pump();
    expect(neu, isEmpty);
    expect(find.byKey(stelle), findsNothing);
  });

  testWidgets('auf einem Termin nimmt das Halten weiterhin den Termin auf',
      (tester) async {
    // Sonst waere das Verschieben kaputt: der lange Druck ist dort schon
    // vergeben.
    final termin = CalendarEvent(
      id: 'e1',
      title: 'Zahnarzt',
      startTime: DateTime(2026, 11, 23, 10),
      endTime: DateTime(2026, 11, 23, 11),
      source: 'app',
    );
    final neu = await baue(tester, events: [termin]);
    final ruht = tester.getTopLeft(find.text('Zahnarzt')).dy;

    // Hier zaehlt, wo der **Finger** liegt, nicht wo die Stelle laege:
    // 150 px unter dem oberen Rand ist mitten im Block von 10 bis 11.
    final geste = await tester.startGesture(Offset(breite / 2, 150));
    await tester.pump(kLongPressTimeout);
    await tester.pump(const Duration(milliseconds: 100));
    // Der Termin haengt jetzt am Finger: an seiner Stelle im Raster
    // (10 Uhr, also 120 px unter dem oberen Rand) steht er nicht mehr.
    // Ohne diese Zusicherung koennte der Test auch bestehen, weil
    // ueberhaupt nichts passiert ist.
    expect(tester.getTopLeft(find.text('Zahnarzt')).dy, isNot(ruht),
        reason: 'der Termin wurde nicht aufgenommen');
    expect(neu, isEmpty, reason: 'der Termin wird aufgenommen, nicht angelegt');
    await geste.up();
    await tester.pump();
    expect(neu, isEmpty);
  });

  testWidgets('in der echten Wochenansicht geht das Formular auf',
      (tester) async {
    // Die Spalte allein beweist die Geste, nicht die Verdrahtung: in der
    // Wochenansicht liegen ein Listener fuer den Sog und zwei Scroller
    // darueber, und die streiten mit um jeden Druck.
    SharedPreferences.setMockInitialValues({});
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    await LocalService.init(db);
    addTearDown(db.close);

    tester.view.physicalSize = const Size(411, 914);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const MaterialApp(home: WeekScreen()));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 400));
    }

    final spalte = find.byType(WeekDayColumn).first;
    final mitte = tester.getCenter(spalte);
    final spaltenBreite = tester.getSize(spalte).width;
    final geste = await tester.startGesture(mitte);
    await tester.pump(kLongPressTimeout);
    expect(find.byKey(stelle), findsOneWidget, reason: 'Abbild beim Halten');
    final amAnfang = tester.getTopLeft(find.byKey(stelle)).dx;

    // Eine Spalte nach rechts: das Abbild wandert in den naechsten Tag.
    await geste.moveTo(mitte + Offset(spaltenBreite, 0));
    await tester.pump();
    expect(tester.getTopLeft(find.byKey(stelle)).dx,
        closeTo(amAnfang + spaltenBreite, 2),
        reason: 'in der echten Woche wandert es genau eine Spalte weiter');
    await geste.moveTo(mitte);
    await tester.pump();

    // Und still gehalten zoomt die Ansicht heran: eine Stunde ist dann
    // nicht mehr 60 Punkte hoch, sondern 150. Genau dafuer haelt man
    // still — um die Minute zu treffen.
    final vorher = _stundenhoehe(tester);
    expect(vorher, closeTo(60, 1));
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump();
    expect(SnapState.current, 15);
    expect(_stundenhoehe(tester), closeTo(150, 1),
        reason: 'die Ansicht muss wirklich heranzoomen, nicht nur rasten');

    await geste.up();
    await tester.pumpAndSettle();
    expect(find.text('Speichern'), findsOneWidget,
        reason: 'das Terminfenster geht beim Loslassen auf');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('das Abbild sitzt ueber dem Finger, nicht darunter',
      (tester) async {
    // Darum geht es bei der ganzen Luft: der Daumen deckt sonst genau die
    // Uhrzeit zu, die man lesen will.
    await baue(tester);
    const finger = 200.0;
    final geste = await tester.startGesture(Offset(breite / 2, finger));
    await tester.pump(kLongPressTimeout);

    final oben = tester.getTopLeft(find.byKey(stelle)).dy;
    expect(oben, lessThan(finger - 20),
        reason: 'die Uhrzeit steht sonst unter der Fingerkuppe');
    expect(oben, greaterThan(finger - 60),
        reason: 'so weit darf sie auch nicht wegrutschen');

    await geste.up();
    await tester.pump();
  });

  testWidgets('wer still haelt, bekommt das feinere Raster', (tester) async {
    // Dieselbe Leiter wie beim Ziehen: 30 Minuten, nach anderthalb
    // Sekunden Ruhe 15, dann 5, dann 1.
    final neu = await baue(tester);
    final geste = await tester.startGesture(fuer(150));
    await tester.pump(kLongPressTimeout);
    expect(SnapState.current, 30, reason: 'am Anfang grob');

    // 600 ms Ruhe lassen die Leiter anlaufen, dann je 1500 ms eine Stufe.
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1600));
    expect(SnapState.current, 15);
    await tester.pump(const Duration(milliseconds: 1600));
    expect(SnapState.current, 5);

    // Und die Uhrzeit unter dem Finger rastet jetzt feiner.
    await geste.moveTo(fuer(187));
    await tester.pump();
    expect(neu, isEmpty);
    await geste.up();
    await tester.pump();
    expect(neu, [DateTime(2026, 11, 23, 11, 5)],
        reason: '187 Minuten nach 8:00 ist 11:07, auf 5 gerastet 11:05');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('eine Bewegung haelt die Leiter wieder an', (tester) async {
    await baue(tester);
    final geste = await tester.startGesture(fuer(150));
    await tester.pump(kLongPressTimeout);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1600));
    expect(SnapState.current, 15);

    // Der Finger wandert weiter: von vorn mit dem groben Raster.
    await geste.moveTo(fuer(300));
    await tester.pump(const Duration(milliseconds: 400));
    expect(SnapState.current, 15, reason: 'die Stufe bleibt, die Uhr haelt');
    await geste.up();
    await tester.pump();
    expect(SnapState.current, 30, reason: 'losgelassen: zurueck auf grob');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('und nach dem Zoomen steht die Vorschau wieder richtig',
      (tester) async {
    // In der echten Woche zoomt die Ansicht beim feineren Raster heran.
    // Dann liegt unter demselben Finger eine andere Uhrzeit — die
    // Vorschau muss nachrechnen, sonst verspricht sie etwas Falsches.
    final neu = await baue(tester);
    final geste = await tester.startGesture(fuer(150));
    await tester.pump(kLongPressTimeout);
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump(const Duration(milliseconds: 1600));

    expect(find.byKey(stelle), findsOneWidget);
    await geste.up();
    await tester.pump();
    expect(neu, [DateTime(2026, 11, 23, 10, 30)],
        reason: 'der Finger lag die ganze Zeit auf derselben Stelle');
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });

  group('Den Tag wechseln', () {
    // Zwei Spalten nebeneinander, je 150 breit: Montag und Dienstag.
    const spaltenBreite = 150.0;
    final montag = DateTime(2026, 11, 23);

    Future<List<DateTime>> baueWoche(WidgetTester t) async {
      final neu = <DateTime>[];
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Row(
            children: [
              for (var i = 0; i < 2; i++)
                SizedBox(
                  width: spaltenBreite,
                  height: hoehe,
                  child: WeekDayColumn(
                    day: montag.add(Duration(days: i)),
                    events: const [],
                    todos: const [],
                    isToday: false,
                    hourHeight: 60,
                    startHour: 8,
                    endHour: 14,
                    wochenStart: montag,
                    tageSichtbar: 7,
                    onTodoDrop: (_, _, _, _) {},
                    onEventDrop: (_, _, _, _) {},
                    onEventTap: (_) {},
                    onTodoTap: (_) {},
                    onTodoToggleDone: (_) {},
                    onNeuerTermin: neu.add,
                    showHeader: false,
                  ),
                ),
            ],
          ),
        ),
      ));
      await t.pump();
      return neu;
    }

    testWidgets('das Abbild wandert in die Nachbarspalte', (tester) async {
      final neu = await baueWoche(tester);
      // Aufgesetzt wird am Montag.
      final geste = await tester.startGesture(
          Offset(60, 150 + WeekDayColumn.fingerLuft));
      await tester.pump(kLongPressTimeout);
      expect(tester.getTopLeft(find.byKey(stelle)).dx, lessThan(spaltenBreite),
          reason: 'noch am Montag');

      // Und wandert nach rechts in den Dienstag.
      await geste.moveTo(Offset(210, 150 + WeekDayColumn.fingerLuft));
      await tester.pump();
      expect(find.byKey(stelle), findsOneWidget,
          reason: 'genau einmal — nicht in beiden Spalten');
      expect(
          tester.getTopLeft(find.byKey(stelle)).dx,
          greaterThanOrEqualTo(spaltenBreite),
          reason: 'das Abbild steht jetzt im Dienstag');

      await geste.up();
      await tester.pump();
      expect(neu, [DateTime(2026, 11, 24, 10, 30)],
          reason: 'Dienstag, und die Uhrzeit vom Finger');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('und wieder zurueck', (tester) async {
      final neu = await baueWoche(tester);
      final geste = await tester.startGesture(
          Offset(210, 150 + WeekDayColumn.fingerLuft));
      await tester.pump(kLongPressTimeout);
      await geste.moveTo(Offset(60, 180 + WeekDayColumn.fingerLuft));
      await tester.pump();
      await geste.up();
      await tester.pump();
      expect(neu, [DateTime(2026, 11, 23, 11, 0)]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('weiter als bis zum Rand der Woche geht es nicht',
        (tester) async {
      final neu = await baueWoche(tester);
      final geste = await tester.startGesture(
          Offset(60, 150 + WeekDayColumn.fingerLuft));
      await tester.pump(kLongPressTimeout);
      // Weit nach links hinaus: davor liegt der Sonntag der Vorwoche, und
      // den zeigt diese Ansicht nicht.
      await geste.moveTo(Offset(-400, 150 + WeekDayColumn.fingerLuft));
      await tester.pump();
      await geste.up();
      await tester.pump();
      expect(neu, [DateTime(2026, 11, 23, 10, 30)],
          reason: 'am Montag stehengeblieben');
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('ohne Woche bleibt es bei dem einen Tag', (tester) async {
      // Die Tagesansicht zeigt nur einen — dort gibt es nichts zu
      // wechseln.
      final neu = await baue(tester);
      final geste = await tester.startGesture(fuer(150));
      await tester.pump(kLongPressTimeout);
      await geste.moveTo(Offset(breite * 3, 150 + WeekDayColumn.fingerLuft));
      await tester.pump();
      await geste.up();
      await tester.pump();
      expect(neu, [DateTime(2026, 11, 23, 10, 30)]);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
