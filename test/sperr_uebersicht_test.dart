import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/services/sperr_uebersicht.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Die Übersicht auf dem Sperrbildschirm: was als Nächstes ansteht.
///
/// Zweimal dasselbe, an zwei Stellen: seit Android 16 als Widget im Streifen
/// neben dem Sperrbildschirm, und als stille, bleibende Meldung mit
/// sichtbarem Text für alle anderen.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2026, 11, 23, 9, 0);

  CalendarEvent termin(String titel, int stunde,
          {int minute = 0, int dauer = 60, bool ganztag = false,
          bool nurInfo = false, int tag = 23, int vor = 0, int nach = 0}) =>
      CalendarEvent(
        id: 'e-$titel',
        title: titel,
        description: '',
        startTime: DateTime(2026, 11, tag, stunde, minute),
        endTime: DateTime(2026, 11, tag, stunde, minute + dauer),
        isAllDay: ganztag,
        infoOnly: nurInfo,
        travelMinutesBefore: vor,
        travelMinutesAfter: nach,
      );

  Todo todo(String titel, {int? stunde, int minute = 0, int tag = 23,
          int dauer = 30, TodoStatus status = TodoStatus.pending,
          bool fertig = false, int vor = 0, int nach = 0}) =>
      Todo(
        id: 't-$titel',
        createdAt: DateTime(2026, 11, 1),
        title: titel,
        description: '',
        estimatedMinutes: dauer,
        scheduledDate: stunde == null ? null : DateTime(2026, 11, tag),
        scheduledStartHour: stunde,
        scheduledStartMinute: minute,
        status: status,
        isCompleted: fertig,
        travelMinutesBefore: vor,
        travelMinutesAfter: nach,
      );

  group('Fahrzeit', () {
    test('ohne Fahrzeit steht nichts Zusätzliches da', () {
      final z = SperrUebersicht.zeilen([termin('Team', 10)], [], jetzt);
      expect(z.single.fahrt, '');
      expect(z.single.text, '10:00  Team');
    });

    test('ein Termin sagt, wann man losfahren muss', () {
      final z = SperrUebersicht.zeilen(
          [termin('Zahnarzt', 14, vor: 20)], [], jetzt);
      expect(z.single.fahrt, 'losfahren 13:40');
      expect(z.single.text, '14:00  Zahnarzt · losfahren 13:40');
    });

    test('mit Rückfahrt steht beides da', () {
      final z = SperrUebersicht.zeilen(
          [termin('Zahnarzt', 14, vor: 20, nach: 25)], [], jetzt);
      expect(z.single.fahrt, 'losfahren 13:40, zurück 15:25');
    });

    test('auch ein To-do', () {
      final z = SperrUebersicht.zeilen(
          [], [todo('Keller', stunde: 11, vor: 15, nach: 15)], jetzt);
      expect(z.single.fahrt, 'losfahren 10:45, zurück 11:45');
      expect(z.single.text,
          '11:00  Keller (To-do) · losfahren 10:45, zurück 11:45');
    });

    test('ueber Mitternacht stimmt die Uhrzeit', () {
      final z = SperrUebersicht.zeilen(
          [termin('Nachtschicht', 0, dauer: 120, tag: 24, vor: 20)],
          [],
          jetzt);
      expect(z.single.fahrt, 'losfahren 23:40');
    });

    test('zu einem ganztägigen Termin fährt man nicht um 00:00 los', () {
      final z = SperrUebersicht.zeilen(
          [termin('Urlaub', 0, dauer: 24 * 60, ganztag: true, vor: 20)],
          [],
          jetzt);
      expect(z.single.fahrt, '');
      expect(z.single.text, 'ganztägig  Urlaub');
    });
  });

  group('Was dasteht', () {
    test('Termine und To-dos in einer Reihe, nach Zeit', () {
      final z = SperrUebersicht.zeilen(
        [termin('Zahnarzt', 14), termin('Team', 10)],
        [todo('Keller', stunde: 11), todo('Einkauf', stunde: 16)],
        jetzt,
      );
      expect(z.map((e) => e.text), [
        '10:00  Team',
        '11:00  Keller (To-do)',
        '14:00  Zahnarzt',
        '16:00  Einkauf (To-do)',
      ]);
      expect(z.map((e) => e.istTodo), [false, true, false, true]);
    });

    test('was vorbei ist, faellt weg — was laeuft, bleibt', () {
      final z = SperrUebersicht.zeilen(
        [termin('Vorbei', 7), termin('Laeuft', 8, dauer: 120)],
        [
          todo('Verpasst', stunde: 7),
          todo('Angefangen', stunde: 7, status: TodoStatus.started),
        ],
        jetzt,
      );
      expect(z.map((e) => e.text),
          ['07:00  Angefangen (To-do)', '08:00  Laeuft']);
    });

    test('morgen steht auch dabei, ganztaegig statt einer Uhrzeit', () {
      final z = SperrUebersicht.zeilen(
        [
          // Ganztaegig heisst wirklich den ganzen Tag — sonst waere es um
          // 09:00 schon vorbei.
          termin('Urlaub', 0, ganztag: true, dauer: 24 * 60),
          termin('Frueh', 8, tag: 24),
        ],
        // 08:30, nicht 09:00: genau 24 Stunden voraus ist schon draussen.
        [todo('Morgen', stunde: 8, minute: 30, tag: 24)],
        jetzt,
      );
      expect(z.map((e) => e.text), [
        'ganztägig  Urlaub',
        'morgen 08:00  Frueh',
        'morgen 08:30  Morgen (To-do)',
      ]);
    });

    test('weiter als das Fenster reicht nicht', () {
      final z = SperrUebersicht.zeilen(
        [termin('Uebermorgen', 9, tag: 25)],
        [todo('Auch', stunde: 9, tag: 25)],
        jetzt,
      );
      expect(z, isEmpty);
    });

    test('Erledigtes, Ungeplantes und Fremdes nicht', () {
      final z = SperrUebersicht.zeilen(
        [termin('Dienstplan', 10, nurInfo: true)],
        [
          todo('Fertig', stunde: 10, status: TodoStatus.done),
          todo('Abgehakt', stunde: 10, fertig: true),
          todo('Ungeplant'),
        ],
        jetzt,
      );
      expect(z, isEmpty,
          reason: 'der Dienstplan eines anderen steht nur zur Kenntnis');
    });
  });

  group('Fuers Widget', () {
    test('stehen Zeit und Titel auch einzeln da', () {
      final z = SperrUebersicht.zeilen(
          [termin('Zahnarzt', 14)], [todo('Keller', stunde: 11)], jetzt);
      expect(z.map((e) => e.zeit), ['11:00', '14:00']);
      expect(z.map((e) => e.titel), ['Keller', 'Zahnarzt'],
          reason: 'ohne "(To-do)" dahinter - das Widget faerbt die Zeit');
    });

    test('ganztaegig steht in der Zeitspalte', () {
      final z = SperrUebersicht.zeilen(
          [termin('Urlaub', 0, ganztag: true, dauer: 24 * 60)],
          const [],
          jetzt);
      expect(z.single.zeit, 'ganztägig');
      expect(z.single.titel, 'Urlaub');
    });
  });

  group('Nur To-dos', () {
    test('laesst die Termine weg', () {
      final z = SperrUebersicht.zeilen(
        [termin('Zahnarzt', 14), termin('Team', 10)],
        [todo('Keller', stunde: 11)],
        jetzt,
        nurTodos: true,
      );
      expect(z.map((e) => e.text), ['11:00  Keller (To-do)']);
    });

    test('ist die Vorgabe', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await SperrUebersicht.nurTodos(), isTrue,
          reason: 'auf dem Sperrbildschirm geht es um das, was zu tun ist');

      SharedPreferences.setMockInitialValues(
          {SperrUebersicht.prefNurTodos: false});
      expect(await SperrUebersicht.nurTodos(), isFalse);
    });
  });

  group('Die Ueberschrift', () {
    test('zaehlt beides, im Singular wie im Plural', () {
      final beides = SperrUebersicht.zeilen(
          [termin('A', 10)], [todo('B', stunde: 11)], jetzt);
      expect(SperrUebersicht.titel(beides), '1 Termin und 1 To-do');

      final mehr = SperrUebersicht.zeilen(
          [termin('A', 10), termin('C', 12)],
          [todo('B', stunde: 11), todo('D', stunde: 13)],
          jetzt);
      expect(SperrUebersicht.titel(mehr), '2 Termine und 2 To-dos');

      final nurTermine =
          SperrUebersicht.zeilen([termin('A', 10)], const [], jetzt);
      expect(SperrUebersicht.titel(nurTermine), '1 Termin');

      final nurTodos =
          SperrUebersicht.zeilen(const [], [todo('B', stunde: 11)], jetzt);
      expect(SperrUebersicht.titel(nurTodos), '1 To-do');
    });
  });

  group('Die Meldung', () {
    late AppDatabase db;
    final gezeigt = <MethodCall>[];

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await LocalService.init(db);
      gezeigt.clear();
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('dexterous.com/flutter/local_notifications'),
              (call) async {
        gezeigt.add(call);
        return null;
      });
    });

    tearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('dexterous.com/flutter/local_notifications'),
              null);
      await db.close();
    });

    test('steht mit Zeilen, sichtbarem Text und ohne Ton da', () {
      final alle = SperrUebersicht.zeilen(
          [termin('Zahnarzt', 14)], [todo('Keller', stunde: 11)], jetzt);
      final a = SperrUebersicht.angaben(alle);
      expect(a.visibility, NotificationVisibility.public,
          reason: 'sonst steht auf dem gesperrten Bildschirm nichts zu lesen');
      expect(a.playSound, isFalse);
      expect(a.ongoing, isTrue, reason: 'sie soll stehen bleiben wie ein '
          'Widget');
      expect(a.styleInformation, isA<InboxStyleInformation>());
      final inbox = a.styleInformation! as InboxStyleInformation;
      expect(inbox.lines, ['11:00  Keller (To-do)', '14:00  Zahnarzt']);
      expect(inbox.contentTitle, '1 Termin und 1 To-do');
      expect(inbox.summaryText, isNull);
    });

    test('mehr als sechs werden gezaehlt statt aufgezaehlt', () {
      final alle = SperrUebersicht.zeilen(
          [for (var i = 10; i < 18; i++) termin('T$i', i)], const [], jetzt);
      final inbox =
          SperrUebersicht.angaben(alle).styleInformation!
              as InboxStyleInformation;
      expect(inbox.lines, hasLength(SperrUebersicht.maxZeilen));
      expect(inbox.summaryText, 'und 2 weitere');
    });

    test('mit etwas im Kalender steht sie, ohne nicht', () async {
      final start = DateTime.now().add(const Duration(hours: 2));
      await LocalService.saveTodo(todo('Keller',
          stunde: start.hour, minute: start.minute)
          .copyWith(scheduledDate: start));
      await SperrUebersicht.aktualisieren();
      final shows = gezeigt.where((c) => c.method == 'show').toList();
      expect(shows, hasLength(1));
      expect((shows.single.arguments as Map)['id'],
          SperrUebersicht.meldungsId);

      // Abgehakt: dann steht nichts mehr an, also auch keine Meldung.
      gezeigt.clear();
      final t = (await LocalService.getTodoById('t-Keller'))!;
      await LocalService.saveTodo(t.markDone(DateTime.now()));
      await SperrUebersicht.aktualisieren();
      expect(gezeigt.where((c) => c.method == 'show'), isEmpty);
      expect(gezeigt.where((c) => c.method == 'cancel'), hasLength(1));
    });

    test('ausgeschaltet nimmt sie sich zurueck', () async {
      final start = DateTime.now().add(const Duration(hours: 2));
      await LocalService.saveTodo(todo('Keller',
          stunde: start.hour, minute: start.minute)
          .copyWith(scheduledDate: start));
      expect(await SperrUebersicht.istAn(), isTrue);

      gezeigt.clear();
      await SperrUebersicht.setAn(false);
      expect(await SperrUebersicht.istAn(), isFalse);
      expect(gezeigt.where((c) => c.method == 'show'), isEmpty);
      expect(gezeigt.where((c) => c.method == 'cancel'), hasLength(1));
    });

    test('ihre Kennung kommt keiner anderen Meldung in die Quere', () {
      expect(SperrUebersicht.meldungsId, greaterThanOrEqualTo(0));
      expect(SperrUebersicht.meldungsId, isNot(0));
    });
  });
}
