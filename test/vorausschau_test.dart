import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/fortbewegung.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Wie früh die App eine Fahrzeit rechnet — je nachdem, womit man fährt.
///
/// Mit dem Auto fährt man von zu Hause los, da stimmt die Zahl von gestern
/// Abend noch. Mit dem Rad nicht: wer sich erst mit dem Auto in die Nähe
/// fahren lässt, stünde sonst viel zu früh mit dem Rad vor der Tür.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2026, 12, 28, 14);
  const hier = GeoPoint(52.0, 8.0);
  const dort = GeoPoint(52.2, 8.1);

  CalendarEvent termin(String id, {required int inStd}) => CalendarEvent(
        id: id,
        title: 'Training',
        address: 'Eishalle',
        startTime: jetzt.add(Duration(hours: inStd)),
        endTime: jetzt.add(Duration(hours: inStd + 1)),
      );

  List<String> offen(List<CalendarEvent> events) =>
      Fahrtplaner.kandidaten(events: events, todos: const [], now: jetzt)
          .map((f) => f.id)
          .toList();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting();
  });

  group('Was voreingestellt ist', () {
    test('Auto schaut einen Tag voraus', () {
      expect(Fahrtplaner.sichtStunden(Fortbewegung.auto), 24);
    });

    test('Rad und Fuß nur drei Stunden', () {
      expect(Fahrtplaner.sichtStunden(Fortbewegung.rad), 3);
      expect(Fahrtplaner.sichtStunden(Fortbewegung.fuss), 3);
    });
  });

  group('Wer drankommt', () {
    test('mit dem Auto auch der Termin in zehn Stunden', () {
      expect(offen([termin('e1', inStd: 10)]), ['e1']);
    });

    test('mit dem Auto nicht der übernächste Tag', () {
      expect(offen([termin('e1', inStd: 30)]), isEmpty);
    });

    test('mit dem Rad erst drei Stunden vorher', () {
      Fahrtplaner.resetForTesting(mittel: Fortbewegung.rad);
      expect(offen([termin('e1', inStd: 10)]), isEmpty,
          reason: 'bis dahin steht man vielleicht ganz woanders');
      expect(offen([termin('e2', inStd: 2)]), ['e2']);
    });

    test('das Mittel am einzelnen Termin entscheidet', () {
      Fahrtplaner.resetForTesting(
          mittel: Fortbewegung.auto,
          mittelJe: {'rad': Fortbewegung.rad});
      final liste = offen([
        termin('auto', inStd: 10),
        termin('rad', inStd: 10),
      ]);
      expect(liste, ['auto']);
    });
  });

  group('Selbst eingestellt', () {
    test('mehr Stunden holen den Termin wieder herein', () async {
      Fahrtplaner.resetForTesting(mittel: Fortbewegung.rad);
      await Fahrtplaner.setSicht(Fortbewegung.rad, 12);
      expect(offen([termin('e1', inStd: 10)]), ['e1']);
    });

    test('die Vorgabe wieder zu wählen räumt den Eintrag weg', () async {
      await Fahrtplaner.setSicht(Fortbewegung.rad, 12);
      await Fahrtplaner.setSicht(Fortbewegung.rad, 3);
      expect(Fahrtplaner.sichtStunden(Fortbewegung.rad), 3);
      await Fahrtplaner.load();
      expect(Fahrtplaner.sichtStunden(Fortbewegung.rad), 3);
    });

    test('das Eingestellte übersteht einen Neustart', () async {
      await Fahrtplaner.setSicht(Fortbewegung.fuss, 6);
      await Fahrtplaner.load();
      expect(Fahrtplaner.sichtStunden(Fortbewegung.fuss), 6);
      expect(Fahrtplaner.sichtStunden(Fortbewegung.rad), 3,
          reason: 'jedes Mittel für sich');
    });
  });

  test('eine lange Fahrt wird früher gerechnet', () {
    // Vier Stunden mit dem Rad: dreieinhalb Stunden vorher zu rechnen
    // kaeme zu spaet - dann muesste man laengst unterwegs sein.
    Fahrtplaner.resetForTesting(mittel: Fortbewegung.rad, zeiten: {
      'e1': (
        minuten: 240,
        quelle: Fahrtquelle.osm,
        stand: jetzt.subtract(const Duration(days: 2)),
        von: hier,
        nach: dort,
        adresse: 'Eishalle',
        zurueck: null,
        stopps: '',
      )
    });
    expect(Fahrtplaner.sichtFuer('e1'), const Duration(minutes: 305),
        reason: '240 Fahrt + 5 Puffer + eine Stunde Luft');
    expect(offen([termin('e1', inStd: 5)]), ['e1']);
  });
}
