import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/services/zielsuche.dart';

/// Der Weg vom eingefuegten Text zum Punkt auf der Karte.
///
/// Netz und Geocoder sind hier ausgetauscht: geprueft wird, **wer wann**
/// gefragt wird. Genau daran haengt, was das Geraet verlaesst — und ein
/// Kurzlink, der nicht aufgeht, soll einen Satz zeigen und nicht eine
/// PlatformException.
void main() {
  const lang = 'https://www.google.com/maps/place/Brandenburger+Tor/'
      '@52.5162746,13.3755154,17z/data=!3m1!4b1!4m6!3m5'
      '!8m2!3d52.5162746!4d13.3777041';

  setUp(() {
    Zielsuche.weiterleitung = null;
    Zielsuche.nachschlagen = null;
  });

  tearDown(() {
    Zielsuche.weiterleitung = null;
    Zielsuche.nachschlagen = null;
  });

  group('Ohne Netz und ohne Geocoder', () {
    test('Koordinaten im Text fragen niemanden', () async {
      var gefragt = false;
      Zielsuche.weiterleitung = (_) async {
        gefragt = true;
        return null;
      };
      Zielsuche.nachschlagen = (_) async {
        gefragt = true;
        return const GeoPoint(0, 0);
      };

      final ziel = await Zielsuche.suchen('52.5162746, 13.3777041');
      expect(ziel.punkt.latitude, closeTo(52.5162746, 1e-9));
      expect(gefragt, isFalse,
          reason: 'was schon dasteht, muss niemand nachschlagen');
    });

    test('ein langer Link ebenfalls nicht — samt Namen', () async {
      Zielsuche.weiterleitung = (_) async => fail('kein Netz noetig');
      Zielsuche.nachschlagen = (_) async => fail('kein Geocoder noetig');

      final ziel = await Zielsuche.suchen(lang);
      expect(ziel.punkt.longitude, closeTo(13.3777041, 1e-9));
      expect(ziel.name, 'Brandenburger Tor');
    });
  });

  group('Kurzlinks', () {
    test('werden aufgeloest und dann normal gelesen', () async {
      final gefragt = <Uri>[];
      Zielsuche.weiterleitung = (uri) async {
        gefragt.add(uri);
        return lang;
      };

      final ziel = await Zielsuche.suchen('https://maps.app.goo.gl/abc');
      expect(gefragt.single.host, 'maps.app.goo.gl');
      expect(ziel.punkt.latitude, closeTo(52.5162746, 1e-9));
      expect(ziel.name, 'Brandenburger Tor');
    });

    test('auch ueber zwei Sprunge', () async {
      var n = 0;
      Zielsuche.weiterleitung = (uri) async =>
          ++n == 1 ? 'https://goo.gl/maps/zweiter' : lang;

      final ziel = await Zielsuche.suchen('https://maps.app.goo.gl/abc');
      expect(n, 2);
      expect(ziel.punkt.latitude, closeTo(52.5162746, 1e-9));
    });

    test('eine Schleife endet mit einem Satz, nicht mit einem Haenger',
        () async {
      Zielsuche.weiterleitung = (_) async => 'https://maps.app.goo.gl/immer';
      await expectLater(
        Zielsuche.suchen('https://maps.app.goo.gl/abc'),
        throwsA(isA<GeoFehler>().having(
            (e) => e.nachricht, 'Text', contains('im Kreis'))),
      );
    });

    test('fuehrt der Link ins Leere, sagt die App wohin stattdessen',
        () async {
      Zielsuche.weiterleitung = (_) async => 'https://example.com/weg';
      await expectLater(
        Zielsuche.suchen('https://maps.app.goo.gl/abc'),
        throwsA(isA<GeoFehler>()),
      );
    });

    test('antwortet gar nichts, kommt ein lesbarer Fehler', () async {
      Zielsuche.weiterleitung = (_) async => null;
      await expectLater(
        Zielsuche.suchen('https://maps.app.goo.gl/abc'),
        throwsA(isA<GeoFehler>()),
      );
    });
  });

  group('Adressen', () {
    test('gehen an den Geocoder des Geraets', () async {
      final gefragt = <String>[];
      Zielsuche.nachschlagen = (adresse) async {
        gefragt.add(adresse);
        return const GeoPoint(52.0, 13.0);
      };

      final ziel = await Zielsuche.suchen('Hauptstraße 5, 12345 Musterstadt');
      expect(gefragt.single, 'Hauptstraße 5, 12345 Musterstadt');
      expect(ziel.punkt.latitude, 52.0);
      expect(ziel.name, 'Hauptstraße 5, 12345 Musterstadt');
    });

    test('ein Link ohne Koordinaten faellt auf den Geocoder zurueck',
        () async {
      Zielsuche.nachschlagen = (adresse) async {
        expect(adresse, 'Brandenburger Tor, Berlin');
        return const GeoPoint(52.5, 13.4);
      };

      final ziel = await Zielsuche.suchen('https://www.google.com/maps/dir/'
          '?api=1&destination=Brandenburger+Tor,+Berlin');
      expect(ziel.punkt.latitude, 52.5);
    });

    test('leerer Text wirft, statt den Geocoder zu beschaeftigen', () async {
      Zielsuche.nachschlagen = (_) async => fail('nichts nachzuschlagen');
      await expectLater(Zielsuche.suchen('   '), throwsA(isA<GeoFehler>()));
    });
  });

  group('Wenn nichts geht', () {
    test('suchenOderNull schluckt den Fehler', () async {
      Zielsuche.nachschlagen = (_) async => throw const GeoFehler('nein');
      expect(await Zielsuche.suchenOderNull('Irgendwo 1'), isNull);
      expect(await Zielsuche.suchenOderNull(''), isNull);
    });
  });

  group('Weiterleitung steckt in der Seite', () {
    test('die lange Adresse wird aus dem HTML gefischt', () {
      const html = '<html><head><meta http-equiv="refresh" '
          'content="0;url=https://www.google.com/maps/place/Tor/'
          '@52.5,13.4,17z"></head></html>';
      expect(Zielsuche.ausSeite(html),
          'https://www.google.com/maps/place/Tor/@52.5,13.4,17z');
    });

    test('kaufmaennisches Und wird zurueckuebersetzt', () {
      const html = '<a href="https://www.google.com/maps/search/'
          '?api=1&amp;query=52.5,13.4">hier</a>';
      expect(Zielsuche.ausSeite(html), contains('?api=1&query=52.5,13.4'));
    });

    test('eine Seite ohne Maps-Adresse ergibt null', () {
      expect(Zielsuche.ausSeite('<html>nichts hier</html>'), isNull);
    });
  });
}
