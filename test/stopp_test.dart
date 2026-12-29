import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/fortbewegung.dart';
import 'package:kalender/models/stopp.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/services/navi.dart';
import 'package:kalender/services/stopp_service.dart';
import 'package:kalender/services/travel_service.dart';
import 'package:kalender/week/weg_zeile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Zwischenstopps: unterwegs jemanden abholen, tanken, einkaufen.
///
/// Ein Stopp kostet zweierlei — den Umweg (den rechnet die Route) und die
/// Zeit, die man dort steht. Beides muss im Losfahr-Wecker landen, sonst
/// steht man zu spät los.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const hier = GeoPoint(52.0, 8.0);
  const dort = GeoPoint(52.1, 8.0);
  final jetzt = DateTime(2026, 12, 28, 14);

  Stopp stopp(String id,
          {StoppWeg weg = StoppWeg.hin,
          int minuten = 0,
          double? lat,
          double? lon}) =>
      Stopp(
        id: id,
        name: id,
        adresse: '$id-Straße 1',
        minuten: minuten,
        weg: weg,
        lat: lat,
        lon: lon,
      );

  Gemerkt gemerkt(int minuten, {int? zurueck, String stopps = ''}) => (
        minuten: minuten,
        quelle: Fahrtquelle.osm,
        stand: jetzt,
        von: hier,
        nach: dort,
        adresse: 'Eishalle',
        zurueck: zurueck,
        stopps: stopps,
      );

  CalendarEvent termin() => CalendarEvent(
        id: 'e1',
        title: 'Training',
        address: 'Eishalle',
        startTime: jetzt.add(const Duration(hours: 3)),
        endTime: jetzt.add(const Duration(hours: 5)),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting();
    StoppService.resetForTesting();
    TravelService.resetForTesting();
  });

  group('Auf welchem Weg ein Stopp liegt', () {
    final alle = [
      stopp('tanken'),
      stopp('oma', weg: StoppWeg.beide),
      stopp('einkauf', weg: StoppWeg.zurueck),
    ];

    test('der Hinweg hat seine, der Rückweg seine', () {
      expect(Stopp.aufWeg(alle, hin: true).map((s) => s.id),
          ['tanken', 'oma']);
      expect(Stopp.aufWeg(alle, hin: false).map((s) => s.id),
          ['einkauf', 'oma'],
          reason: 'zurück andersherum: zuletzt angefahren, zuerst zurück');
    });

    test('der Aufenthalt zählt je Weg', () {
      final mitZeit = [
        stopp('tanken', minuten: 5),
        stopp('oma', weg: StoppWeg.beide, minuten: 20),
        stopp('einkauf', weg: StoppWeg.zurueck, minuten: 30),
      ];
      expect(Stopp.aufenthalt(mitZeit, hin: true), 25);
      expect(Stopp.aufenthalt(mitZeit, hin: false), 50);
    });
  });

  group('Was in der Fahrzeit landet', () {
    test('der Aufenthalt kommt obendrauf, hin wie zurück', () async {
      StoppService.resetForTesting(stopps: {
        'e1': [
          stopp('tanken', minuten: 5),
          stopp('einkauf', weg: StoppWeg.zurueck, minuten: 30),
        ]
      });
      Fahrtplaner.resetForTesting(zeiten: {'e1': gemerkt(23, zurueck: 40)});

      // 23 Route + 5 Puffer + 5 Aufenthalt
      expect(Fahrtplaner.minutenFuer('e1'), 33);
      // 40 Route + 5 Puffer + 30 Aufenthalt
      expect(Fahrtplaner.minutenZurueckFuer('e1'), 75);

      final e = TravelService.resolve(termin());
      expect(e.travelMinutesBefore, 33);
      expect(e.travelMinutesAfter, 75,
          reason: 'der Rückweg ist ein anderer, also eine andere Zahl');
    });

    test('ohne eigenen Rückweg gilt dieselbe Zahl', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gemerkt(23)});
      expect(Fahrtplaner.minutenFuer('e1'), 28);
      expect(Fahrtplaner.minutenZurueckFuer('e1'), 28);
    });

    test('ein Aufenthalt wirkt sofort, ohne neu zu rechnen', () async {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gemerkt(23)});
      expect(Fahrtplaner.minutenFuer('e1'), 28);
      await StoppService.setzen('e1', [stopp('oma', minuten: 15)]);
      expect(Fahrtplaner.minutenFuer('e1'), 43,
          reason: 'die Route ist dieselbe, nur steht man jetzt 15 Minuten');
    });
  });

  group('Wann neu gerechnet werden muss', () {
    test('ein neuer Stopp macht die gemerkte Zahl ungültig', () async {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gemerkt(23)});
      final fahrt = (id: 'e1', adresse: 'Eishalle', start: jetzt, ende: jetzt);
      expect(
          Fahrtplaner.giltNoch(Fahrtplaner.fuer('e1'),
              fahrt: fahrt, standort: hier, now: jetzt),
          isTrue);

      await StoppService.setzen('e1', [stopp('tanken')]);
      expect(
          Fahrtplaner.giltNoch(Fahrtplaner.fuer('e1'),
              fahrt: fahrt, standort: hier, now: jetzt),
          isFalse,
          reason: 'der Weg ist ein anderer geworden');
    });

    test('der Aufenthalt allein macht sie nicht ungültig', () async {
      await StoppService.setzen('e1', [stopp('tanken')]);
      final stand = Fahrtplaner.stoppStand('e1');
      Fahrtplaner.resetForTesting(
          zeiten: {'e1': gemerkt(23, stopps: stand)});
      await StoppService.setzen('e1', [stopp('tanken', minuten: 20)]);
      expect(
          Fahrtplaner.giltNoch(Fahrtplaner.fuer('e1'),
              fahrt: (id: 'e1', adresse: 'Eishalle', start: jetzt, ende: jetzt),
              standort: hier,
              now: jetzt),
          isTrue,
          reason: 'dieselbe Strecke — nur steht man dort länger');
    });

    test('ein zweiter Weg nur, wenn er ein anderer ist', () {
      expect(
          Fahrtplaner.andererRueckweg([stopp('oma', weg: StoppWeg.beide)]),
          isFalse,
          reason: 'dieselbe Strecke andersherum');
      expect(Fahrtplaner.andererRueckweg([stopp('tanken')]), isTrue);
      expect(Fahrtplaner.andererRueckweg(const []), isFalse);
    });
  });

  group('Die Route über die Stopps', () {
    test('die Schätzung rechnet Stück für Stück', () {
      // Ein Umweg ist laenger als die Luftlinie - genau das soll die
      // Schaetzung sehen.
      const umweg = GeoPoint(52.0, 8.3);
      final direkt = FahrtService.geschaetzt(hier, dort);
      final ueber = FahrtService.geschaetzt(
          hier, dort, Fortbewegung.auto, const [umweg]);
      expect(ueber.minuten, greaterThan(direkt.minuten));
      expect(ueber.km, greaterThan(direkt.km!));
    });

    test('der Dienst bekommt die Stopps zu sehen', () async {
      List<GeoPoint>? gesehen;
      FahrtService.osmWeg = (von, nach, mittel, zwischen) async {
        gesehen = zwischen;
        return (
          minuten: 30,
          quelle: Fahrtquelle.osm,
          km: 10.0,
          stand: jetzt
        );
      };
      addTearDown(() => FahrtService.osmWeg = null);
      const halt = GeoPoint(52.05, 8.1);
      await FahrtService.rechnen(von: hier, nach: dort, zwischen: [halt]);
      expect(gesehen, [halt]);
    });
  });

  group('Navigieren über die Stopps', () {
    test('mit Stopps führt der Weg über die Karte', () {
      final uri = Navi.netz(
        adresse: 'Eishalle',
        punkt: dort,
        zwischen: [
          (punkt: const GeoPoint(52.05, 8.1), adresse: 'Tankstelle'),
          (punkt: null, adresse: 'Hauptstraße 1'),
        ],
      );
      expect(uri.queryParameters['waypoints'],
          '52.050000,8.100000|Hauptstraße 1');
      expect(uri.queryParameters['destination'], '52.1,8.0');
      expect(uri.queryParameters['travelmode'], 'driving');
    });

    test('das Mittel geht mit', () {
      final uri = Navi.netz(
          adresse: 'Eishalle', punkt: dort, mittel: Fortbewegung.rad);
      expect(uri.queryParameters['travelmode'], 'bicycling');
    });

    test('ohne Stopps bleibt es beim direkten Start', () async {
      Uri? gerufen;
      Navi.starter = (u) async {
        gerufen = u;
        return true;
      };
      addTearDown(() => Navi.starter = null);
      await Navi.starten(adresse: 'Eishalle', punkt: dort);
      expect(gerufen?.scheme, 'google.navigation');
    });

    test('mit Stopps geht es gleich auf die Karte', () async {
      Uri? gerufen;
      Navi.starter = (u) async {
        gerufen = u;
        return true;
      };
      addTearDown(() => Navi.starter = null);
      await Navi.starten(
          adresse: 'Eishalle',
          punkt: dort,
          zwischen: [(punkt: null, adresse: 'Tankstelle')]);
      expect(gerufen?.host, 'www.google.com');
      expect(gerufen?.queryParameters['waypoints'], 'Tankstelle');
    });
  });

  group('Was im Blatt steht', () {
    test('ohne Stopps steht dort nichts', () {
      expect(WegZeile.text(const []), '');
    });

    test('der Hinweg mit Aufenthalt', () {
      expect(
          WegZeile.text([
            stopp('Tanken'),
            stopp('Oma', minuten: 20),
          ]),
          'Über Tanken · Oma (20 Min)');
    });

    test('der Rückweg steht in einer eigenen Zeile', () {
      final text = WegZeile.text([
        stopp('Tanken'),
        stopp('Lidl', weg: StoppWeg.zurueck, minuten: 15),
      ]);
      expect(text, 'Über Tanken\nZurück über Lidl (15 Min)');
    });

    test('wer auf beiden Wegen liegt, steht auch zweimal da', () {
      final text = WegZeile.text([stopp('Oma', weg: StoppWeg.beide)]);
      expect(text, 'Über Oma\nZurück über Oma');
    });
  });

  group('Gespeichert und wiedergelesen', () {
    test('ein Stopp übersteht das Speichern', () async {
      await StoppService.setzen('e1', [
        stopp('oma', weg: StoppWeg.beide, minuten: 20, lat: 52.3, lon: 8.1)
      ]);
      await StoppService.load();
      final s = StoppService.fuer('e1').single;
      expect(s.name, 'oma');
      expect(s.weg, StoppWeg.beide);
      expect(s.minuten, 20);
      expect(s.punkt?.latitude, 52.3);
    });

    test('eine leere Liste wird nicht behalten', () async {
      await StoppService.setzen('e1', [stopp('oma')]);
      await StoppService.setzen('e1', []);
      await StoppService.load();
      expect(StoppService.fuer('e1'), isEmpty);
      expect(StoppService.leer, isTrue);
    });

    test('Unlesbares wirft die App nicht um', () async {
      SharedPreferences.setMockInitialValues(
          {StoppService.prefStopps: 'kein JSON'});
      await StoppService.load();
      expect(StoppService.fuer('e1'), isEmpty);
    });
  });
}
