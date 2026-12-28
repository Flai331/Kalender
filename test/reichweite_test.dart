import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/reichweite.dart';
import 'package:kalender/services/geraete_kalender_service.dart';
import 'package:kalender/services/geraete_schreiber.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Löschen und Ändern an einer Serie: nur dieser, alle folgenden, alle.
///
/// Ein Termin aus einer Wiederholung ist einer von vielen — die App kann
/// nicht erraten, welche gemeint sind, also fragt sie. Hier steht, dass
/// die Antwort auch ankommt.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // So sehen die Kennungen aus: `dev_<instanceId>`, bei einer
  // Wiederholung mit angehängtem Zeitpunkt.
  const einzeln = 'dev_42';
  const ausSerie = 'dev_42@1767024000000';

  CalendarEvent termin(String id) => CalendarEvent(
        id: id,
        title: 'Training',
        source: 'ics',
        startTime: DateTime(2026, 12, 29, 17),
        endTime: DateTime(2026, 12, 29, 19),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeraeteSchreiber.resetForTesting();
  });

  tearDown(GeraeteSchreiber.resetForTesting);

  group('Was die Reichweite bedeutet', () {
    test('drei Möglichkeiten, in dieser Reihenfolge', () {
      expect(Reichweite.values.map((r) => r.label), [
        'Nur dieser Termin',
        'Dieser und alle folgenden',
        'Die ganze Serie',
      ]);
    });

    test('nur die beiden großen fassen die Serie an', () {
      expect(Reichweite.nurDieser.trifftSerie, isFalse);
      expect(Reichweite.dieserUndFolgende.trifftSerie, isTrue);
      expect(Reichweite.ganzeSerie.trifftSerie, isTrue);
    });
  });

  group('Was sofort aus der Ansicht geht', () {
    // Das Loeschen geht schnell, das Neulesen aller Kalender danach
    // nicht — so lange stuenden sie sonst noch da, obwohl sie weg sind.
    final serie = [
      termin('dev_42@1')
          .copyWith(startTime: DateTime(2026, 12, 21, 17)),
      termin('dev_42@2')
          .copyWith(startTime: DateTime(2026, 12, 28, 17)),
      termin('dev_42@3')
          .copyWith(startTime: DateTime(2027, 1, 4, 17)),
      // Ein anderer Termin, der nichts damit zu tun hat.
      termin('dev_99@2')
          .copyWith(startTime: DateTime(2026, 12, 28, 18)),
    ];

    test('nur dieser: genau einer', () {
      expect(
          GeraeteKalenderService.betroffene(
              serie, serie[1], Reichweite.nurDieser),
          ['dev_42@2']);
    });

    test('alle folgenden: die davor bleiben stehen', () {
      expect(
          GeraeteKalenderService.betroffene(
              serie, serie[1], Reichweite.dieserUndFolgende),
          ['dev_42@2', 'dev_42@3'],
          reason: 'der vom 21.12. bleibt drüben stehen, also auch hier');
    });

    test('die ganze Serie: alle drei, aber nicht der fremde', () {
      expect(
          GeraeteKalenderService.betroffene(
              serie, serie[1], Reichweite.ganzeSerie),
          ['dev_42@1', 'dev_42@2', 'dev_42@3']);
    });

    test('ohne Serie bleibt es bei dem einen', () {
      final allein = termin(einzeln);
      expect(
          GeraeteKalenderService.betroffene(
              [allein, ...serie], allein, Reichweite.ganzeSerie),
          [einzeln]);
    });

    test('die Serienkennung ist der Teil vor dem @', () {
      expect(GeraeteKalenderService.serieAus(ausSerie), '42');
      expect(GeraeteKalenderService.serieAus(einzeln), isNull);
      expect(GeraeteKalenderService.serieAus('ics:fremd'), isNull);
    });
  });

  group('Löschen', () {
    test('ohne Angabe nur dieser eine', () async {
      String? einzelnGeloescht;
      GeraeteSchreiber.loeschenHaken = (id) async => einzelnGeloescht = id;
      GeraeteSchreiber.serieLoeschenHaken =
          (_, __) async => fail('die Serie war nicht gemeint');

      expect(await GeraeteSchreiber.druebenEntfernen(ausSerie), isTrue);
      expect(einzelnGeloescht, '42@1767024000000',
          reason: 'ohne „dev_" — so will es das Plugin');
    });

    test('alle folgenden gehen an die Serie', () async {
      String? id;
      Reichweite? weite;
      GeraeteSchreiber.loeschenHaken =
          (_) async => fail('das wäre nur dieser eine');
      GeraeteSchreiber.serieLoeschenHaken = (i, r) async {
        id = i;
        weite = r;
      };

      expect(
          await GeraeteSchreiber.druebenEntfernen(ausSerie,
              reichweite: Reichweite.dieserUndFolgende),
          isTrue);
      expect(id, '42@1767024000000');
      expect(weite, Reichweite.dieserUndFolgende);
    });

    test('die ganze Serie ebenso', () async {
      Reichweite? weite;
      GeraeteSchreiber.serieLoeschenHaken = (_, r) async => weite = r;
      await GeraeteSchreiber.druebenEntfernen(ausSerie,
          reichweite: Reichweite.ganzeSerie);
      expect(weite, Reichweite.ganzeSerie);
    });

    test('ein Termin ohne Serie wird einzeln gelöscht, egal was gefragt war',
        () async {
      // Kann vorkommen: die Kennung sagt, dass es keine Serie ist. Dann
      // wäre „ganze Serie" eine Frage, die niemand gestellt hat.
      var einzeln2 = false;
      GeraeteSchreiber.loeschenHaken = (_) async => einzeln2 = true;
      GeraeteSchreiber.serieLoeschenHaken =
          (_, __) async => fail('da ist keine Serie');

      await GeraeteSchreiber.druebenEntfernen(einzeln,
          reichweite: Reichweite.ganzeSerie);
      expect(einzeln2, isTrue);
      expect(GeraeteKalenderService.istWiederholung(einzeln), isFalse);
    });

    test('eine fremde Kennung lässt alles liegen', () async {
      GeraeteSchreiber.loeschenHaken = (_) async => fail('nicht von hier');
      expect(await GeraeteSchreiber.druebenEntfernen('ics:fremd'), isFalse);
    });

    test('was der Kalender nicht annimmt, meldet falsch zurück', () async {
      GeraeteSchreiber.serieLoeschenHaken =
          (_, __) async => throw Exception('nur zum Lesen');
      expect(
          await GeraeteSchreiber.druebenEntfernen(ausSerie,
              reichweite: Reichweite.ganzeSerie),
          isFalse);
    });
  });

  group('Ändern', () {
    test('ohne Angabe nur dieser eine', () async {
      var einzelnGeaendert = false;
      GeraeteSchreiber.aendernHaken = (_, __, ___) async {
        einzelnGeaendert = true;
      };
      GeraeteSchreiber.serieAendernHaken =
          (_, __, ___) async => fail('die Serie war nicht gemeint');

      expect(await GeraeteSchreiber.druebenAendern(termin(ausSerie)), isTrue);
      expect(einzelnGeaendert, isTrue);
    });

    test('die ganze Serie kommt mit Termin und Reichweite an', () async {
      String? id;
      CalendarEvent? gesehen;
      Reichweite? weite;
      GeraeteSchreiber.aendernHaken =
          (_, __, ___) async => fail('das wäre nur dieser eine');
      GeraeteSchreiber.serieAendernHaken = (i, e, r) async {
        id = i;
        gesehen = e;
        weite = r;
      };

      expect(
          await GeraeteSchreiber.druebenAendern(termin(ausSerie),
              reichweite: Reichweite.ganzeSerie),
          isTrue);
      expect(id, '42@1767024000000');
      expect(gesehen?.title, 'Training');
      expect(weite, Reichweite.ganzeSerie);
    });

    test('was die Serie nicht annimmt, meldet falsch zurück', () async {
      // Etwa ein anderer Wochentag: den gibt die Regel nicht her.
      GeraeteSchreiber.serieAendernHaken =
          (_, __, ___) async => throw Exception('geht nicht');
      expect(
          await GeraeteSchreiber.druebenAendern(termin(ausSerie),
              reichweite: Reichweite.dieserUndFolgende),
          isFalse);
    });
  });
}
