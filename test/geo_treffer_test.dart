import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/geo_service.dart';

/// Was unter einer Adresse gefunden wird — und was, wenn ein Ladenname
/// davorsteht.
///
/// Der Geocoder sucht nach dem ganzen Satz, den man ihm gibt. „Meller
/// Kebap Haus, Kampstraße 13, 49324 Melle" kennt er nicht, also nimmt er,
/// was am ähnlichsten klingt — einmal war das eine Arztpraxis in
/// Osnabrück.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const melle = GeoPoint(52.2036, 8.3395);
  const osna = GeoPoint(52.2799, 8.0472);

  setUp(GeoService.resetForTesting);
  tearDown(GeoService.resetForTesting);

  group('Die Suche', () {
    test('fragt zuerst ohne den Ladennamen', () async {
      final gefragt = <String>[];
      GeoService.suchenWeg = (text) async {
        gefragt.add(text);
        return [melle];
      };
      final punkt = await GeoService.lookupAddress(
          'Meller Kebap Haus, Kampstraße 13, 49324 Melle');
      expect(gefragt, ['Kampstraße 13, 49324 Melle']);
      expect(punkt.latitude, melle.latitude);
    });

    test('nimmt den ganzen Satz, wenn die Adresse nichts bringt', () async {
      final gefragt = <String>[];
      GeoService.suchenWeg = (text) async {
        gefragt.add(text);
        return text.startsWith('Meller') ? [melle] : const [];
      };
      await GeoService.lookupAddress(
          'Meller Kebap Haus, Kampstraße 13, 49324 Melle');
      expect(gefragt, [
        'Kampstraße 13, 49324 Melle',
        'Meller Kebap Haus, Kampstraße 13, 49324 Melle',
      ]);
    });

    test('eine getippte Adresse geht unverändert durch', () async {
      final gefragt = <String>[];
      GeoService.suchenWeg = (text) async {
        gefragt.add(text);
        return [melle];
      };
      await GeoService.lookupAddress('Kampstraße 13, 49324 Melle');
      expect(gefragt, ['Kampstraße 13, 49324 Melle']);
    });

    test('ohne Treffer kommt ein lesbarer Satz', () async {
      GeoService.suchenWeg = (_) async => const [];
      expect(
          () => GeoService.lookupAddress('Nirgendwo 1'),
          throwsA(isA<GeoFehler>().having(
              (e) => e.nachricht, 'Satz', contains('nichts gefunden'))));
    });

    test('alle Treffer stehen zur Wahl', () async {
      GeoService.suchenWeg = (_) async => [melle, osna];
      expect(await GeoService.punkteZu('Melle'), [melle, osna]);
    });
  });

  group('Was dort steht', () {
    test('wird nur einmal nachgeschlagen', () async {
      var mal = 0;
      GeoService.beschreibenWeg = (p) async {
        mal++;
        return 'Kampstraße 13, 49324 Melle';
      };
      expect(await GeoService.beschreibung(melle),
          'Kampstraße 13, 49324 Melle');
      expect(await GeoService.beschreibung(melle),
          'Kampstraße 13, 49324 Melle');
      expect(mal, 1, reason: 'jede Zeile beim Zeichnen zu fragen wäre teuer');
    });

    test('ein Fehler gibt nur nichts zurück', () async {
      GeoService.beschreibenWeg = (_) async => throw Exception('kein Netz');
      expect(await GeoService.beschreibung(melle), isNull);
    });
  });
}
