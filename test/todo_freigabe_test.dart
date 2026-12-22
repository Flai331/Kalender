import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/services/todo_freigabe_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Blockier-Schalter am einzelnen Termin.
///
/// Vorher entschied allein der Kalender, ob ein To-do über einen Termin
/// gelegt werden darf. Wer ein To-do neben einen einzelnen fremden Termin
/// legen wollte, hatte nur die Wahl zwischen „gar nichts verschieben" und
/// „die Schranke für alle Termine dieses Kalenders aufmachen". Jetzt
/// entscheidet der Termin — und wer nichts einstellt, bekommt weiter, was
/// der Kalender sagt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TodoFreigabe.resetForTesting();
  });

  CalendarEvent termin({
    String id = 'ics_1',
    String? uid = 'serie-1',
    bool infoOnly = false,
    String source = 'ics',
  }) =>
      CalendarEvent(
        id: id,
        title: 'Dienst',
        startTime: DateTime(2026, 3, 10, 9),
        endTime: DateTime(2026, 3, 10, 10),
        source: source,
        outlookEventId: uid,
        infoOnly: infoOnly,
      );

  group('Die Kette: Termin, Serie, Kalender', () {
    test('ohne eigene Einstellung entscheidet der Kalender', () {
      final e = termin();
      expect(TodoFreigabe.darfHinein(e, kalender: false), isFalse);
      expect(TodoFreigabe.darfHinein(e, kalender: true), isTrue);
    });

    test('ein freigegebener Termin sticht den blockierenden Kalender',
        () async {
      final e = termin();
      await TodoFreigabe.setTermin(e.id, true);
      expect(TodoFreigabe.darfHinein(e, kalender: false), isTrue);
    });

    test('ein blockierter Termin sticht den freigebenden Kalender', () async {
      final e = termin();
      await TodoFreigabe.setTermin(e.id, false);
      expect(TodoFreigabe.darfHinein(e, kalender: true), isFalse);
    });

    test('die Serie gilt fuer jedes Vorkommen', () async {
      final erste = termin(id: 'ics_1');
      final zweite = termin(id: 'ics_2');
      await TodoFreigabe.setSerie('ics:serie-1', true);
      expect(TodoFreigabe.darfHinein(erste, kalender: false), isTrue);
      expect(TodoFreigabe.darfHinein(zweite, kalender: false), isTrue);
    });

    test('der einzelne Termin sticht seine Serie', () async {
      final e = termin();
      await TodoFreigabe.setSerie('ics:serie-1', true);
      await TodoFreigabe.setTermin(e.id, false);
      expect(TodoFreigabe.darfHinein(e, kalender: true), isFalse);
      // Und die anderen Vorkommen bleiben frei.
      expect(
          TodoFreigabe.darfHinein(termin(id: 'ics_2'), kalender: false),
          isTrue);
    });

    test('ein Termin ohne Serie kennt nur sich und den Kalender', () async {
      final e = termin(id: 'ics_9', uid: null);
      expect(TodoFreigabe.darfHinein(e, kalender: false), isFalse);
      await TodoFreigabe.setTermin(e.id, true);
      expect(TodoFreigabe.darfHinein(e, kalender: false), isTrue);
    });

    test('ein eigener Termin hat keine Serie, nur sich selbst', () async {
      // Bei eigenen Terminen gibt es keinen Serien-Schluessel (der haengt an
      // der UID aus dem Abo) — der Termin selbst muss reichen.
      final e = termin(id: 'app_1', source: 'app');
      await TodoFreigabe.setSerie('ics:serie-1', false);
      expect(TodoFreigabe.darfHinein(e, kalender: true), isTrue);
      await TodoFreigabe.setTermin(e.id, false);
      expect(TodoFreigabe.darfHinein(e, kalender: true), isFalse);
    });

    test('nur zur Kenntnis verbietet gar nichts', () async {
      final e = termin(infoOnly: true);
      // Selbst ein ausdrueckliches „blockiert" aendert daran nichts: so ein
      // Termin nimmt an der Planung ueberhaupt nicht teil.
      await TodoFreigabe.setTermin(e.id, false);
      expect(TodoFreigabe.darfHinein(e, kalender: false), isTrue);
    });
  });

  group('Was gespeichert wird', () {
    test('die Vorgabe wird nicht behalten', () async {
      final e = termin();
      await TodoFreigabe.setTermin(e.id, true);
      expect(TodoFreigabe.fuerTermin(e.id), isTrue);
      await TodoFreigabe.setTermin(e.id, null);
      expect(TodoFreigabe.fuerTermin(e.id), isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('todo_drop_events'), '{}');
    });

    test('ueber einen Neustart hinweg', () async {
      await TodoFreigabe.setTermin('ics_1', false);
      await TodoFreigabe.setSerie('ics:serie-1', true);
      TodoFreigabe.resetForTesting();
      expect(TodoFreigabe.fuerTermin('ics_1'), isNull);
      await TodoFreigabe.load();
      expect(TodoFreigabe.fuerTermin('ics_1'), isFalse);
      expect(TodoFreigabe.fuerSerie('ics:serie-1'), isTrue);
      expect(TodoFreigabe.istGeladen, isTrue);
    });

    test('eine unlesbare Einstellung haelt die App nicht auf', () async {
      SharedPreferences.setMockInitialValues({
        'todo_drop_events': 'kein JSON',
        'todo_drop_series': '[1,2,3]',
      });
      await TodoFreigabe.load();
      expect(TodoFreigabe.fuerTermin('ics_1'), isNull);
      expect(TodoFreigabe.darfHinein(termin(), kalender: true), isTrue);
    });

    test('was kein Ja oder Nein ist, wird uebergangen', () async {
      SharedPreferences.setMockInitialValues({
        'todo_drop_events': '{"ics_1": "vielleicht", "ics_2": true}',
      });
      await TodoFreigabe.load();
      expect(TodoFreigabe.fuerTermin('ics_1'), isNull);
      expect(TodoFreigabe.fuerTermin('ics_2'), isTrue);
    });

    test('jede Aenderung zaehlt die Revision hoch', () async {
      final vorher = TodoFreigabe.revision.value;
      await TodoFreigabe.setTermin('ics_1', true);
      expect(TodoFreigabe.revision.value, greaterThan(vorher));
    });
  });

  group('Was der Dialog anzeigt', () {
    test('auf der Serien-Ebene erbt man vom Kalender', () async {
      final e = termin();
      await TodoFreigabe.setSerie('ics:serie-1', true);
      expect(
          TodoFreigabe.geerbt(e, kalender: false, serienEbene: true), isFalse);
    });

    test('am einzelnen Termin erbt man von der Serie', () async {
      final e = termin();
      await TodoFreigabe.setSerie('ics:serie-1', true);
      expect(
          TodoFreigabe.geerbt(e, kalender: false, serienEbene: false), isTrue);
    });

    test('steht in der Serie nichts, zaehlt der Kalender', () {
      final e = termin();
      expect(
          TodoFreigabe.geerbt(e, kalender: true, serienEbene: false), isTrue);
    });

    test('hatEigenes sieht Termin und Serie', () async {
      final e = termin();
      expect(TodoFreigabe.hatEigenes(e), isFalse);
      await TodoFreigabe.setSerie('ics:serie-1', true);
      expect(TodoFreigabe.hatEigenes(e), isTrue);
      await TodoFreigabe.setSerie('ics:serie-1', null);
      await TodoFreigabe.setTermin(e.id, false);
      expect(TodoFreigabe.hatEigenes(e), isTrue);
    });
  });
}
