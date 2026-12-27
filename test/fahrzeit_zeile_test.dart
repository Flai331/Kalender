import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/travel_times.dart';
import 'package:kalender/services/travel_service.dart';
import 'package:kalender/week/fahrzeit_zeile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Im Blatt zum Termin soll stehen, was an An- und Abfahrt hängt —
/// und woher die Zahl kommt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  CalendarEvent termin({
    String id = 'e1',
    String quelle = 'app',
    String? uid,
    int? eigenVor,
    int? eigenNach,
    bool nurInfo = false,
  }) =>
      CalendarEvent(
        id: id,
        title: 'Zug nach Osnabrück',
        startTime: DateTime(2026, 12, 27, 17, 51),
        endTime: DateTime(2026, 12, 27, 18, 21),
        source: quelle,
        outlookEventId: uid,
        icsSourceId: quelle == 'ics' ? 'db' : null,
        travelBeforeOverride: eigenVor,
        travelAfterOverride: eigenNach,
        infoOnly: nurInfo,
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TravelService.resetForTesting();
  });

  test('ohne Zeiten steht da, dass keine da sind', () {
    final e = TravelService.resolve(termin());
    expect(FahrzeitZeile.text(e), 'Keine An-/Abfahrt');
  });

  test('die Vorgabe des Kalenders mit Namen', () async {
    await TravelService.setCalendarTimes(
        'db', const TravelTimes(before: 20, after: 15));
    final e = TravelService.resolve(termin(quelle: 'ics'));
    expect(FahrzeitZeile.text(e, kalenderName: 'Deutsche Bahn'),
        'Anfahrt 20 Min · Abfahrt 15 Min — Vorgabe: Deutsche Bahn');
  });

  test('ein eigener Wert am Termin sticht die Vorgabe', () async {
    await TravelService.setCalendarTimes(
        'app', const TravelTimes(before: 20, after: 20));
    final e = TravelService.resolve(termin(eigenVor: 35));
    expect(FahrzeitZeile.text(e),
        'Anfahrt 35 Min · Abfahrt 20 Min — fuer diesen Termin');
  });

  test('eine Einstellung fuer die ganze Serie', () async {
    await TravelService.setSeriesTimes(
        'ics:uid-75167', const TravelTimes(before: 10));
    final e = TravelService.resolve(termin(quelle: 'ics', uid: 'uid-75167'));
    expect(FahrzeitZeile.text(e, kalenderName: 'Deutsche Bahn'),
        'Anfahrt 10 Min — fuer die ganze Serie');
  });

  test('nur eine Seite steht auch nur einmal da', () async {
    await TravelService.setCalendarTimes(
        'app', const TravelTimes(after: 25));
    final e = TravelService.resolve(termin());
    expect(FahrzeitZeile.text(e), 'Abfahrt 25 Min — Vorgabe');
  });

  group('Losfahren und R\u00fcckkunft', () {
    test('ohne Fahrzeit steht nur der Zeitraum da', () {
      expect(FahrzeitZeile.zeitLabel(termin()), '17:51 \u2013 18:21');
    });

    test('mit Fahrzeit steht davor und dahinter eine Zeile', () async {
      await TravelService.setCalendarTimes(
          'app', const TravelTimes(before: 20, after: 20));
      final e = TravelService.resolve(termin());
      expect(
          FahrzeitZeile.zeitLabel(e),
          '\u{1F697} Losfahren: 17:31\n'
          '17:51 \u2013 18:21\n'
          '\u{1F3E0} R\u00fcckkunft: 18:41');
    });

    test('mit Datum, wie im Blatt zum importierten Termin', () async {
      await TravelService.setCalendarTimes(
          'app', const TravelTimes(before: 20));
      final e = TravelService.resolve(termin());
      expect(FahrzeitZeile.zeitLabel(e, mitDatum: true),
          '\u{1F697} Losfahren: 27.12 17:31\n27.12 17:51 \u2013 27.12 18:21');
    });

    test('ueber Mitternacht: 20 Minuten vor 00:10 ist 23:50', () async {
      await TravelService.setCalendarTimes(
          'app', const TravelTimes(before: 20));
      final nachts = CalendarEvent(
        id: 'n1',
        title: 'Nachtschicht',
        startTime: DateTime(2026, 12, 28, 0, 10),
        endTime: DateTime(2026, 12, 28, 6, 0),
      );
      final e = TravelService.resolve(nachts);
      expect(FahrzeitZeile.zeitLabel(e),
          '\u{1F697} Losfahren: 23:50\n00:10 \u2013 06:00');
    });
  });

  test('zu einem Termin zur Kenntnis faehrt man nicht hin', () async {
    await TravelService.setCalendarTimes(
        'app', const TravelTimes(before: 20, after: 20));
    final e = TravelService.resolve(termin(nurInfo: true));
    expect(FahrzeitZeile.text(e), 'Keine An-/Abfahrt');
  });
}
