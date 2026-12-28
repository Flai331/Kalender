import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/geo_service.dart';

/// Die Kette Google → OSRM → gerechnet.
///
/// Der Punkt dieser Tests ist nicht, ob ein Dienst die richtige Zahl
/// liefert — das kann hier niemand wissen. Geprueft wird, **wer gefragt
/// wird** und was passiert, wenn keiner antwortet: dann muss trotzdem eine
/// Zahl herauskommen, und sie muss sich als geschaetzt zu erkennen geben.
void main() {
  const hier = GeoPoint(52.5200, 13.4050);
  const dort = GeoPoint(53.5511, 9.9937);

  Fahrzeit fertig(int minuten, Fahrtquelle quelle) =>
      (minuten: minuten, quelle: quelle, km: null, stand: DateTime(2026));

  setUp(() {
    FahrtService.googleWeg = null;
    FahrtService.osmWeg = null;
    FahrtService.schluesselFuerTest(null);
  });

  tearDown(() {
    FahrtService.googleWeg = null;
    FahrtService.osmWeg = null;
    FahrtService.schluesselFuerTest(null);
  });

  group('Wer gefragt wird', () {
    test('ohne Schluessel wird Google gar nicht erst behelligt', () async {
      FahrtService.googleWeg = (_, __, ___, ____, _____, ______) async =>
          fail('ohne Schluessel darf da nichts hingehen');
      FahrtService.osmWeg =
          (_, __, ___, ____) async => fertig(42, Fahrtquelle.osm);

      final f = await FahrtService.rechnen(von: hier, nach: dort);
      expect(f.quelle, Fahrtquelle.osm);
      expect(f.minuten, 42);
    });

    test('mit Schluessel gewinnt Google — nur der kennt den Verkehr',
        () async {
      FahrtService.schluesselFuerTest('geheim');
      FahrtService.googleWeg =
          (_, __, ___, ____, _____, ______) async =>
              fertig(97, Fahrtquelle.google);
      FahrtService.osmWeg =
          (_, __, ___, ____) async => fail('Google hat geantwortet');

      final f = await FahrtService.rechnen(von: hier, nach: dort);
      expect(f.quelle, Fahrtquelle.google);
      expect(f.minuten, 97);
    });

    test('der Schluessel geht mit, nicht irgendein anderer', () async {
      FahrtService.schluesselFuerTest('abc123');
      String? gesehen;
      FahrtService.googleWeg = (_, __, ___, key, mittel, zwischen) async {
        gesehen = key;
        return fertig(10, Fahrtquelle.google);
      };
      await FahrtService.rechnen(von: hier, nach: dort);
      expect(gesehen, 'abc123');
    });
  });

  group('Wenn einer ausfaellt', () {
    test('Google ohne Antwort schiebt auf OSRM weiter', () async {
      FahrtService.schluesselFuerTest('geheim');
      FahrtService.googleWeg = (_, __, ___, ____, _____, ______) async => null;
      FahrtService.osmWeg =
          (_, __, ___, ____) async => fertig(55, Fahrtquelle.osm);

      final f = await FahrtService.rechnen(von: hier, nach: dort);
      expect(f.quelle, Fahrtquelle.osm);
    });

    test('ein geworfener Fehler kippt die Kette nicht', () async {
      FahrtService.schluesselFuerTest('geheim');
      FahrtService.googleWeg =
          (_, __, ___, ____, _____, ______) async => throw Exception('kaputt');
      FahrtService.osmWeg =
          (_, __, ___, ____) async => fertig(55, Fahrtquelle.osm);

      final f = await FahrtService.rechnen(von: hier, nach: dort);
      expect(f.quelle, Fahrtquelle.osm);
    });

    test('faellt alles aus, kommt trotzdem eine Zahl — als geschaetzt',
        () async {
      FahrtService.schluesselFuerTest('geheim');
      FahrtService.googleWeg =
          (_, __, ___, ____, _____, ______) async =>
              throw Exception('kein Netz');
      FahrtService.osmWeg =
          (_, __, ___, ____) async => throw Exception('kein Netz');

      final f = await FahrtService.rechnen(von: hier, nach: dort);
      expect(f.quelle, Fahrtquelle.gerechnet);
      expect(f.minuten, greaterThan(0));
      expect(f.quelle.istGemessen, isFalse,
          reason: 'eine geschaetzte Zahl darf nicht aussehen wie gemessen');
    });

    test('rechnen wirft nie', () async {
      FahrtService.schluesselFuerTest('geheim');
      FahrtService.googleWeg =
          (_, __, ___, ____, _____, ______) async => throw 'roh';
      FahrtService.osmWeg = (_, __, ___, ____) async => throw 'roh';
      await expectLater(
          FahrtService.rechnen(von: hier, nach: dort), completes);
    });
  });

  group('Die gerechnete Zahl', () {
    test('waechst mit der Entfernung', () {
      var vorher = 0;
      for (final km in [0.5, 2.0, 10.0, 30.0, 100.0, 300.0]) {
        final jetzt = FahrtService.geschaetzteMinuten(km);
        expect(jetzt, greaterThan(vorher), reason: '$km km');
        vorher = jetzt;
      }
    });

    test('das Tempo steigt mit der Strecke, bleibt aber im Rahmen', () {
      // Zwei Kilometer durch die Stadt sind nicht hundert ueber die
      // Autobahn. Eine feste Durchschnittszahl waere fuer beides falsch.
      expect(FahrtService.tempoBei(1), lessThan(25));
      expect(FahrtService.tempoBei(100), greaterThan(60));
      expect(FahrtService.tempoBei(100000), lessThan(85.1));
      expect(FahrtService.tempoBei(0), greaterThan(0));
    });

    test('bleibt bei kurzen Wegen plausibel', () {
      // Zwei Kilometer in der Stadt sind keine zwei Minuten.
      final kurz = FahrtService.geschaetzteMinuten(2);
      expect(kurz, inInclusiveRange(7, 15));
    });

    test('und bei langen auch', () {
      // Berlin–Hamburg sind rund 255 km Luftlinie.
      final lang = FahrtService.geschaetzteMinuten(255);
      expect(lang, inInclusiveRange(180, 330));
    });

    test('wird aufgerundet — zu spaet ist schlimmer als zu frueh', () {
      expect(FahrtService.geschaetzteMinuten(0.001), greaterThanOrEqualTo(3));
    });

    test('eine unsinnige Entfernung stuerzt nicht ab', () {
      expect(FahrtService.geschaetzteMinuten(-5), greaterThanOrEqualTo(3));
      expect(FahrtService.tempoBei(-5), greaterThan(0));
    });

    test('geschaetzt() rechnet die Luftlinie zwischen zwei Punkten', () {
      final f = FahrtService.geschaetzt(hier, dort);
      expect(f.quelle, Fahrtquelle.gerechnet);
      // Berlin–Hamburg, mit Umweg gerechnet.
      expect(f.km, inInclusiveRange(300.0, 400.0));
      expect(f.minuten, greaterThan(120));
    });
  });

  group('Was Google annimmt', () {
    final jetzt = DateTime(2026, 12, 12, 10, 0);

    test('eine Abfahrt in der Zukunft geht mit', () {
      final ab = jetzt.add(const Duration(hours: 3));
      expect(FahrtService.abfahrtFuerGoogle(ab, jetzt), ab);
    });

    test('eine vergangene wird weggelassen statt zu Fehler zu fuehren', () {
      final ab = jetzt.subtract(const Duration(hours: 1));
      expect(FahrtService.abfahrtFuerGoogle(ab, jetzt), isNull);
    });

    test('auch eine, die gerade erst anfaengt', () {
      final ab = jetzt.add(const Duration(seconds: 30));
      expect(FahrtService.abfahrtFuerGoogle(ab, jetzt), isNull);
    });

    test('ohne Angabe bleibt es bei jetzt', () {
      expect(FahrtService.abfahrtFuerGoogle(null, jetzt), isNull);
    });
  });

  group('Googles Dauer lesen', () {
    test('die Sekunden stehen als Text mit s', () {
      expect(FahrtService.sekundenAus('1234s'), 1234);
      expect(FahrtService.sekundenAus('1234.5s'), closeTo(1234.5, 1e-9));
    });

    test('eine blanke Zahl geht auch', () {
      expect(FahrtService.sekundenAus(600), 600);
    });

    test('Unsinn ergibt null statt eine falsche Fahrzeit', () {
      expect(FahrtService.sekundenAus(null), isNull);
      expect(FahrtService.sekundenAus('bald'), isNull);
      expect(FahrtService.sekundenAus(<String>[]), isNull);
    });
  });
}
