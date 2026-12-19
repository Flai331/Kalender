import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/ics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Ort aus einem Abo-Termin.
///
/// Das war der Grund, warum im Kalender nie eine Anfahrt stand: `LOCATION`
/// wurde beim Einlesen weggeworfen. Ein Termin ohne Adresse ist für den
/// Fahrtplaner kein Kandidat — er rechnet nichts, und über dem Block bleibt
/// es leer. Kein Schlüssel und keine Einstellung konnte daran etwas ändern,
/// weil die Rechnung gar nicht erst anfing.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String stempel(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}'
      '${d.month.toString().padLeft(2, '0')}'
      '${d.day.toString().padLeft(2, '0')}T'
      '${d.hour.toString().padLeft(2, '0')}'
      '${d.minute.toString().padLeft(2, '0')}'
      '${d.second.toString().padLeft(2, '0')}';

  /// Ein Termin, der wirklich bevorsteht — sonst ist er ohnehin kein
  /// Kandidat, und der Test würde das Falsche beweisen.
  ///
  /// Nie um Mitternacht: ein Termin von 00:00 bis 00:00 gilt als ganztägig
  /// und fliegt aus der Liste. Das würde den Test nachts kippen lassen,
  /// nicht die Sache, um die es geht.
  DateTime bald() {
    final s = DateTime.now().add(const Duration(hours: 2));
    return s.hour == 0 ? s.add(const Duration(hours: 1)) : s;
  }

  String kalenderMit(String zeilen, {DateTime? start}) {
    final s = start ?? DateTime(2026, 3, 10, 9);
    return '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:abc-1
SUMMARY:Zahnarzt
DTSTART:${stempel(s)}
DTEND:${stempel(s.add(const Duration(hours: 1)))}
$zeilen
END:VEVENT
END:VCALENDAR''';
  }

  late Directory ordner;

  Future<CalendarEvent> eingelesen(String zeilen, {DateTime? start}) async {
    final datei = File('${ordner.path}/kalender.ics');
    await datei.writeAsString(kalenderMit(zeilen, start: start));
    await IcsService.addFile(datei.path, 'Arbeit');
    final events = await IcsService.fetchEvents();
    return events.single;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    IcsService.pufferLeeren();
    ordner = await Directory.systemTemp.createTemp('ics_ort');
  });

  tearDown(() async {
    if (ordner.existsSync()) await ordner.delete(recursive: true);
  });

  group('Der Ort kommt im Termin an', () {
    test('LOCATION wird zur Adresse', () async {
      final e = await eingelesen('LOCATION:Domshof 1');
      expect(e.address, 'Domshof 1');
    });

    test('das maskierte Komma kommt als Komma an', () async {
      // Genau so schreibt jeder Kalender eine Adresse: iCalendar verlangt
      // das Komma maskiert. Unmaskiert stünde "Bahnhofstr. 5\, 28195" im
      // Feld, und kein Geocoder fände das.
      final e = await eingelesen(r'LOCATION:Bahnhofstr. 5\, 28195 Bremen');
      expect(e.address, 'Bahnhofstr. 5, 28195 Bremen');
    });

    test('ohne LOCATION bleibt die Adresse leer', () async {
      final e = await eingelesen('DESCRIPTION:Kontrolle');
      expect(e.address, isNull);
    });

    test('ein leeres LOCATION zählt als keines', () async {
      final e = await eingelesen('LOCATION:');
      expect(e.address, isNull);
    });

    test('Leerraum am Rand fliegt weg', () async {
      final e = await eingelesen('LOCATION:   Domshof 1  ');
      expect(e.address, 'Domshof 1');
    });

    test('der Rest des Termins bleibt, wie er war', () async {
      final e = await eingelesen('LOCATION:Domshof 1');
      expect(e.title, 'Zahnarzt');
      expect(e.source, 'ics');
      expect(e.isAllDay, isFalse);
    });
  });

  group('Und wird damit zum Kandidaten', () {
    test('ein Abo-Termin mit Ort steht in der Liste', () async {
      final e = await eingelesen('LOCATION:Domshof 1', start: bald());
      final offen = Fahrtplaner.kandidaten(
          events: [e], todos: const <Todo>[], now: DateTime.now());
      expect(offen, hasLength(1));
      expect(offen.single.adresse, 'Domshof 1');
      expect(offen.single.id, e.id);
    });

    test('ohne Ort steht er nicht darin — das war der Fehler', () async {
      final e = await eingelesen('DESCRIPTION:Kontrolle', start: bald());
      final offen = Fahrtplaner.kandidaten(
          events: [e], todos: const <Todo>[], now: DateTime.now());
      expect(offen, isEmpty);
    });
  });
}
