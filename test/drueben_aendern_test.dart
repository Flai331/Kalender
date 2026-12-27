import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/ics_source.dart';
import 'package:kalender/services/geraete_kalender_service.dart';
import 'package:kalender/services/geraete_schreiber.dart';
import 'package:kalender/services/ics_service.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/week/event_edit_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Einen Termin dort ändern, wo er liegt: im Kalender des Handys.
///
/// Vorher ging nur „Übernehmen": eine Kopie in der App, während das
/// Original drüben stehen blieb. Genau daher kamen die doppelten Termine.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    GeraeteSchreiber.resetForTesting();
    GeraeteKalenderService.haekenZurueck();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await LocalService.init(db);
    await GeraeteSchreiber.load();
  });
  tearDown(() async {
    GeraeteSchreiber.resetForTesting();
    GeraeteKalenderService.haekenZurueck();
    await db.close();
  });

  CalendarEvent geraeteTermin({String id = 'dev_42', String titel = 'Probe'}) =>
      CalendarEvent(
        id: id,
        title: titel,
        startTime: DateTime(2026, 11, 23, 10),
        endTime: DateTime(2026, 11, 23, 11),
        source: 'ics',
        outlookEventId: '42',
        icsSourceId: 'q1',
      );

  group('Die Kennung drüben', () {
    test('steckt in der Kennung der App', () {
      expect(GeraeteKalenderService.instanzAus('dev_42'), '42');
      expect(GeraeteKalenderService.instanzAus('dev_42@1700000000'),
          '42@1700000000');
      expect(GeraeteKalenderService.instanzAus('ics_abc'), isNull,
          reason: 'ein Abo aus dem Netz hat keine');
      expect(GeraeteKalenderService.instanzAus('dev_'), isNull);
    });

    test('verrät, ob es eine Wiederholung ist', () {
      // Das Plugin hängt an die Kennung der Serie den Zeitpunkt.
      expect(GeraeteKalenderService.istWiederholung('dev_42@1700000000'),
          isTrue);
      expect(GeraeteKalenderService.istWiederholung('dev_42'), isFalse);
    });

    test('unterscheidet Handy-Kalender von Abo', () {
      expect(GeraeteKalenderService.istGeraeteTermin(geraeteTermin()), isTrue);
      expect(
          GeraeteKalenderService.istGeraeteTermin(
              geraeteTermin(id: 'ics_abc')),
          isFalse);
      expect(
          GeraeteKalenderService.istGeraeteTermin(CalendarEvent(
            id: 'dev_1',
            title: 'Eigener',
            startTime: DateTime(2026, 1, 1),
            endTime: DateTime(2026, 1, 1, 1),
            source: 'app',
          )),
          isFalse,
          reason: 'ein eigener Termin geht den anderen Weg');
    });
  });

  group('Ändern an Ort und Stelle', () {
    test('ändert genau diese Kennung, ohne Ziel und ohne Paartabelle',
        () async {
      String? gerufen;
      DateTime? neueZeit;
      GeraeteSchreiber.aendernHaken = (drueben, event, ende) async {
        gerufen = drueben;
        neueZeit = event.startTime;
      };
      final ok = await GeraeteSchreiber.druebenAendern(
          geraeteTermin().copyWith(startTime: DateTime(2026, 11, 23, 14)));
      expect(ok, isTrue);
      expect(gerufen, '42');
      expect(neueZeit, DateTime(2026, 11, 23, 14));
      // Nichts gemerkt: der Termin gehört der App nicht.
      expect(GeraeteSchreiber.anzahlGeschrieben, 0);
    });

    test('eine Wiederholung wird einzeln geändert', () async {
      String? gerufen;
      GeraeteSchreiber.aendernHaken = (drueben, event, ende) async {
        gerufen = drueben;
      };
      await GeraeteSchreiber.druebenAendern(
          geraeteTermin(id: 'dev_42@1700000000'));
      expect(gerufen, '42@1700000000',
          reason: 'das Plugin löst genau diese aus der Serie heraus');
    });

    test('ein Abo aus dem Netz lässt sich nicht ändern', () async {
      var gerufen = false;
      GeraeteSchreiber.aendernHaken = (a, b, c) async => gerufen = true;
      final ok =
          await GeraeteSchreiber.druebenAendern(geraeteTermin(id: 'ics_abc'));
      expect(ok, isFalse);
      expect(gerufen, isFalse, reason: 'in ein webcal schreibt niemand');
    });

    test('ein nur lesbarer Kalender meldet sich, statt zu schweigen',
        () async {
      GeraeteSchreiber.aendernHaken =
          (a, b, c) async => throw Exception('read only');
      expect(await GeraeteSchreiber.druebenAendern(geraeteTermin()), isFalse);
    });

    test('löschen nimmt ihn drüben weg', () async {
      String? gerufen;
      GeraeteSchreiber.loeschenHaken = (drueben) async => gerufen = drueben;
      expect(await GeraeteSchreiber.druebenEntfernen('dev_42'), isTrue);
      expect(gerufen, '42');
      expect(await GeraeteSchreiber.druebenEntfernen('ics_abc'), isFalse);
    });
  });

  group('Das Formular', () {
    Future<void> zeige(WidgetTester t, CalendarEvent e,
        {bool nurLesen = false, bool kalenderBekannt = false}) async {
      await IcsService.saveSources([
        IcsSource(
          id: 'q1',
          name: 'Arbeit',
          url: GeraeteKalenderService.urlFuer('kal-1'),
        ),
      ]);
      GeraeteKalenderService.kalenderHaken = () async => [
            if (kalenderBekannt)
              dc.Calendar(id: 'kal-1', name: 'Arbeit', readOnly: nurLesen),
          ];
      t.view.physicalSize = const Size(1200, 4000);
      t.view.devicePixelRatio = 1.0;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        home: EventEditScreen(event: e, drueben: true),
      ));
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('zeigt, wo der Termin liegt — und nichts von der App',
        (t) async {
      await zeige(t, geraeteTermin());
      expect(find.text('Im Handy-Kalender ändern'), findsOneWidget);
      expect(find.textContaining('Änderungen stehen gleich dort'),
          findsOneWidget);
      // Kategorie, Wiederholung, Vorlage: alles Dinge, die ein Termin des
      // Handys nicht hat.
      expect(find.text('Kategorie'), findsNothing);
      expect(find.text('Wiederholung'), findsNothing);
      expect(find.text('Als Vorlage speichern'), findsNothing);
      expect(find.text('Im Handy-Kalender'), findsNothing,
          reason: 'ein Ziel aussuchen ergibt hier keinen Sinn');
      // Was drüben wirklich steht, lässt sich ändern.
      expect(find.text('Zeitraum'), findsOneWidget);
    });

    testWidgets('sagt bei einer Serie, dass vorher gefragt wird', (t) async {
      await zeige(t, geraeteTermin(id: 'dev_42@1700000000'));
      expect(find.textContaining('beim Speichern wird gefragt'),
          findsOneWidget);
    });

    testWidgets('Speichern schreibt in den Kalender, nicht in die App',
        (t) async {
      String? gerufen;
      String? neuerTitel;
      GeraeteSchreiber.aendernHaken = (drueben, event, ende) async {
        gerufen = drueben;
        neuerTitel = event.title;
      };
      await zeige(t, geraeteTermin());

      await t.enterText(find.byType(TextField).first, 'Zahnarzt');
      await t.tap(find.text('Speichern'));
      await t.pumpAndSettle();

      expect(gerufen, '42');
      expect(neuerTitel, 'Zahnarzt');
      // Keine Kopie in der App: genau daher kamen die doppelten Termine.
      expect(await LocalService.getAllEvents(), isEmpty);
    });

    testWidgets('ein nur lesbarer Kalender sperrt das Speichern', (t) async {
      await zeige(t, geraeteTermin(),
          kalenderBekannt: true, nurLesen: true);
      expect(find.textContaining('lässt sich nur lesen'), findsOneWidget);
      final knopf = t.widget<TextButton>(
          find.ancestor(
              of: find.text('Speichern'), matching: find.byType(TextButton)));
      expect(knopf.onPressed, isNull,
          reason: 'sonst tippt man ins Leere und merkt es erst hinterher');
    });

    testWidgets('ein beschreibbarer nennt den Kalender beim Namen',
        (t) async {
      await zeige(t, geraeteTermin(), kalenderBekannt: true);
      expect(find.textContaining('Kalender „Arbeit'), findsOneWidget);
      final knopf = t.widget<TextButton>(
          find.ancestor(
              of: find.text('Speichern'), matching: find.byType(TextButton)));
      expect(knopf.onPressed, isNotNull);
    });
  });
}
