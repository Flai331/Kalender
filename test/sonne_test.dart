import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/sonnenlauf.dart';
import 'package:kalender/services/daylight_service.dart';
import 'package:kalender/week/sonnen_schicht.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Sonnenstand hinter dem Kalendertag.
///
/// Die Uhrzeiten rechnet die App in **Ortszeit** aus, und im Test läuft
/// alles in UTC. Darum prüfen die Tests den Lauf der Sonne, nicht die Zahl
/// auf der Uhr: wie lang es hell ist, in welcher Reihenfolge die Zeiten
/// kommen, und was in Tromsø im Juni passiert. Die Tageslänge ist von der
/// Zeitzone unabhängig und damit die ehrlichste Probe.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Bremen und Tromsø.
  const bremenLat = 53.08, bremenLng = 8.80;
  const tromsoeLat = 69.65, tromsoeLng = 18.96;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DaylightService.zuruecksetzenFuerTests();
  });

  group('Wann die Sonne wo steht', () {
    test('ohne Standort gibt es keinen Lauf', () {
      expect(DaylightService.sonnenlauf(DateTime(2026, 6, 21)), isNull,
          reason: 'lieber keine Sonne als eine erfundene');
    });

    test('in Bremen ist es im Juni rund 17 Stunden hell', () {
      DaylightService.standortSetzen(bremenLat, bremenLng);
      final lauf = DaylightService.sonnenlauf(DateTime(2026, 6, 21))!;
      // Am längsten Tag sind es hier 16 Stunden 55 Minuten.
      expect(lauf.helleMinuten, closeTo(16 * 60 + 55, 15));
    });

    test('und im Dezember keine acht', () {
      DaylightService.standortSetzen(bremenLat, bremenLng);
      final lauf = DaylightService.sonnenlauf(DateTime(2026, 12, 21))!;
      // Am kürzesten Tag 7 Stunden 47 Minuten. Die vereinfachte Rechnung
      // liegt hier gut eine Viertelstunde daneben — für einen Farbverlauf
      // reicht das, für einen Flugplan nicht.
      expect(lauf.helleMinuten, closeTo(7 * 60 + 47, 20));
    });

    test('zur Tagundnachtgleiche sind es zwölf', () {
      DaylightService.standortSetzen(bremenLat, bremenLng);
      final lauf = DaylightService.sonnenlauf(DateTime(2026, 3, 20))!;
      expect(lauf.helleMinuten, closeTo(12 * 60 + 8, 15));
    });

    test('die Dämmerung liegt um den Tag herum', () {
      DaylightService.standortSetzen(bremenLat, bremenLng);
      final lauf = DaylightService.sonnenlauf(DateTime(2026, 9, 15))!;
      expect(lauf.daemmerungAb, lessThan(lauf.aufgang!));
      expect(lauf.aufgang, lessThan(lauf.untergang!));
      expect(lauf.untergang, lessThan(lauf.daemmerungBis!));
      // Mitte September dauert sie hier gut eine halbe Stunde.
      expect(lauf.aufgang! - lauf.daemmerungAb!, closeTo(35, 10));
      // Und davor das erste Licht, noch einmal gut eine halbe Stunde.
      expect(lauf.erstesLicht, lessThan(lauf.daemmerungAb!));
      expect(lauf.daemmerungAb! - lauf.erstesLicht!, closeTo(37, 12));
      expect(lauf.letztesLicht, greaterThan(lauf.daemmerungBis!));
    });

    test('in Tromsø geht die Sonne im Juni nicht unter', () {
      DaylightService.standortSetzen(tromsoeLat, tromsoeLng);
      final lauf = DaylightService.sonnenlauf(DateTime(2026, 6, 21))!;
      expect(lauf.durchgehendHell, isTrue);
      expect(lauf.aufgang, isNull);
      expect(lauf.helleMinuten, 24 * 60);
    });

    test('und im Dezember nicht auf — dämmrig wird es trotzdem', () {
      DaylightService.standortSetzen(tromsoeLat, tromsoeLng);
      final lauf = DaylightService.sonnenlauf(DateTime(2026, 12, 21))!;
      expect(lauf.durchgehendHell, isFalse);
      expect(lauf.aufgang, isNull, reason: 'Polarnacht');
      expect(lauf.daemmerungAb, isNotNull,
          reason: 'mittags ist es dort auch im Dezember nicht stockdunkel');
      expect(lauf.helleMinuten, 0);
    });

    test('derselbe Tag wird nicht zweimal gerechnet', () {
      DaylightService.standortSetzen(bremenLat, bremenLng);
      final a = DaylightService.sonnenlauf(DateTime(2026, 6, 21));
      final b = DaylightService.sonnenlauf(DateTime(2026, 6, 21));
      expect(identical(a, b), isTrue,
          reason: 'wird bei jedem Bildlauf abgefragt');
    });
  });

  group('Der Farbverlauf', () {
    // Ein gewöhnlicher Tag: dämmert ab 5:30, Sonne um 6:10 auf, um 20:50
    // unter, dämmert bis 21:30.
    const tag = Sonnenlauf(
      erstesLicht: 290,
      daemmerungAb: 330,
      aufgang: 370,
      untergang: 1250,
      daemmerungBis: 1290,
      letztesLicht: 1330,
    );

    test('die Punkte stehen in der Reihenfolge der Uhr', () {
      final punkte = lichtpunkte(tag);
      for (var i = 1; i < punkte.length; i++) {
        expect(punkte[i].minute, greaterThanOrEqualTo(punkte[i - 1].minute));
      }
      expect(punkte.first.minute, 0);
      expect(punkte.last.minute, 24 * 60);
    });

    test('nachts bleibt der Hintergrund, wie er ist', () {
      // Durchsichtig, nicht dunkler: die App ist ohnehin dunkel, und noch
      // dunkler würde nur die Schrift schlucken.
      expect(farbeZurMinute(lichtpunkte(tag), 120).a, 0);
      expect(Sonnenfarben.nacht.a, 0);
    });

    test('mittags steht Tageslicht', () {
      expect(farbeZurMinute(lichtpunkte(tag), 12 * 60), Sonnenfarben.tag);
    });

    test('die blaue Stunde fängt beim ersten Licht an', () {
      // Nicht erst bei der bürgerlichen Dämmerung: die dauert keine halbe
      // Stunde, und ein Verlauf über eine halbe Stunde ist ein Strich.
      final punkte = lichtpunkte(tag);
      expect(farbeZurMinute(punkte, 290).a, 0, reason: 'noch Nacht');
      expect(farbeZurMinute(punkte, 330), Sonnenfarben.daemmerung);
      // Dazwischen wird gemischt, es gibt also schon etwas zu sehen.
      expect(farbeZurMinute(punkte, 310).a, greaterThan(0));
      expect(farbeZurMinute(punkte, 310).a,
          lessThan(Sonnenfarben.daemmerung.a));
    });

    test('ohne erstes Licht reicht eine halbe Stunde Vorlauf', () {
      // Im Sommer wird es hier nachts nicht mehr richtig dunkel, dann
      // gibt es die Zeit nicht.
      const ohne = Sonnenlauf(
          daemmerungAb: 330,
          aufgang: 370,
          untergang: 1250,
          daemmerungBis: 1290);
      final punkte = lichtpunkte(ohne);
      for (var i = 1; i < punkte.length; i++) {
        expect(punkte[i].minute, greaterThanOrEqualTo(punkte[i - 1].minute));
      }
      expect(farbeZurMinute(punkte, 300).a, 0);
      expect(farbeZurMinute(punkte, 330), Sonnenfarben.daemmerung);
    });

    test('am Horizont glüht es', () {
      expect(farbeZurMinute(lichtpunkte(tag), 370), Sonnenfarben.glut);
      expect(farbeZurMinute(lichtpunkte(tag), 1250), Sonnenfarben.glut);
    });

    test('ein Ausschnitt mitten am Tag fängt mit Tageslicht an', () {
      // Die Wochenansicht zeigt 8 bis 20 Uhr. Oben gehört voller Tag hin,
      // nicht die Glut von halb sieben.
      final v = sonnenVerlauf(tag, vonMinute: 8 * 60, bisMinute: 20 * 60)!;
      expect(v.colors.first, Sonnenfarben.tag);
      expect(v.stops!.first, 0.0);
      expect(v.stops!.last, 1.0);
      for (var i = 1; i < v.stops!.length; i++) {
        expect(v.stops![i], greaterThanOrEqualTo(v.stops![i - 1]));
      }
      expect(v.colors.length, v.stops!.length);
    });

    test('ein Ausschnitt über den Untergang hinweg endet dunkel', () {
      final v = sonnenVerlauf(tag, vonMinute: 18 * 60, bisMinute: 23 * 60)!;
      expect(v.colors.first, Sonnenfarben.tag);
      expect(v.colors.last.a, 0, reason: 'um 23 Uhr ist es Nacht');
    });

    test('ein sehr kurzer Tag bringt die Reihenfolge nicht durcheinander',
        () {
      // Nordnorwegen im Januar: eine halbe Stunde Sonne. Die beiden
      // Übergänge von je 50 Minuten passen da nicht nebeneinander.
      const kurz = Sonnenlauf(
        daemmerungAb: 580,
        aufgang: 700,
        untergang: 730,
        daemmerungBis: 850,
      );
      final v = sonnenVerlauf(kurz, vonMinute: 0, bisMinute: 24 * 60)!;
      for (var i = 1; i < v.stops!.length; i++) {
        expect(v.stops![i], greaterThanOrEqualTo(v.stops![i - 1]),
            reason: 'rückwärts laufende Stellen bringen Flutter zum Anhalten');
      }
    });

    test('in der Polarnacht wird nichts gemalt', () {
      const nacht = Sonnenlauf(durchgehendDunkel: true);
      expect(sonnenVerlauf(nacht, vonMinute: 0, bisMinute: 1440), isNull);
      expect(sonnenVerlauf(null, vonMinute: 0, bisMinute: 1440), isNull);
    });

    test('am Polartag ist es durchgehend hell', () {
      const hell = Sonnenlauf(durchgehendHell: true);
      final v = sonnenVerlauf(hell, vonMinute: 0, bisMinute: 1440)!;
      expect(v.colors.every((c) => c == Sonnenfarben.tag), isTrue);
    });
  });

  group('Die Schicht im Kalender', () {
    Future<void> zeige(WidgetTester t, Sonnenlauf? lauf) async {
      await t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 100,
            height: 600,
            child: SonnenSchicht(
              lauf: lauf,
              vonMinute: 8 * 60,
              bisMinute: 20 * 60,
            ),
          ),
        ),
      ));
    }

    testWidgets('malt einen Verlauf, wenn die Sonne bekannt ist',
        (t) async {
      await zeige(
          t,
          const Sonnenlauf(
              daemmerungAb: 330,
              aufgang: 370,
              untergang: 1250,
              daemmerungBis: 1290));
      final kasten = t.widget<DecoratedBox>(find.byType(DecoratedBox));
      final deko = kasten.decoration as BoxDecoration;
      expect(deko.gradient, isNotNull);
      expect((deko.gradient! as LinearGradient).begin, Alignment.topCenter);
    });

    testWidgets('und gar nichts, solange sie es nicht ist', (t) async {
      await zeige(t, null);
      expect(find.byType(DecoratedBox), findsNothing);
    });
  });
}
