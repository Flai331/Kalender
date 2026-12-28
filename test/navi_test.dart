import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/services/navi.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Vom Termin in die Navigation: der Knopf „Navigieren".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bahnhof = GeoPoint(52.525589, 13.369548);

  Gemerkt gemerkt(String adresse, GeoPoint nach) => (
        minuten: 23,
        quelle: Fahrtquelle.osm,
        stand: DateTime(2026, 12, 27, 14),
        von: const GeoPoint(52.0, 8.0),
        nach: nach,
        adresse: adresse,
        zurueck: null,
        stopps: '',
      );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting(zeiten: {});
    Navi.starter = null;
  });

  group('Der Link', () {
    test('mit Punkt führt Google Maps gleich los', () {
      final u = Navi.link(punkt: bahnhof, name: 'Hbf');
      expect(u.toString(), 'google.navigation:q=52.525589,13.369548');
    });

    test('ohne Punkt reicht die Adresse', () {
      final u = Navi.link(adresse: 'Große Straße 1, Osnabrück');
      expect(u.toString(),
          'google.navigation:q=Gro%C3%9Fe%20Stra%C3%9Fe%201%2C%20Osnabr%C3%BCck');
    });

    test('„Fragen" nimmt geo:, damit Android die App aussucht', () {
      final u = Navi.link(punkt: bahnhof, name: 'Hbf', art: NaviArt.fragen);
      expect(u.toString(),
          'geo:52.525589,13.369548?q=52.525589,13.369548(Hbf)');
    });

    test('„Fragen" ohne Punkt sucht die Adresse', () {
      final u = Navi.link(adresse: 'Hilter', art: NaviArt.fragen);
      expect(u.toString(), 'geo:0,0?q=Hilter');
    });

    test('ohne Ziel gibt es keinen Link', () {
      expect(Navi.link(adresse: '   '), isNull);
      expect(Navi.link(), isNull);
    });
  });

  group('Der gerechnete Punkt', () {
    test('geht vor, wenn er zu dieser Adresse gehört', () {
      Fahrtplaner.resetForTesting(
          zeiten: {'e1': gemerkt('Hilter', bahnhof)});
      expect(Navi.punkt('e1', 'Hilter'), bahnhof);
    });

    test('ein Punkt zu einer anderen Adresse zählt nicht', () {
      // Sonst führe die Navigation ans alte Ziel, nachdem der Ort
      // geändert wurde.
      Fahrtplaner.resetForTesting(
          zeiten: {'e1': gemerkt('Hilter', bahnhof)});
      expect(Navi.punkt('e1', 'Osnabrück'), isNull);
    });

    test('ohne gerechnete Fahrt gibt es keinen', () {
      expect(Navi.punkt('e1', 'Hilter'), isNull);
    });
  });

  group('Starten', () {
    test('nimmt die App, die der Einstellung entspricht', () async {
      await Navi.setArt(NaviArt.fragen);
      final versucht = <String>[];
      Navi.starter = (u) async {
        versucht.add(u.toString());
        return true;
      };
      expect(await Navi.starten(adresse: 'Hilter'), isTrue);
      expect(versucht, ['geo:0,0?q=Hilter']);
    });

    test('ohne Karten-App bleibt der Browser', () async {
      final versucht = <String>[];
      Navi.starter = (u) async {
        versucht.add(u.toString());
        return versucht.length > 1;
      };
      expect(await Navi.starten(adresse: 'Hilter'), isTrue);
      expect(versucht.last,
          'https://www.google.com/maps/dir/?api=1&destination=Hilter'
          '&travelmode=driving');
    });

    test('eine Ausnahme kippt nichts', () async {
      Navi.starter = (u) async => throw Exception('keine App');
      expect(await Navi.starten(adresse: 'Hilter'), isFalse);
    });

    test('ohne Ziel passiert nichts', () async {
      var gerufen = false;
      Navi.starter = (u) async {
        gerufen = true;
        return true;
      };
      expect(await Navi.starten(adresse: ''), isFalse);
      expect(gerufen, isFalse);
    });
  });
}
