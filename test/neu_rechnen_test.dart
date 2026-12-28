import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Die gerechnete Fahrzeit von Hand auffrischen.
///
/// Sie erneuert sich sonst erst, wenn sie zu alt ist oder man woanders
/// steht — wer gleich wissen will, wie lange es jetzt dauert, drückt
/// „Neu rechnen".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2026, 12, 27, 14, 0);
  const hier = GeoPoint(52.0, 8.0);
  const dort = GeoPoint(52.2799, 8.0472);

  CalendarEvent termin(String id, {String adresse = 'Hilter', int inStd = 3}) =>
      CalendarEvent(
        id: id,
        title: 'Zug',
        address: adresse,
        startTime: jetzt.add(Duration(hours: inStd)),
        endTime: jetzt.add(Duration(hours: inStd + 1)),
      );

  Gemerkt alt(String adresse) => (
        minuten: 99,
        quelle: Fahrtquelle.gerechnet,
        stand: jetzt.subtract(const Duration(minutes: 1)),
        von: hier,
        nach: dort,
        adresse: adresse,
        zurueck: null,
        stopps: '',
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({'fahrzeit_automatisch': true});
    Fahrtplaner.resetForTesting(zeiten: {}, orte: {});
    Fahrtplaner.standortWeg = () async => hier;
    Fahrtplaner.zielWeg = (adresse) async => (punkt: dort, name: adresse);
    Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async =>
        (minuten: 23, quelle: Fahrtquelle.osm, km: 12.0, stand: jetzt);
  });

  tearDown(() {
    Fahrtplaner.standortWeg = null;
    Fahrtplaner.zielWeg = null;
    Fahrtplaner.rechnenWeg = null;
  });

  test('rechnet eine frische Zahl, obwohl die alte noch gälte', () async {
    Fahrtplaner.resetForTesting(zeiten: {'e1': alt('Hilter')}, orte: {});
    Fahrtplaner.standortWeg = () async => hier;
    Fahrtplaner.zielWeg = (adresse) async => (punkt: dort, name: adresse);
    Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async =>
        (minuten: 23, quelle: Fahrtquelle.osm, km: 12.0, stand: jetzt);

    final g = await Fahrtplaner.neuRechnen(event: termin('e1'), jetzt: jetzt);
    expect(g?.minuten, 23, reason: 'die 99 von eben war noch keine Minute alt');
  });

  test('lässt das Gemerkte der anderen Termine stehen', () async {
    // Der grosse Durchgang räumt auf, was nicht mehr dasteht — beim
    // einzelnen Termin wäre das ein Kahlschlag.
    Fahrtplaner.resetForTesting(
        zeiten: {'e1': alt('Hilter'), 'e2': alt('Osnabrück')}, orte: {});
    Fahrtplaner.standortWeg = () async => hier;
    Fahrtplaner.zielWeg = (adresse) async => (punkt: dort, name: adresse);
    Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async =>
        (minuten: 23, quelle: Fahrtquelle.osm, km: 12.0, stand: jetzt);

    await Fahrtplaner.neuRechnen(event: termin('e1'), jetzt: jetzt);
    expect(Fahrtplaner.fuer('e2')?.minuten, 99,
        reason: 'der andere Termin geht das nichts an');
  });

  test('ohne Adresse kommt nichts heraus', () async {
    final g = await Fahrtplaner.neuRechnen(
        event: termin('e1', adresse: ''), jetzt: jetzt);
    expect(g, isNull);
  });

  test('auf Verlangen auch ein Termin weit voraus', () async {
    // Von selbst rechnet die App nur 24 Stunden voraus. Wer drückt, will
    // die Zahl aber jetzt — auch für übermorgen.
    final g = await Fahrtplaner.neuRechnen(
        event: termin('e1', inStd: 48), jetzt: jetzt);
    expect(g?.minuten, 23);
  });

  test('von selbst bleibt es bei 24 Stunden', () async {
    final weit = Fahrtplaner.kandidaten(
        events: [termin('e1', inStd: 48)], todos: const [], now: jetzt);
    expect(weit, isEmpty,
        reason: 'die Verkehrslage von heute hilft da nicht');
  });

  test('vergessenFuer nimmt genau eine Kennung weg', () async {
    Fahrtplaner.resetForTesting(
        zeiten: {'e1': alt('Hilter'), 'e2': alt('Osnabrück')}, orte: {});
    await Fahrtplaner.vergessenFuer('e1');
    expect(Fahrtplaner.fuer('e1'), isNull);
    expect(Fahrtplaner.fuer('e2'), isNotNull);
  });
}
