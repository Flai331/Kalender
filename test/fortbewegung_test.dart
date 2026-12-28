import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/fortbewegung.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/services/travel_service.dart';
import 'package:kalender/week/fahrzeit_zeile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Womit gerechnet wird: Auto, zu Fuß oder mit dem Rad.
///
/// Die Bahn fehlt mit Absicht — sie ließe sich nur mit einem eigenen
/// Google-Schlüssel rechnen, und eine erfundene Bahnzeit sieht aus wie
/// eine Auskunft.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const hier = GeoPoint(52.0, 8.0);
  const dort = GeoPoint(52.05, 8.0);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting();
    TravelService.resetForTesting();
    FahrtService.googleWeg = null;
    FahrtService.osmWeg = null;
    FahrtService.schluesselFuerTest(null);
  });

  group('Was die Mittel unterscheiden', () {
    test('die Bahn gibt es nicht', () {
      expect(Fortbewegung.values.map((m) => m.name),
          ['auto', 'fuss', 'rad']);
    });

    test('nur das Auto kennt den Verkehr', () {
      expect(Fortbewegung.auto.kenntVerkehr, isTrue);
      expect(Fortbewegung.fuss.kenntVerkehr, isFalse);
      expect(Fortbewegung.rad.kenntVerkehr, isFalse);
    });

    test('zu Fuß und mit dem Rad ist das Tempo fest', () {
      // Zwanzig Kilometer zu Fuß gehen nicht schneller als zwei.
      expect(FahrtService.tempoBei(2, Fortbewegung.fuss), 4.8);
      expect(FahrtService.tempoBei(40, Fortbewegung.fuss), 4.8);
      expect(FahrtService.tempoBei(2, Fortbewegung.rad), 15.0);
      expect(FahrtService.tempoBei(2) < FahrtService.tempoBei(40), isTrue,
          reason: 'beim Auto wächst es mit der Entfernung');
    });

    test('zu Fuß dauert es länger als mit dem Rad, und das als mit dem Auto',
        () {
      final fuss = FahrtService.geschaetzteMinuten(5, Fortbewegung.fuss);
      final rad = FahrtService.geschaetzteMinuten(5, Fortbewegung.rad);
      final auto = FahrtService.geschaetzteMinuten(5, Fortbewegung.auto);
      expect(fuss, greaterThan(rad));
      expect(rad, greaterThan(auto));
    });

    test('ein unbekannter Name wird zum Auto', () {
      expect(Fortbewegung.aus(null), Fortbewegung.auto);
      expect(Fortbewegung.aus('bahn'), Fortbewegung.auto);
      expect(Fortbewegung.aus('rad'), Fortbewegung.rad);
    });
  });

  group('Vorgabe und Ausnahme', () {
    test('ohne alles ist es das Auto', () {
      expect(Fahrtplaner.mittel, Fortbewegung.auto);
      expect(Fahrtplaner.mittelFuer('e1'), Fortbewegung.auto);
      expect(Fahrtplaner.mittelAm('e1'), isNull);
    });

    test('am Termin sticht es die Vorgabe', () async {
      await Fahrtplaner.setMittel(Fortbewegung.rad);
      await Fahrtplaner.setMittelAm('e1', Fortbewegung.fuss);
      expect(Fahrtplaner.mittelFuer('e1'), Fortbewegung.fuss);
      expect(Fahrtplaner.mittelFuer('e2'), Fortbewegung.rad);
    });

    test('zurück auf Vorgabe', () async {
      await Fahrtplaner.setMittelAm('e1', Fortbewegung.fuss);
      await Fahrtplaner.setMittelAm('e1', null);
      expect(Fahrtplaner.mittelAm('e1'), isNull);
    });

    test('der Dienst bekommt das Mittel zu sehen', () async {
      FahrtService.schluesselFuerTest('geheim');
      Fortbewegung? gesehen;
      FahrtService.googleWeg = (von, nach, ab, key, mittel, zwischen) async {
        gesehen = mittel;
        return (minuten: 9, quelle: Fahrtquelle.google, km: 2.0,
            stand: DateTime(2026));
      };
      await FahrtService.rechnen(
          von: hier, nach: dort, mittel: Fortbewegung.rad);
      expect(gesehen, Fortbewegung.rad);
    });
  });

  group('Umstellen wirft das Gemerkte weg', () {
    Gemerkt gemerkt() => (
          minuten: 23,
          quelle: Fahrtquelle.osm,
          stand: DateTime(2026, 12, 27, 14),
          von: hier,
          nach: dort,
          adresse: 'Hilter',
          zurueck: null,
          stopps: '',
        );

    test('die Vorgabe nimmt alles mit, was ihr folgt', () async {
      Fahrtplaner.resetForTesting(
          zeiten: {'e1': gemerkt(), 'e2': gemerkt()},
          mittelJe: {'e2': Fortbewegung.fuss});
      await Fahrtplaner.setMittel(Fortbewegung.rad);
      expect(Fahrtplaner.fuer('e1'), isNull);
      expect(Fahrtplaner.fuer('e2'), isNotNull,
          reason: 'der hat sein eigenes Mittel, ihn geht das nichts an');
    });

    test('am Termin nur diesen einen', () async {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gemerkt(), 'e2': gemerkt()});
      await Fahrtplaner.setMittelAm('e1', Fortbewegung.fuss);
      expect(Fahrtplaner.fuer('e1'), isNull);
      expect(Fahrtplaner.fuer('e2'), isNotNull);
    });
  });

  group('Was im Blatt steht', () {
    CalendarEvent termin(DateTime start) => CalendarEvent(
          id: 'e1',
          title: 'Eishalle',
          address: 'Eishalle Osnabrück',
          startTime: start,
          endTime: start.add(const Duration(hours: 2)),
        );

    test('ein Termin übermorgen sagt, ab wann gerechnet wird', () {
      final jetzt = DateTime(2026, 12, 27, 20, 29);
      final e = TravelService.resolve(termin(DateTime(2026, 12, 29, 17)));
      expect(FahrzeitZeile.text(e, jetzt: jetzt),
          'Wird ab 28.12 17:00 gerechnet (Auto)');
    });

    test('innerhalb der 24 Stunden kein Versprechen mehr', () {
      final jetzt = DateTime(2026, 12, 28, 18, 0);
      final e = TravelService.resolve(termin(DateTime(2026, 12, 29, 17)));
      expect(FahrzeitZeile.text(e, jetzt: jetzt), 'Keine An-/Abfahrt');
    });

    test('ohne Ort kein Versprechen', () {
      final jetzt = DateTime(2026, 12, 27, 20, 29);
      final ohne = CalendarEvent(
        id: 'e2',
        title: 'Schlittschuh fahren',
        startTime: DateTime(2026, 12, 29, 17),
        endTime: DateTime(2026, 12, 29, 19),
      );
      expect(FahrzeitZeile.text(TravelService.resolve(ohne), jetzt: jetzt),
          'Keine An-/Abfahrt');
    });

    test('das Mittel steht bei der Herkunft', () async {
      await Fahrtplaner.setMittelAm('e1', Fortbewegung.rad);
      Fahrtplaner.resetForTesting(
          zeiten: {
            'e1': (
              minuten: 23,
              quelle: Fahrtquelle.osm,
              stand: DateTime(2026, 12, 27, 14),
              von: hier,
              nach: dort,
              adresse: 'Eishalle Osnabrück',
              zurueck: null,
              stopps: '',
            )
          },
          mittelJe: {'e1': Fortbewegung.rad});
      final e = TravelService.resolve(termin(DateTime(2026, 12, 27, 18)));
      expect(FahrzeitZeile.herkunft(e),
          'gerechnet (Fahrrad), mit 5 Min Puffer');
    });
  });
}
