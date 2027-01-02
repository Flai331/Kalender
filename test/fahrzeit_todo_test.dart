import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/fortbewegung.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/week/fahrzeit_zeile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Im Blatt zum To-do soll dasselbe stehen wie beim Termin: wann man
/// losmuss, wann man zurück ist, und woher die Zahl kommt.
///
/// Gerechnet wurde für To-dos mit Adresse schon immer — der Wecker zum
/// Losfahren kannte sie, die Woche zeichnete ihren Fahrtbalken. Nur im
/// Blatt stand davon nichts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2027, 1, 2, 9);
  const hier = GeoPoint(53.07, 8.8);
  const dort = GeoPoint(53.08, 8.81);

  Gemerkt gemerkt(int minuten, {int? zurueck}) => (
        minuten: minuten,
        quelle: Fahrtquelle.osm,
        stand: jetzt,
        von: hier,
        nach: dort,
        adresse: 'Domshof 8-12, 28195 Bremen',
        zurueck: zurueck,
        stopps: '',
      );

  Todo todo({
    String id = 't1',
    String? adresse = 'manufaktum Bremen domshof',
    int? eigenVor,
    int? eigenNach,
    bool geplant = true,
  }) =>
      Todo(
        id: id,
        title: 'Geschenk Bo umtauschen',
        createdAt: DateTime(2026, 12, 20),
        estimatedMinutes: 15,
        address: adresse,
        scheduledDate: geplant ? DateTime(2027, 1, 2) : null,
        scheduledStartHour: geplant ? 12 : null,
        scheduledStartMinute: geplant ? 45 : null,
        travelBeforeOverride: eigenVor,
        travelAfterOverride: eigenNach,
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting(puffer: 0);
  });

  group('Die Uhrzeiten', () {
    test('ohne Fahrt steht nur der Zeitraum da', () {
      expect(FahrzeitZeileTodo.zeitLabel(todo()),
          '12:45 – 13:00  ·  15 Min');
    });

    test('mit Fahrt steht davor, wann man losmuss', () {
      Fahrtplaner.resetForTesting(puffer: 0, zeiten: {'t1': gemerkt(15)});
      expect(
        FahrzeitZeileTodo.zeitLabel(todo()),
        '\u{1F697} Losfahren: 12:30\n'
        '12:45 – 13:00  ·  15 Min\n'
        '\u{1F3E0} Rückkunft: 13:15',
      );
    });

    test('der Puffer steckt mit drin', () {
      Fahrtplaner.resetForTesting(puffer: 5, zeiten: {'t1': gemerkt(15)});
      expect(FahrzeitZeileTodo.zeitLabel(todo()),
          startsWith('\u{1F697} Losfahren: 12:25'));
    });

    test('über Mitternacht zurück zählt der Tag mit', () {
      Fahrtplaner.resetForTesting(puffer: 0, zeiten: {'t1': gemerkt(90)});
      expect(
        FahrzeitZeileTodo.zeitLabel(todo(), mitDatum: true),
        contains('Losfahren: 02.01 11:15'),
      );
    });

    test('ein ungeplantes To-do behält seinen alten Satz', () {
      expect(FahrzeitZeileTodo.zeitLabel(todo(geplant: false)),
          '15 Min geplant');
    });
  });

  group('Die Zeile darunter', () {
    test('ohne Adresse: keine An-/Abfahrt', () {
      expect(FahrzeitZeileTodo.text(todo(adresse: null), jetzt: jetzt),
          'Keine An-/Abfahrt');
    });

    test('gerechnet, mit Mittel und Puffer', () {
      Fahrtplaner.resetForTesting(
        puffer: 5,
        zeiten: {'t1': gemerkt(15)},
        mittelJe: {'t1': Fortbewegung.rad},
      );
      expect(
        FahrzeitZeileTodo.text(todo(), jetzt: jetzt),
        'Anfahrt 20 Min · Abfahrt 20 Min — gerechnet (Fahrrad), '
        'mit 5 Min Puffer',
      );
    });

    test('ein eigener Wert am To-do sagt das auch', () {
      expect(FahrzeitZeileTodo.text(todo(eigenVor: 25), jetzt: jetzt),
          'Anfahrt 25 Min — für dieses To-do');
    });

    test('ein ausdrückliches Keine bleibt Keine', () {
      expect(
          FahrzeitZeileTodo.text(todo(eigenVor: 0, eigenNach: 0),
              jetzt: jetzt),
          'Keine An-/Abfahrt');
    });
  });

  group('Was noch nicht gerechnet ist', () {
    test('mit dem Rad erst drei Stunden vorher', () {
      Fahrtplaner.resetForTesting(mittelJe: {'t1': Fortbewegung.rad});
      expect(FahrzeitZeileTodo.text(todo(), jetzt: jetzt),
          'Wird ab 02.01 09:45 gerechnet (Fahrrad)');
    });

    test('mit dem Auto ist der Termin heute schon dran', () {
      expect(FahrzeitZeileTodo.abWann(todo(), jetzt), isNull);
    });

    test('ohne Adresse wird nichts versprochen', () {
      expect(FahrzeitZeileTodo.abWann(todo(adresse: null), jetzt), isNull);
    });
  });
}
