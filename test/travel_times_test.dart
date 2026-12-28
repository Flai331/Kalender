import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/models/travel_times.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/services/travel_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An-/Abfahrtszeiten sollen auf Kalender-Ebene gelten, aber je Serie und je
/// Termin uebersteuerbar sein — auch fuer importierte Kalender.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    TravelService.resetForTesting();
    Fahrtplaner.resetForTesting();
    await TravelService.load();
  });

  Gemerkt gerechnet(int minuten) => (
        minuten: minuten,
        quelle: Fahrtquelle.google,
        stand: DateTime(2026, 11, 18, 9),
        von: const GeoPoint(53.55, 9.99),
        nach: const GeoPoint(53.56, 10.01),
        adresse: 'Rathausmarkt 1',
        zurueck: null,
        stopps: '',
      );

  CalendarEvent eigener({int? before, int? after}) => CalendarEvent(
        id: 'e1',
        title: 'Zahnarzt',
        startTime: DateTime(2026, 11, 18, 10),
        endTime: DateTime(2026, 11, 18, 11),
        travelBeforeOverride: before,
        travelAfterOverride: after,
      );

  /// Ein aufgeloestes To-do traegt beides: das Eingestellte und, daneben,
  /// was daraus geworden ist.
  Todo besorgung({int? vor, int? nach}) => Todo(
        id: 't1',
        title: 'Großeinkauf',
        estimatedMinutes: 60,
        createdAt: DateTime(2026, 11, 1),
        address: 'Markt 2',
        travelBeforeOverride: vor,
        travelAfterOverride: nach,
        travelMinutesBefore: vor ?? 0,
        travelMinutesAfter: nach ?? 0,
      );

  /// Wie ein To-do vor dieser Änderung in der Datenbank lag: die Zahl stand
  /// selbst im Feld, ein eigenes „eingestellt" gab es nicht.
  Map<String, dynamic> altesTodo({required int vor, required int nach}) {
    final roh = besorgung().toJson()
      ..remove('travelBeforeOverride')
      ..remove('travelAfterOverride');
    roh['travelMinutesBefore'] = vor;
    roh['travelMinutesAfter'] = nach;
    return roh;
  }

  CalendarEvent importiert({
    String id = 'ics_1',
    String uid = 'uid-serie',
    String quelle = 'quelle-a',
  }) =>
      CalendarEvent(
        id: id,
        title: 'Training',
        startTime: DateTime(2026, 11, 18, 18),
        endTime: DateTime(2026, 11, 18, 19, 30),
        source: 'ics',
        outlookEventId: uid,
        icsSourceId: quelle,
      );

  group('Rangfolge', () {
    test('ohne jede Einstellung gilt keine Zeit', () {
      final r = TravelService.resolve(eigener());
      expect(r.travelMinutesBefore, 0);
      expect(r.travelMinutesAfter, 0);
    });

    test('Kalender-Vorgabe gilt fuer alles in diesem Kalender', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 15, after: 10));

      final r = TravelService.resolve(eigener());
      expect(r.travelMinutesBefore, 15);
      expect(r.travelMinutesAfter, 10);
    });

    test('der Termin sticht die Kalender-Vorgabe', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 15, after: 10));

      final r = TravelService.resolve(eigener(before: 45));
      expect(r.travelMinutesBefore, 45);
      expect(r.travelMinutesAfter, 10,
          reason: 'nur die Anfahrt war eigen, die Abfahrt erbt weiter');
    });

    test('eine ausdrueckliche Null sticht die Kalender-Vorgabe', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 15, after: 10));

      final r = TravelService.resolve(eigener(before: 0));
      expect(r.travelMinutesBefore, 0,
          reason: '„keine Anfahrt" muss sich gegen die Vorgabe sagen lassen');
    });

    test('Serie sticht Kalender, Termin sticht Serie', () async {
      await TravelService.setCalendarTimes(
          'quelle-a', const TravelTimes(before: 5, after: 5));
      await TravelService.setSeriesTimes(
          'ics:uid-serie', const TravelTimes(before: 30));

      final ev = importiert();
      expect(TravelService.resolve(ev).travelMinutesBefore, 30);
      expect(TravelService.resolve(ev).travelMinutesAfter, 5,
          reason: 'die Serie sagt zur Abfahrt nichts');

      await TravelService.setEventTimes(ev.id, const TravelTimes(before: 60));
      expect(TravelService.resolve(ev).travelMinutesBefore, 60);
    });
  });

  group('Importierte Kalender', () {
    test('die Serie wirkt auf alle Vorkommen', () async {
      await TravelService.setSeriesTimes(
          'ics:uid-serie', const TravelTimes(before: 20, after: 20));

      // Zwei Termine derselben Serie: verschiedene Kennung, gleiche UID.
      final mo = importiert(id: 'ics_mo');
      final di = importiert(id: 'ics_di');

      expect(TravelService.resolve(mo).travelMinutesBefore, 20);
      expect(TravelService.resolve(di).travelMinutesBefore, 20);
    });

    test('ein einzelnes Vorkommen laesst sich herausnehmen', () async {
      await TravelService.setSeriesTimes(
          'ics:uid-serie', const TravelTimes(before: 20, after: 20));
      await TravelService.setEventTimes(
          'ics_di', const TravelTimes(before: 0, after: 0));

      expect(TravelService.resolve(importiert(id: 'ics_mo')).travelMinutesBefore,
          20);
      expect(TravelService.resolve(importiert(id: 'ics_di')).travelMinutesBefore,
          0);
    });

    test('jede Quelle hat ihre eigene Vorgabe', () async {
      await TravelService.setCalendarTimes(
          'quelle-a', const TravelTimes(before: 10));
      await TravelService.setCalendarTimes(
          'quelle-b', const TravelTimes(before: 40));

      expect(
          TravelService.resolve(importiert(quelle: 'quelle-a'))
              .travelMinutesBefore,
          10);
      expect(
          TravelService.resolve(importiert(quelle: 'quelle-b'))
              .travelMinutesBefore,
          40);
    });

    test('ein importierter Termin traegt seine Zeit nicht selbst', () {
      expect(TravelService.storesOwnTimes(importiert()), isFalse);
      expect(TravelService.storesOwnTimes(eigener()), isTrue);
    });

    test('eigene Termine haben keinen Serien-Schluessel', () {
      expect(TravelService.seriesKeyOf(eigener()), isNull);
      expect(TravelService.seriesKeyOf(importiert()), 'ics:uid-serie');
    });
  });

  group('Speichern', () {
    test('aufgeloeste Werte landen nicht in der Datenbank', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 15, after: 10));

      final aufgeloest = TravelService.resolve(eigener());
      expect(aufgeloest.travelMinutesBefore, 15);

      // So wuerde der Termin gespeichert — etwa nach einem Verschieben.
      final json = jsonDecode(jsonEncode(aufgeloest.toJson()))
          as Map<String, dynamic>;
      expect(json['travelBeforeOverride'], isNull,
          reason: 'sonst fror die Vorgabe von heute am Termin ein');

      // Und nach dem Zuruecklesen erbt er weiter: neue Vorgabe greift.
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 25));
      final zurueck = TravelService.resolve(CalendarEvent.fromJson(json));
      expect(zurueck.travelMinutesBefore, 25);
    });

    test('eigene Zeiten ueberleben das Speichern', () {
      final json = eigener(before: 35, after: 0).toJson();
      final zurueck = CalendarEvent.fromJson(
          jsonDecode(jsonEncode(json)) as Map<String, dynamic>);

      expect(zurueck.travelBeforeOverride, 35);
      expect(zurueck.travelAfterOverride, 0);
    });

    test('„Vorgabe" laesst sich wieder einstellen', () {
      final zurueck = CalendarEvent.fromJson(
          jsonDecode(jsonEncode(eigener(before: 35).copyWith(
            travelBeforeOverride: null,
          ).toJson())) as Map<String, dynamic>);

      expect(zurueck.travelBeforeOverride, isNull);
    });

    test('leere Einstellung wird nicht behalten', () async {
      await TravelService.setCalendarTimes(
          'quelle-a', const TravelTimes(before: 10));
      await TravelService.setCalendarTimes('quelle-a', const TravelTimes());

      expect(TravelService.calendarTimes('quelle-a').isEmpty, isTrue);
    });

    test('Einstellungen ueberleben einen Neustart', () async {
      await TravelService.setCalendarTimes(
          'quelle-a', const TravelTimes(before: 12, after: 7));
      await TravelService.setSeriesTimes(
          'ics:uid-serie', const TravelTimes(before: 3));

      TravelService.resetForTesting();
      await TravelService.load();

      expect(TravelService.calendarTimes('quelle-a'),
          const TravelTimes(before: 12, after: 7));
      expect(TravelService.seriesTimes('ics:uid-serie').before, 3);
    });
  });

  group('Altbestand', () {
    test('ein alter Termin behaelt seine Zeit als eigene', () {
      // So sah ein Termin vor der Vererbung aus.
      final alt = {
        'id': 'alt',
        'title': 'Alter Termin',
        'startTime': DateTime.utc(2026, 11, 18, 9).toIso8601String(),
        'endTime': DateTime.utc(2026, 11, 18, 10).toIso8601String(),
        'travelMinutesBefore': 20,
        'travelMinutesAfter': 25,
      };
      final ev = CalendarEvent.fromJson(alt);

      expect(ev.travelBeforeOverride, 20);
      expect(ev.travelAfterOverride, 25);
    });

    test('eine alte Null bleibt „keine Anfahrt"', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 15));

      final alt = CalendarEvent.fromJson({
        'id': 'alt',
        'title': 'Alter Termin',
        'startTime': DateTime.utc(2026, 11, 18, 9).toIso8601String(),
        'endTime': DateTime.utc(2026, 11, 18, 10).toIso8601String(),
        'travelMinutesBefore': 0,
        'travelMinutesAfter': 0,
      });

      expect(TravelService.resolve(alt).travelMinutesBefore, 0,
          reason: 'bestehende Termine duerfen sich nicht von selbst aendern');
    });

    test('ein Termin ohne jede Angabe erbt', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 15));

      final ohne = CalendarEvent.fromJson({
        'id': 'ohne',
        'title': 'Ohne Angabe',
        'startTime': DateTime.utc(2026, 11, 18, 9).toIso8601String(),
        'endTime': DateTime.utc(2026, 11, 18, 10).toIso8601String(),
      });

      expect(TravelService.resolve(ohne).travelMinutesBefore, 15);
    });
  });

  group('Die gerechnete Fahrzeit in der Kette', () {
    test('sticht die eingestellte Zahl', () async {
      // Sie ist die einzige, die den wirklichen Weg kennt.
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(TravelService.resolve(eigener(before: 30)).travelMinutesBefore,
          28,
          reason: '23 Min Route und 5 Min Puffer');
    });

    test('füllt die Lücke, wo nichts eingestellt ist', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(TravelService.resolve(eigener()).travelMinutesBefore, 28);
    });

    test('ein ausdrückliches „Keine" sticht sie zurück', () {
      // Wer am Termin auf 0 stellt, sagt „da fahre ich nicht hin" — eine
      // gerechnete Zahl waere dort eine Antwort auf eine Frage, die
      // niemand gestellt hat.
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(TravelService.resolve(eigener(before: 0)).travelMinutesBefore, 0);
    });

    test('„Keine" im Kalender gilt auch fuer die gerechnete Zahl', () async {
      await TravelService.setCalendarTimes(
          TravelService.ownCalendarId, const TravelTimes(before: 0));
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(TravelService.resolve(eigener()).travelMinutesBefore, 0);
    });

    test('nur zur Info bleibt ohne Fahrzeit', () {
      Fahrtplaner.resetForTesting(zeiten: {'info': gerechnet(23)});
      final e = CalendarEvent(
        id: 'info',
        title: 'Geburtstag',
        startTime: DateTime(2026, 11, 18, 10),
        endTime: DateTime(2026, 11, 18, 11),
        infoOnly: true,
      );
      expect(TravelService.resolve(e).travelMinutesBefore, 0);
    });

    test('die Rückfahrt bekommt dieselbe Zahl', () {
      // Dieselbe Strecke, andersherum. Eine Annahme — aber eine, die für
      // den häufigen Fall stimmt und allemal näher dran ist als nichts.
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(TravelService.resolve(eigener(after: 10)).travelMinutesAfter, 28);
      expect(TravelService.resolve(eigener()).travelMinutesAfter, 28,
          reason: 'auch ohne eingestellte Abfahrt');
    });

    test('„Keine" gilt auch für die Rückfahrt, je Seite getrennt', () {
      // Wer danach woanders hin muss, stellt die Abfahrt auf 0 — und dann
      // soll dort nichts stehen, auch wenn die Hinfahrt gerechnet ist.
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      final e = TravelService.resolve(eigener(after: 0));
      expect(e.travelMinutesAfter, 0);
      expect(e.travelMinutesBefore, 28, reason: 'die Hinfahrt bleibt');
    });

    test('ohne gerechnete Zahl bleibt die eingestellte Abfahrt', () {
      expect(TravelService.resolve(eigener(after: 10)).travelMinutesAfter, 10);
    });
  });

  group('Puffer', () {
    test('zu jeder gerechneten Route kommen fünf Minuten je Seite', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(Fahrtplaner.puffer, 5);
      expect(Fahrtplaner.minutenFuer('e1'), 28);
      final e = TravelService.resolve(eigener());
      expect(e.travelMinutesBefore, 28);
      expect(e.travelMinutesAfter, 28);
    });

    test('ohne gerechnete Route kommt nichts dazu', () {
      Fahrtplaner.resetForTesting(zeiten: {});
      expect(Fahrtplaner.minutenFuer('e1'), isNull);
      expect(TravelService.resolve(eigener(before: 20)).travelMinutesBefore,
          20,
          reason: 'wer die Zahl hinschreibt, hat sein Rechnen schon getan');
    });

    test('ein ausdrückliches „Keine" bekommt auch keinen Puffer', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)});
      expect(TravelService.resolve(eigener(before: 0)).travelMinutesBefore, 0);
    });

    test('die Vorgabe lässt sich ändern', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)}, puffer: 10);
      expect(TravelService.resolve(eigener()).travelMinutesBefore, 33);
    });

    test('keiner heißt wirklich keiner', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gerechnet(23)}, puffer: 0);
      expect(TravelService.resolve(eigener()).travelMinutesBefore, 23);
    });

    test('der Termin sticht den Kalender, der Kalender die Vorgabe', () {
      Fahrtplaner.resetForTesting(
          zeiten: {'e1': gerechnet(23)},
          puffer: 5,
          pufferKalender: {TravelService.ownCalendarId: 10});
      expect(TravelService.resolve(eigener()).travelMinutesBefore, 33,
          reason: 'der eigene Kalender sagt zehn');

      Fahrtplaner.resetForTesting(
          zeiten: {'e1': gerechnet(23)},
          puffer: 5,
          pufferKalender: {TravelService.ownCalendarId: 10},
          pufferTermin: {'e1': 20});
      expect(TravelService.resolve(eigener()).travelMinutesBefore, 43,
          reason: 'am Termin steht zwanzig, und das ist das Genaueste');
    });

    test('ohne alles bleibt es bei fünf', () {
      Fahrtplaner.resetForTesting();
      expect(Fahrtplaner.pufferFuer('e1'), 5);
      expect(Fahrtplaner.pufferAm('e1'), isNull,
          reason: 'nichts eingestellt ist etwas anderes als fünf');
    });
  });

  group('Beim To-do, auf beiden Seiten', () {
    test('„Auto" bekommt die gerechnete Zahl — hin und zurück', () {
      Fahrtplaner.resetForTesting(zeiten: {'t1': gerechnet(23)});
      final t = TravelService.resolveTodo(besorgung());
      expect(t.travelMinutesBefore, 28,
          reason: '23 Min Route und 5 Min Puffer');
      expect(t.travelMinutesAfter, 28,
          reason: 'von einer Besorgung kommt man denselben Weg zurück');
    });

    test('sie sticht eine eingetragene Zahl', () {
      Fahrtplaner.resetForTesting(zeiten: {'t1': gerechnet(23)});
      final t = TravelService.resolveTodo(besorgung(vor: 10, nach: 10));
      expect(t.travelMinutesBefore, 28);
      expect(t.travelMinutesAfter, 28);
    });

    test('„Keine" sticht sie zurück, je Seite getrennt', () {
      // Genau das konnte ein To-do vorher nicht sagen: seine 0 hiess
      // „nichts eingetragen", und die gerechnete Zahl ging darüber hinweg.
      Fahrtplaner.resetForTesting(zeiten: {'t1': gerechnet(23)});
      final t = TravelService.resolveTodo(besorgung(vor: 0));
      expect(t.travelMinutesBefore, 0,
          reason: 'ein ausdrückliches „Keine" bekommt auch keinen '
              'Puffer');
      expect(t.travelMinutesAfter, 28, reason: 'gemeint war nur die Hinfahrt');
    });

    test('ohne gerechnete Zahl bleibt das Eingetragene stehen', () {
      final t = TravelService.resolveTodo(besorgung(vor: 10, nach: 20));
      expect(t.travelMinutesBefore, 10);
      expect(t.travelMinutesAfter, 20);
    });

    test('„Auto" ohne gerechnete Zahl heißt keine Fahrzeit', () {
      final t = TravelService.resolveTodo(besorgung());
      expect(t.travelMinutesBefore, 0);
      expect(t.travelMinutesAfter, 0);
    });

    test('mehrere auf einmal', () {
      Fahrtplaner.resetForTesting(zeiten: {'t1': gerechnet(23)});
      final liste = TravelService.resolveTodos(
          [besorgung(), besorgung(vor: 0, nach: 0)]);
      expect(liste.first.travelMinutesBefore, 28);
      expect(liste.last.travelMinutesBefore, 0);
    });

    test('das Aufgelöste wird nicht gespeichert', () {
      Fahrtplaner.resetForTesting(zeiten: {'t1': gerechnet(23)});
      final roh = TravelService.resolveTodo(besorgung(vor: 10)).toJson();
      expect(roh['travelBeforeOverride'], 10,
          reason: 'in der Datenbank steht, was der Mensch eingestellt hat');
      expect(roh.containsKey('travelMinutesBefore'), isFalse);
    });
  });

  group('Altbestand beim To-do', () {
    test('eine alte Zahl bleibt die eingestellte Zahl', () {
      final t = Todo.fromJson(altesTodo(vor: 10, nach: 20));
      expect(t.travelBeforeOverride, 10);
      expect(t.travelAfterOverride, 20);
      expect(t.travelMinutesBefore, 10,
          reason: 'ohne Auflösung gilt weiter das Eingestellte');
    });

    test('eine alte 0 wird „Auto", nicht „Keine"', () {
      // Sie war die unberührte Vorgabe des Formulars, keine Entscheidung.
      // Als „Keine" gelesen bekäme kein einziges altes To-do je eine
      // gerechnete Fahrzeit.
      final t = Todo.fromJson(altesTodo(vor: 0, nach: 0));
      expect(t.travelBeforeOverride, isNull);
      expect(t.travelAfterOverride, isNull);
      expect(t.travelMinutesBefore, 0);
    });

    test('ein neu gespeichertes „Keine" bleibt „Keine"', () {
      final roh = besorgung(vor: 0, nach: 0).toJson();
      final t = Todo.fromJson(roh);
      expect(t.travelBeforeOverride, 0);
      expect(t.travelAfterOverride, 0);
    });

    test('„Auto" übersteht das Speichern', () {
      final t = Todo.fromJson(besorgung().toJson());
      expect(t.travelBeforeOverride, isNull);
      expect(t.travelAfterOverride, isNull);
    });
  });
}
