import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/db/app_database.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/local_service.dart';
import 'package:kalender/services/reminder_service.dart';
import 'package:kalender/services/sperrbildschirm_service.dart';
import 'package:kalender/services/todo_lauf.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Anstehende To-dos auf dem Sperrbildschirm starten, pausieren, beenden.
///
/// Der Knopf muss auch dann noch das Richtige tun, wenn die App gar nicht
/// läuft — darum rechnet hier ein Dienst und kein Bildschirm.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2026, 11, 23, 9, 0);

  Todo todo({
    String id = 't1',
    String titel = 'Keller',
    DateTime? tag,
    int? stunde,
    int minute = 0,
    int dauer = 30,
    TodoStatus status = TodoStatus.pending,
    bool fertig = false,
    DateTime? begonnen,
    DateTime? pauseSeit,
    int pausiert = 0,
    RepeatType wiederholung = RepeatType.none,
    List<int> verlauf = const [],
  }) =>
      Todo(
        id: id,
        createdAt: DateTime(2026, 11, 1),
        title: titel,
        description: '',
        estimatedMinutes: dauer,
        scheduledDate: tag,
        scheduledStartHour: stunde,
        scheduledStartMinute: minute,
        status: status,
        isCompleted: fertig,
        actualStart: begonnen,
        pauseStart: pauseSeit,
        pausedMinutes: pausiert,
        repeatType: wiederholung,
        durationHistory: verlauf,
      );

  group('Wer auf den Sperrbildschirm gehoert', () {
    test('was in den naechsten zwei Stunden anfaengt', () {
      final dran = SperrbildschirmService.anstehende([
        todo(id: 'gleich', tag: DateTime(2026, 11, 23), stunde: 10),
        todo(id: 'spaeter', tag: DateTime(2026, 11, 23), stunde: 15),
      ], jetzt, 2);
      expect(dran.map((t) => t.id), ['gleich']);
    });

    test('mit mehr Stunden wird der Kreis groesser', () {
      final dran = SperrbildschirmService.anstehende([
        todo(id: 'gleich', tag: DateTime(2026, 11, 23), stunde: 10),
        todo(id: 'spaeter', tag: DateTime(2026, 11, 23), stunde: 15),
      ], jetzt, 8);
      expect(dran.map((t) => t.id), ['gleich', 'spaeter'],
          reason: 'und nach Anfangszeit sortiert');
    });

    test('bei 0 Stunden gar keiner', () {
      expect(
          SperrbildschirmService.anstehende(
              [todo(tag: DateTime(2026, 11, 23), stunde: 10)], jetzt, 0),
          isEmpty);
    });

    test('was laeuft, bleibt — auch wenn es fuer morgen eingeplant war', () {
      // Sonst liesse es sich nicht mehr beenden, und genau das ist der
      // Knopf, den man dann braucht.
      final dran = SperrbildschirmService.anstehende([
        todo(
            id: 'laeuft',
            tag: DateTime(2026, 11, 24),
            stunde: 8,
            status: TodoStatus.started,
            begonnen: jetzt),
        todo(
            id: 'pausiert',
            tag: DateTime(2026, 11, 24),
            stunde: 9,
            status: TodoStatus.paused,
            pauseSeit: jetzt),
      ], jetzt, 2);
      expect(dran.map((t) => t.id), containsAll(['laeuft', 'pausiert']));
    });

    test('Erledigtes und Ungeplantes nicht', () {
      final dran = SperrbildschirmService.anstehende([
        todo(
            id: 'fertig',
            tag: DateTime(2026, 11, 23),
            stunde: 10,
            status: TodoStatus.done),
        todo(id: 'abgehakt', tag: DateTime(2026, 11, 23), stunde: 10,
            fertig: true),
        todo(id: 'ungeplant'),
      ], jetzt, 2);
      expect(dran, isEmpty);
    });

    test('was laengst vorbei ist, faellt wieder weg', () {
      // 7:00 plus 30 Minuten Dauer plus eine Stunde Nachlauf: um 9:00 ist
      // es raus. Das von 8:45 steht noch.
      final dran = SperrbildschirmService.anstehende([
        todo(id: 'alt', tag: DateTime(2026, 11, 23), stunde: 7),
        todo(id: 'eben', tag: DateTime(2026, 11, 23), stunde: 8, minute: 45),
      ], jetzt, 2);
      expect(dran.map((t) => t.id), ['eben']);
    });
  });

  group('Wann die Meldung von selbst kommt', () {
    test('zwei Stunden vor dem Anfang', () {
      final t = todo(tag: DateTime(2026, 11, 23), stunde: 14, minute: 30);
      expect(SperrbildschirmService.wecker(t, jetzt, 2),
          DateTime(2026, 11, 23, 12, 30));
    });

    test('wer schon im Fenster steht, braucht keinen Wecker', () {
      final t = todo(tag: DateTime(2026, 11, 23), stunde: 10);
      expect(SperrbildschirmService.wecker(t, jetzt, 2), isNull,
          reason: 'der wird sofort gezeigt');
    });

    test('nichts fuer Erledigtes, Laufendes, Ungeplantes und Fernes', () {
      expect(
          SperrbildschirmService.wecker(
              todo(
                  tag: DateTime(2026, 11, 23),
                  stunde: 14,
                  status: TodoStatus.done),
              jetzt,
              2),
          isNull);
      expect(
          SperrbildschirmService.wecker(
              todo(
                  tag: DateTime(2026, 11, 23),
                  stunde: 14,
                  status: TodoStatus.started),
              jetzt,
              2),
          isNull);
      expect(SperrbildschirmService.wecker(todo(), jetzt, 2), isNull);
      expect(
          SperrbildschirmService.wecker(
              todo(tag: DateTime(2026, 12, 23), stunde: 14), jetzt, 2),
          isNull,
          reason: 'weiter als sieben Tage wird nicht gestellt');
    });
  });

  group('Welche Knoepfe', () {
    test('je nach Zustand zwei', () {
      expect(TodoLauf.knoepfe(todo()), [Lauf.start, Lauf.fertig]);
      expect(TodoLauf.knoepfe(todo(status: TodoStatus.started)),
          [Lauf.pause, Lauf.fertig]);
      expect(TodoLauf.knoepfe(todo(status: TodoStatus.paused)),
          [Lauf.weiter, Lauf.fertig]);
      expect(TodoLauf.knoepfe(todo(status: TodoStatus.done)), isEmpty);
      expect(TodoLauf.knoepfe(todo(fertig: true)), isEmpty);
    });

    test('die Kennung findet zurueck', () {
      expect(Lauf.ausId('todo_pause'), Lauf.pause);
      expect(Lauf.ausId('etwas_anderes'), isNull);
      expect(Lauf.ausId(null), isNull);
    });
  });

  group('Was ein Knopf rechnet', () {
    test('Start merkt sich die Zeit', () {
      final t = TodoLauf.naechster(todo(), Lauf.start, jetzt);
      expect(t.status, TodoStatus.started);
      expect(t.actualStart, jetzt);
    });

    test('Pause zaehlt die Pausenminuten zusammen', () {
      final t = todo(
          status: TodoStatus.started,
          pauseSeit: DateTime(2026, 11, 23, 8, 40),
          pausiert: 5);
      final neu = TodoLauf.naechster(t, Lauf.pause, jetzt);
      expect(neu.status, TodoStatus.paused);
      expect(neu.pausedMinutes, 25, reason: '5 plus die 20 Minuten seit 8:40');
    });

    test('Weiter laeuft wieder', () {
      final neu = TodoLauf.naechster(
          todo(status: TodoStatus.paused, pauseSeit: jetzt),
          Lauf.weiter,
          jetzt);
      expect(neu.status, TodoStatus.started);
      expect(neu.pauseStart, isNull);
    });

    test('Fertig hakt ab und lernt die Dauer', () {
      final t = todo(
        status: TodoStatus.started,
        begonnen: DateTime(2026, 11, 23, 8, 0),
        pausiert: 10,
        dauer: 30,
        wiederholung: RepeatType.weekly,
      );
      final neu = TodoLauf.naechster(t, Lauf.fertig, jetzt);
      expect(neu.status, TodoStatus.done);
      expect(neu.isCompleted, isTrue);
      expect(neu.actualEnd, jetzt);
      expect(neu.estimatedMinutes, 50,
          reason: 'eine Stunde gebraucht, 10 Minuten davon Pause');
      expect(neu.durationHistory, [50]);
    });

    test('ohne Wiederholung bleibt die Schaetzung stehen', () {
      final t = todo(
          status: TodoStatus.started,
          begonnen: DateTime(2026, 11, 23, 8, 0),
          dauer: 30);
      expect(TodoLauf.naechster(t, Lauf.fertig, jetzt).estimatedMinutes, 30);
    });
  });

  group('Der Knopf schreibt wirklich', () {
    late AppDatabase db;
    final gezeigt = <MethodCall>[];

    setUp(() async {
      // Die Uebersicht ist eine zweite Meldung und wird anderswo geprueft
      // (sperr_uebersicht_test.dart) - hier wuerde sie nur mitzaehlen.
      SharedPreferences.setMockInitialValues({'sperr_uebersicht_an': false});
      db = AppDatabase.forTesting(NativeDatabase.memory());
      await LocalService.init(db);
      gezeigt.clear();
      // Im Test meldet sich kein Plugin an: ohne das haelt das Paket seine
      // Android-Umsetzung fuer nicht vorhanden und wirft beim ersten
      // Zeigen einen LateInitializationError.
      AndroidFlutterLocalNotificationsPlugin.registerWith();
      // Und ohne diesen Platzhalter faende der Kanal niemanden — mit ihm
      // laesst sich nachsehen, was die Meldung wirklich mitbringt.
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

    test('Start setzt das To-do in der Datenbank auf laeuft', () async {
      await LocalService.saveTodo(
          todo(tag: DateTime(2026, 11, 23), stunde: 10));
      await SperrbildschirmService.behandeln(
          'todo_start', SperrbildschirmService.nutzlast('t1'));

      final neu = await LocalService.getTodoById('t1');
      expect(neu?.status, TodoStatus.started);
      expect(neu?.actualStart, isNotNull);
    });

    test('und die Meldung bekommt danach die neuen Knoepfe', () async {
      await LocalService.saveTodo(
          todo(tag: DateTime(2026, 11, 23), stunde: 10));
      await SperrbildschirmService.behandeln(
          'todo_start', SperrbildschirmService.nutzlast('t1'));

      final zeigen = gezeigt.where((c) => c.method == 'show').toList();
      expect(zeigen, hasLength(1), reason: 'dieselbe Meldung noch einmal');
      final args = zeigen.single.arguments as Map;
      expect(args['id'], SperrbildschirmService.meldungsId('t1'));
      final knoepfe = ((args['platformSpecifics'] as Map)['actions'] as List)
          .map((a) => (a as Map)['id'])
          .toList();
      expect(knoepfe, ['todo_pause', 'todo_fertig'],
          reason: 'aus Start wird Pause');

      final angaben = args['platformSpecifics'] as Map;
      // Der Punkt, an dem der Text auf dem **gesperrten** Bildschirm
      // ueberhaupt lesbar wird. Ohne ihn stuenden dort nur Knoepfe ohne
      // Zusammenhang.
      expect(angaben['visibility'], NotificationVisibility.public.index,
          reason: 'sonst verbirgt Android den Inhalt im gesperrten Zustand');
      expect(angaben['ongoing'], isTrue,
          reason: 'was laeuft, soll man nicht aus Versehen wegwischen');
      // Es ist das einzige und damit das naechste: eigener Kanal,
      // aufgeklappt.
      expect(angaben['channelId'], 'todo_sperre_naechst');
    });

    test('Fertig nimmt die Meldung weg', () async {
      // Erst steht sie wirklich da — sonst gaebe es nichts wegzunehmen.
      final start = DateTime.now().add(const Duration(minutes: 10));
      await LocalService.saveTodo(todo(
          tag: start,
          stunde: start.hour,
          minute: start.minute,
          status: TodoStatus.started,
          begonnen: DateTime.now()));
      await SperrbildschirmService.aktualisieren();
      expect(gezeigt.where((c) => c.method == 'show'), hasLength(1));

      gezeigt.clear();
      await SperrbildschirmService.behandeln(
          'todo_fertig', SperrbildschirmService.nutzlast('t1'));

      expect((await LocalService.getTodoById('t1'))?.status, TodoStatus.done);
      expect(
          gezeigt
              .where((c) => c.method == 'cancel')
              .map((c) => (c.arguments as Map)['id']),
          contains(SperrbildschirmService.meldungsId('t1')));
      expect(gezeigt.where((c) => c.method == 'show'), isEmpty,
          reason: 'ein abgehaktes To-do steht nicht mehr dort');
    });

    test('ein Knopf, der nicht mehr passt, raeumt nur auf', () async {
      // Die Meldung von gestern bietet „Start", das To-do laeuft aber
      // laengst: dann wird nichts umgeschrieben.
      await LocalService.saveTodo(todo(
          tag: DateTime(2026, 11, 23), stunde: 10,
          status: TodoStatus.started, begonnen: jetzt));
      await SperrbildschirmService.behandeln(
          'todo_start', SperrbildschirmService.nutzlast('t1'));

      final neu = await LocalService.getTodoById('t1');
      expect(neu?.status, TodoStatus.started);
      expect(neu?.actualStart, jetzt, reason: 'die Zeit blieb stehen');
      expect(gezeigt.where((c) => c.method == 'cancel'), hasLength(1));
    });

    test('Unsinn aus der Nutzlast tut gar nichts', () async {
      await LocalService.saveTodo(
          todo(tag: DateTime(2026, 11, 23), stunde: 10));
      await SperrbildschirmService.behandeln('todo_start', 'anstehend:t1');
      await SperrbildschirmService.behandeln('irgendwas', 'sperre:t1');
      await SperrbildschirmService.behandeln(null, null);

      expect((await LocalService.getTodoById('t1'))?.status,
          TodoStatus.pending);
      expect(gezeigt, isEmpty);
    });

    test('ein geloeschtes To-do nimmt seine Meldung mit', () async {
      await SperrbildschirmService.behandeln(
          'todo_start', SperrbildschirmService.nutzlast('weg'));
      expect(gezeigt.where((c) => c.method == 'cancel'), hasLength(1));
    });

    test('aus der App gedrueckt zeigt der Sperrbildschirm dasselbe',
        () async {
      // Derselbe Weg, nur andersherum: wer im Dialog auf Start drueckt,
      // soll auf dem Sperrbildschirm "Pause" vorfinden.
      final start = DateTime.now().add(const Duration(minutes: 20));
      await LocalService.saveTodo(todo(
          tag: start, stunde: start.hour, minute: start.minute));
      expect(await TodoLauf.ausDialog('start',
          (await LocalService.getTodoById('t1'))!), isTrue);

      final zeigen =
          gezeigt.where((c) => c.method == 'show').toList();
      expect(zeigen, hasLength(1));
      final knoepfe = (((zeigen.single.arguments as Map)['platformSpecifics']
              as Map)['actions'] as List)
          .map((a) => (a as Map)['id']);
      expect(knoepfe, ['todo_pause', 'todo_fertig']);
    });

    test('der Dialog kennt auch Antworten, die nicht hierher gehoeren',
        () async {
      await LocalService.saveTodo(todo());
      final t = (await LocalService.getTodoById('t1'))!;
      expect(await TodoLauf.ausDialog('edit', t), isFalse);
      expect(await TodoLauf.ausDialog('delete', t), isFalse);
      expect(await TodoLauf.ausDialog(null, t), isFalse);
      expect((await LocalService.getTodoById('t1'))?.status,
          TodoStatus.pending);
    });

    test('ein geloeschtes To-do nimmt seine Meldung mit — von ueberall',
        () async {
      final start = DateTime.now().add(const Duration(minutes: 20));
      await LocalService.saveTodo(todo(
          tag: start, stunde: start.hour, minute: start.minute));
      await SperrbildschirmService.aktualisieren();
      expect(gezeigt.where((c) => c.method == 'show'), hasLength(1));

      gezeigt.clear();
      await TodoLauf.loeschen('t1');

      expect(await LocalService.getTodoById('t1'), isNull);
      expect(
          gezeigt
              .where((c) => c.method == 'cancel')
              .map((c) => (c.arguments as Map)['id']),
          contains(SperrbildschirmService.meldungsId('t1')),
          reason: 'sonst bliebe es auf dem Sperrbildschirm stehen');
    });

    test('die Stundenzahl laesst sich einstellen', () async {
      expect(await SperrbildschirmService.stunden(),
          SperrbildschirmService.stundenVorgabe);
      await SperrbildschirmService.setStunden(6);
      expect(await SperrbildschirmService.stunden(), 6);
    });

    test('bei "Aus" steht nichts auf dem Sperrbildschirm', () async {
      await LocalService.saveTodo(
          todo(tag: DateTime(2026, 11, 23), stunde: 10));
      await SperrbildschirmService.setStunden(0);
      expect(gezeigt.where((c) => c.method == 'show'), isEmpty);
    });

    test('aktualisieren zeigt und raeumt wieder ab', () async {
      await LocalService.saveTodo(todo(
          tag: DateTime.now().add(const Duration(minutes: 30)),
          stunde: DateTime.now().add(const Duration(minutes: 30)).hour,
          minute: DateTime.now().add(const Duration(minutes: 30)).minute));
      await SperrbildschirmService.aktualisieren();
      expect(gezeigt.where((c) => c.method == 'show'), hasLength(1));

      // Erledigt: beim naechsten Durchgang muss die Meldung weg.
      gezeigt.clear();
      await LocalService.saveTodo(
          (await LocalService.getTodoById('t1'))!.markDone(DateTime.now()));
      await SperrbildschirmService.aktualisieren();
      expect(gezeigt.where((c) => c.method == 'show'), isEmpty);
      expect(gezeigt.where((c) => c.method == 'cancel'), hasLength(1));
    });
  });

  group('Die Kennungen', () {
    test('jede Meldungsart hat ihre eigene Zahl', () {
      expect(SperrbildschirmService.meldungsId('t1'),
          isNot(SperrbildschirmService.meldungsId('t2')));
      expect(SperrbildschirmService.meldungsId('t1'), greaterThanOrEqualTo(0));
      expect(SperrbildschirmService.todoAus('sperre:t1'), 't1');
      expect(SperrbildschirmService.todoAus('anstehend:t1'), isNull);
      expect(SperrbildschirmService.todoAus('sperre:'), isNull);
      expect(SperrbildschirmService.todoAus(null), isNull);
    });
  });

  group('Was in der Meldung steht', () {
    test('anstehend mit Uhrzeit und Dauer', () {
      expect(
          SperrbildschirmService.text(
              todo(tag: DateTime(2026, 11, 23), stunde: 14, minute: 5)),
          'Steht um 14:05 an · 30 Min.');
    });

    test('laufend und pausiert mit dem Zeitpunkt', () {
      expect(
          SperrbildschirmService.text(todo(
              status: TodoStatus.started,
              begonnen: DateTime(2026, 11, 23, 9, 7))),
          'Läuft seit 09:07');
      expect(
          SperrbildschirmService.text(todo(
              status: TodoStatus.paused,
              pauseSeit: DateTime(2026, 11, 23, 9, 40))),
          'Pausiert seit 09:40');
    });
  });

  test('der Rueckruf fuer Knoepfe steht bereit', () {
    // Verdrahtet main.dart; hier nur, dass es das Feld gibt und es ein
    // anderes ist als das fuers Antippen.
    ReminderService.onAktion = (a, p) {};
    expect(ReminderService.onAktion, isNotNull);
    ReminderService.onAktion = null;
  });

  group('Reihenfolge und Aufklappen', () {
    test('was laeuft steht vorn, dann nach Anfangszeit', () {
      final dran = SperrbildschirmService.anstehende([
        todo(id: 'um10', tag: DateTime(2026, 11, 23), stunde: 10),
        todo(
            id: 'laeuft',
            tag: DateTime(2026, 11, 23),
            stunde: 10,
            minute: 30,
            status: TodoStatus.started,
            begonnen: jetzt),
        todo(id: 'um0915', tag: DateTime(2026, 11, 23), stunde: 9,
            minute: 15),
      ], jetzt, 2);
      expect(dran.map((t) => t.id), ['laeuft', 'um0915', 'um10'],
          reason: 'woran man sitzt, ist am naechsten dran');
    });

    test('die Reihung dreht die Anfangszeit um', () {
      // Android sortiert das neueste `when` nach oben — gewollt ist das
      // frueheste.
      final frueh =
          SperrbildschirmService.reihung(todo(tag: DateTime(2026, 11, 23),
              stunde: 9));
      final spaet =
          SperrbildschirmService.reihung(todo(tag: DateTime(2026, 11, 23),
              stunde: 17));
      expect(frueh, greaterThan(spaet));
      expect(SperrbildschirmService.reihung(todo()), 0);
    });

    test('nur das naechste bekommt den eigenen Kanal und den Aufklapptext',
        () {
      final t = todo(tag: DateTime(2026, 11, 23), stunde: 10);
      final oben = SperrbildschirmService.angaben(t, naechstes: true);
      final darunter = SperrbildschirmService.angaben(t);

      expect(oben.channelId, 'todo_sperre_naechst');
      expect(oben.importance, Importance.defaultImportance,
          reason: 'leise Meldungen stehen ab Android 12 in einem eigenen '
              'Abschnitt darunter');
      expect(oben.styleInformation, isA<BigTextStyleInformation>());
      // Still bleibt auch das naechste: es ist eine Schaltflaeche, keine
      // Erinnerung.
      expect(oben.playSound, isFalse);

      expect(darunter.channelId, 'todo_sperre');
      expect(darunter.importance, Importance.low);
      expect(darunter.styleInformation, isNull);
    });
  });

  group('Mehrere auf einmal', () {
    late AppDatabase db;
    final gezeigt = <MethodCall>[];

    List<Map> shows() => gezeigt
        .where((c) => c.method == 'show')
        .map((c) => c.arguments as Map)
        .toList();

    setUp(() async {
      // Die Uebersicht ist eine zweite Meldung und wird anderswo geprueft
      // (sperr_uebersicht_test.dart) - hier wuerde sie nur mitzaehlen.
      SharedPreferences.setMockInitialValues({'sperr_uebersicht_an': false});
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

    /// Zwei To-dos, die beide in der naechsten Stunde anstehen.
    Future<void> zwei() async {
      final jetzt = DateTime.now();
      final frueh = jetzt.add(const Duration(minutes: 20));
      final spaet = jetzt.add(const Duration(minutes: 50));
      await LocalService.saveTodo(todo(
          id: 'frueh',
          titel: 'Zuerst',
          tag: frueh,
          stunde: frueh.hour,
          minute: frueh.minute));
      await LocalService.saveTodo(todo(
          id: 'spaet',
          titel: 'Danach',
          tag: spaet,
          stunde: spaet.hour,
          minute: spaet.minute));
    }

    test('das naechste steht oben und ist aufgeklappt, das andere nicht',
        () async {
      await zwei();
      await SperrbildschirmService.aktualisieren();

      final alle = shows();
      expect(alle, hasLength(2));
      expect(alle[0]['title'], 'Zuerst');
      final ersteAngaben = alle[0]['platformSpecifics'] as Map;
      final zweiteAngaben = alle[1]['platformSpecifics'] as Map;
      expect(ersteAngaben['channelId'], 'todo_sperre_naechst');
      expect(ersteAngaben['style'], AndroidNotificationStyle.bigText.index,
          reason: 'aufklappbar, damit die Knoepfe gleich dastehen');
      expect(zweiteAngaben['channelId'], 'todo_sperre');
      expect(zweiteAngaben['style'], AndroidNotificationStyle.defaultStyle
          .index);
      expect(ersteAngaben['when'], greaterThan(zweiteAngaben['when'] as int),
          reason: 'das frueheste muss das groesste `when` haben, weil '
              'Android das neueste nach oben sortiert');
      expect(ersteAngaben['showWhen'], isFalse,
          reason: 'die Zahl ordnet nur, sie ist keine Uhrzeit');
    });

    test('wer angefangen wird, rueckt nach oben', () async {
      await zwei();
      await SperrbildschirmService.aktualisieren();
      gezeigt.clear();

      // Das spaetere To-do starten: jetzt ist es das, woran man sitzt.
      await SperrbildschirmService.behandeln(
          'todo_start', SperrbildschirmService.nutzlast('spaet'));

      final alle = shows();
      expect(alle, hasLength(2), reason: 'beide neu gezeichnet');
      expect(alle[0]['title'], 'Danach');
      expect((alle[0]['platformSpecifics'] as Map)['channelId'],
          'todo_sperre_naechst');
      expect((alle[1]['platformSpecifics'] as Map)['channelId'],
          'todo_sperre',
          reason: 'das frueher geplante steht jetzt darunter');

      // Beide mussten dafuer einmal weg: Android wechselt den Kanal einer
      // stehenden Meldung nicht.
      final weg = gezeigt
          .where((c) => c.method == 'cancel')
          .map((c) => (c.arguments as Map)['id'])
          .toSet();
      expect(
          weg,
          containsAll({
            SperrbildschirmService.meldungsId('frueh'),
            SperrbildschirmService.meldungsId('spaet'),
          }),
          reason: 'die alte obere und die neue obere — die Uebersicht '
              'nimmt sich hier zusaetzlich zurueck, weil sie aus ist');
    });
  });
}
