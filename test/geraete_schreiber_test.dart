import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/services/geraete_schreiber.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Was man hier plant, soll auch in der Kalender-App des Handys stehen —
/// in **einem** selbst gewählten Kalender, und nur in eine Richtung.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final start = DateTime(2026, 3, 10, 9);

  CalendarEvent termin({
    String id = 'e1',
    String titel = 'Zahnarzt',
    String quelle = 'app',
    String? adresse,
    DateTime? anfang,
    DateTime? ende,
    bool ganztags = false,
  }) =>
      CalendarEvent(
        id: id,
        title: titel,
        startTime: anfang ?? start,
        endTime: ende ?? (anfang ?? start).add(const Duration(hours: 1)),
        source: quelle,
        address: adresse,
        isAllDay: ganztags,
      );

  late List<(String, String)> angelegt;
  late List<String> geaendert;
  late List<String> geloescht;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    GeraeteSchreiber.resetForTesting();
    angelegt = [];
    geaendert = [];
    geloescht = [];
    GeraeteSchreiber.anlegenHaken = (kalender, event, ende) async {
      angelegt.add((kalender, event.title));
      return 'dev-${angelegt.length}';
    };
    GeraeteSchreiber.aendernHaken = (drueben, event, ende) async {
      geaendert.add(drueben);
    };
    GeraeteSchreiber.loeschenHaken = (drueben) async {
      geloescht.add(drueben);
    };
  });

  tearDown(GeraeteSchreiber.resetForTesting);

  group('Ohne Ziel passiert nichts', () {
    test('kein Kalender gewählt', () async {
      expect(GeraeteSchreiber.an, isFalse);
      expect(await GeraeteSchreiber.schreiben(termin()), isFalse);
      expect(angelegt, isEmpty);
    });

    test('auch das Löschen geht dann ins Leere', () async {
      await GeraeteSchreiber.loeschen('e1');
      expect(geloescht, isEmpty);
    });
  });

  group('Mit Ziel', () {
    setUp(() => GeraeteSchreiber.setZiel('kal-7', name: 'Privat'));

    test('ein eigener Termin wird angelegt', () async {
      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(angelegt, [('kal-7', 'Zahnarzt')]);
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-1');
    });

    test('beim zweiten Mal wird geändert, nicht noch einmal angelegt',
        () async {
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.schreiben(termin(titel: 'Zahnarzt, später'));
      expect(angelegt, hasLength(1));
      expect(geaendert, ['dev-1']);
    });

    test('ein importierter Termin bleibt, wo er ist', () async {
      // Er steht in seinem Kalender schon. Ihn zu kopieren hieße, ihn
      // zweimal zu haben.
      expect(await GeraeteSchreiber.schreiben(termin(quelle: 'ics')), isFalse);
      expect(angelegt, isEmpty);
    });

    test('gelöscht wird drüben mit', () async {
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.loeschen('e1');
      expect(geloescht, ['dev-1']);
      expect(GeraeteSchreiber.geraeteId('e1'), isNull);
    });

    test('drüben von Hand gelöscht: der nächste Versuch legt neu an',
        () async {
      await GeraeteSchreiber.schreiben(termin());
      GeraeteSchreiber.aendernHaken = (_, __, ___) async =>
          throw Exception('gibt es nicht mehr');
      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(angelegt, hasLength(2));
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-2');
    });

    test('klappt es gar nicht, ist das kein Weltuntergang', () async {
      GeraeteSchreiber.anlegenHaken = (_, __, ___) async =>
          throw Exception('kein Recht');
      expect(await GeraeteSchreiber.schreiben(termin()), isFalse);
      expect(GeraeteSchreiber.geraeteId('e1'), isNull);
    });

    test('ein Termin ohne Dauer bekommt eine halbe Stunde', () async {
      // createEvent wirft, wenn das Ende vor dem Anfang liegt.
      DateTime? gesehen;
      GeraeteSchreiber.anlegenHaken = (_, event, ende) async {
        gesehen = ende;
        return 'dev-x';
      };
      await GeraeteSchreiber.schreiben(termin(ende: start));
      expect(gesehen, start.add(const Duration(minutes: 30)));
    });

    test('alle auf einmal, und nur die eigenen', () async {
      final zahl = await GeraeteSchreiber.alleSchreiben([
        termin(id: 'a'),
        termin(id: 'b'),
        termin(id: 'c', quelle: 'ics'),
      ]);
      expect(zahl, 2);
      expect(angelegt, hasLength(2));
    });
  });

  group('Die eigenen wiedererkennen', () {
    test('was hinübergeschrieben wurde, gilt als eigen', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      // Sonst stünde jeder eigene Termin zweimal da: einmal als eigener
      // und einmal als importierter.
      expect(GeraeteSchreiber.istEigen('dev-1'), isTrue);
      expect(GeraeteSchreiber.istEigen('dev-fremd'), isFalse);
    });
  });

  group('Das Ziel wechseln', () {
    test('ein anderer Kalender fängt von vorne an', () async {
      // Die Kennungen von drüben gelten im neuen Kalender nicht.
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-1');

      await GeraeteSchreiber.setZiel('kal-9', name: 'Arbeit');
      expect(GeraeteSchreiber.geraeteId('e1'), isNull);
      await GeraeteSchreiber.schreiben(termin());
      expect(angelegt.last, ('kal-9', 'Zahnarzt'));
    });

    test('abschalten behält, was schon drüben steht', () async {
      // Wer wieder einschaltet, soll keine zweiten Kopien bekommen.
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.setZiel(null);
      expect(GeraeteSchreiber.an, isFalse);
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-1');

      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      expect(angelegt, hasLength(1), reason: 'geändert, nicht neu angelegt');
    });

    test('Name und Kennung überleben einen Neustart', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      GeraeteSchreiber.resetForTesting();
      await GeraeteSchreiber.load();
      expect(GeraeteSchreiber.ziel, 'kal-7');
      expect(GeraeteSchreiber.zielName, 'Privat');
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-1');
      expect(GeraeteSchreiber.istEigen('dev-1'), isTrue);
    });
  });

  group('Was von drueben zurueckkommt', () {
    CalendarEvent importiert({
      String id = 'ics_abc',
      String titel = 'Zahnarzt',
      DateTime? anfang,
    }) =>
        CalendarEvent(
          id: id,
          title: titel,
          startTime: anfang ?? start,
          endTime: (anfang ?? start).add(const Duration(hours: 1)),
          source: 'ics',
        );

    test('derselbe Termin aus dem Abonnement faellt weg', () async {
      // Der Weg, den die Kennung nicht ueberlebt: ueber den Server ins
      // webcal-Abo, wo er ics_<Hash> heisst.
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      final rest = GeraeteSchreiber.ohneZurueckgekommene(
          [importiert()], [termin()]);
      expect(rest, isEmpty);
    });

    test('auch mit anderer Schreibweise und Rand', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      final rest = GeraeteSchreiber.ohneZurueckgekommene(
          [importiert(titel: '  ZAHNARZT ')], [termin()]);
      expect(rest, isEmpty);
    });

    test('ein fremder Termin bleibt', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      final rest = GeraeteSchreiber.ohneZurueckgekommene(
          [importiert(titel: 'Spätdienst')], [termin()]);
      expect(rest, hasLength(1));
    });

    test('gleicher Titel, andere Zeit bleibt', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      final rest = GeraeteSchreiber.ohneZurueckgekommene(
          [importiert(anfang: start.add(const Duration(days: 1)))],
          [termin()]);
      expect(rest, hasLength(1));
    });

    test('ohne Ziel wird nichts ausgesiebt', () {
      // Wer nichts hinueberschreibt, hat auch nichts zurueckzubekommen -
      // und ein fremder Termin, der zufaellig gleich heisst, soll bleiben.
      final rest = GeraeteSchreiber.ohneZurueckgekommene(
          [importiert()], [termin()]);
      expect(rest, hasLength(1));
    });

    test('ein eigener Termin, der nie drueben war, siebt nichts aus',
        () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin(id: 'anderer', titel: 'Sport'));
      final rest = GeraeteSchreiber.ohneZurueckgekommene(
          [importiert()], [termin()]);
      expect(rest, hasLength(1));
    });
  });

  group('Wieder aufraeumen', () {
    test('alles, was die App drueben angelegt hat, geht weg', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin(id: 'a'));
      await GeraeteSchreiber.schreiben(termin(id: 'b'));
      expect(GeraeteSchreiber.anzahlGeschrieben, 2);

      expect(await GeraeteSchreiber.alleLoeschen(), 2);
      expect(geloescht, ['dev-1', 'dev-2']);
      expect(GeraeteSchreiber.anzahlGeschrieben, 0);
    });

    test('was drueben schon weg ist, stoert nicht', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      GeraeteSchreiber.loeschenHaken =
          (_) async => throw Exception('gibt es nicht mehr');
      expect(await GeraeteSchreiber.alleLoeschen(), 1);
      expect(GeraeteSchreiber.anzahlGeschrieben, 0);
    });

    test('danach wird wieder neu angelegt, nicht geaendert', () async {
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.alleLoeschen();
      await GeraeteSchreiber.schreiben(termin());
      expect(angelegt, hasLength(2));
      expect(geaendert, isEmpty);
    });
  });

  group('Erst nachsehen, dann anlegen', () {
    // Der Fehler, der die Doppelten machte: Exchange ersetzt die Zeile, die
    // die App angelegt hat, durch seine eigene. Die gemerkte Kennung geht
    // ins Leere, und jedes Speichern legte eine Kopie mehr an.
    setUp(() => GeraeteSchreiber.setZiel('kal-7', name: 'Privat'));

    test('steht er drueben schon, wird er geaendert statt angelegt',
        () async {
      GeraeteSchreiber.lesenHaken = (_, __, ___) async =>
          [(id: 'server-1', titel: 'Zahnarzt', start: start)];
      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(angelegt, isEmpty);
      expect(geaendert, ['server-1']);
      expect(GeraeteSchreiber.geraeteId('e1'), 'server-1');
    });

    test('der Server hat die Zeile ersetzt: keine zweite Kopie', () async {
      await GeraeteSchreiber.schreiben(termin());
      // Ab jetzt gibt es die alte Kennung nicht mehr, dafuer eine neue.
      GeraeteSchreiber.aendernHaken = (drueben, __, ___) async {
        if (drueben == 'dev-1') throw Exception('gibt es nicht mehr');
        geaendert.add(drueben);
      };
      GeraeteSchreiber.lesenHaken = (_, __, ___) async =>
          [(id: 'server-1', titel: 'Zahnarzt', start: start)];

      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(angelegt, hasLength(1), reason: 'keine neue Kopie');
      expect(geaendert, ['server-1']);
      expect(GeraeteSchreiber.geraeteId('e1'), 'server-1');
    });

    test('steht dort nur etwas anderes, wird angelegt', () async {
      GeraeteSchreiber.lesenHaken = (_, __, ___) async =>
          [(id: 'fremd', titel: 'Spätdienst', start: start)];
      await GeraeteSchreiber.schreiben(termin());
      expect(angelegt, hasLength(1));
    });

    test('ohne Leserecht wird einfach angelegt', () async {
      GeraeteSchreiber.lesenHaken =
          (_, __, ___) async => throw Exception('kein Recht');
      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(angelegt, hasLength(1));
    });
  });

  group('Doppelte wegraeumen', () {
    setUp(() => GeraeteSchreiber.setZiel('kal-7', name: 'Privat'));

    test('von drei Kopien bleibt eine stehen', () async {
      await GeraeteSchreiber.schreiben(termin());
      GeraeteSchreiber.lesenHaken = (_, __, ___) async => [
            (id: 'alt-1', titel: 'Zahnarzt', start: start),
            (id: 'dev-1', titel: 'Zahnarzt', start: start),
            (id: 'alt-2', titel: 'Zahnarzt', start: start),
          ];
      expect(await GeraeteSchreiber.doppelteAufraeumen([termin()]), 2);
      // Die aus der Tabelle bleibt: so bleibt das Aendern moeglich.
      expect(geloescht, ['alt-1', 'alt-2']);
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-1');
    });

    test('steht keine in der Tabelle, bleibt die erste', () async {
      GeraeteSchreiber.lesenHaken = (_, __, ___) async => [
            (id: 'alt-1', titel: 'Zahnarzt', start: start),
            (id: 'alt-2', titel: 'Zahnarzt', start: start),
          ];
      expect(await GeraeteSchreiber.doppelteAufraeumen([termin()]), 1);
      expect(geloescht, ['alt-2']);
      expect(GeraeteSchreiber.geraeteId('e1'), 'alt-1');
    });

    test('was nur einmal dasteht, bleibt', () async {
      GeraeteSchreiber.lesenHaken = (_, __, ___) async =>
          [(id: 'dev-1', titel: 'Zahnarzt', start: start)];
      expect(await GeraeteSchreiber.doppelteAufraeumen([termin()]), 0);
      expect(geloescht, isEmpty);
    });

    test('fremde Termine bleiben unberuehrt', () async {
      GeraeteSchreiber.lesenHaken = (_, __, ___) async => [
            (id: 'fremd-1', titel: 'Spätdienst', start: start),
            (id: 'fremd-2', titel: 'Spätdienst', start: start),
          ];
      expect(await GeraeteSchreiber.doppelteAufraeumen([termin()]), 0);
      expect(geloescht, isEmpty);
    });

    test('ohne Ziel wird nichts angefasst', () async {
      await GeraeteSchreiber.setZiel(null);
      GeraeteSchreiber.lesenHaken = (_, __, ___) async => [
            (id: 'a', titel: 'Zahnarzt', start: start),
            (id: 'b', titel: 'Zahnarzt', start: start),
          ];
      expect(await GeraeteSchreiber.doppelteAufraeumen([termin()]), 0);
      expect(geloescht, isEmpty);
    });
  });

  group('Ein Ziel je Termin', () {
    setUp(() => GeraeteSchreiber.setZiel('kal-7', name: 'Privat'));

    test('ohne eigene Wahl gilt die Vorgabe', () {
      expect(GeraeteSchreiber.folgtVorgabe('e1'), isTrue);
      expect(GeraeteSchreiber.zielFuer('e1'), 'kal-7');
    });

    test('ein eigener Kalender sticht die Vorgabe', () async {
      await GeraeteSchreiber.setZielFuer('e1', 'kal-9');
      expect(GeraeteSchreiber.zielFuer('e1'), 'kal-9');
      expect(GeraeteSchreiber.folgtVorgabe('e1'), isFalse);
      await GeraeteSchreiber.schreiben(termin());
      expect(angelegt, [('kal-9', 'Zahnarzt')]);
    });

    test('„gar nicht" laesst diesen einen weg', () async {
      await GeraeteSchreiber.setZielFuer('e1', '');
      expect(GeraeteSchreiber.zielFuer('e1'), isNull);
      expect(await GeraeteSchreiber.schreiben(termin()), isFalse);
      expect(angelegt, isEmpty);
    });

    test('„gar nicht" nimmt eine schon vorhandene Kopie wieder weg',
        () async {
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.setZielFuer('e1', '');
      expect(await GeraeteSchreiber.schreiben(termin()), isFalse);
      expect(geloescht, ['dev-1']);
      expect(GeraeteSchreiber.geraeteId('e1'), isNull);
    });

    test('ein anderer Kalender heisst umziehen, nicht kopieren', () async {
      // Die Kennung aus dem einen Kalender gilt im anderen nicht: erst dort
      // weg, dann hier neu. Sonst staende er in beiden.
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.setZielFuer('e1', 'kal-9');
      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(geloescht, ['dev-1']);
      expect(angelegt.last, ('kal-9', 'Zahnarzt'));
      expect(GeraeteSchreiber.geraeteId('e1'), 'dev-2');
    });

    test('zurueck auf Vorgabe zieht ebenfalls um', () async {
      await GeraeteSchreiber.setZielFuer('e1', 'kal-9');
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.setZielFuer('e1', null);
      await GeraeteSchreiber.schreiben(termin());
      expect(geloescht, ['dev-1']);
      expect(angelegt.last, ('kal-7', 'Zahnarzt'));
    });

    test('im selben Kalender wird nur geaendert', () async {
      await GeraeteSchreiber.setZielFuer('e1', 'kal-9');
      await GeraeteSchreiber.schreiben(termin());
      await GeraeteSchreiber.schreiben(termin(titel: 'Zahnarzt, später'));
      expect(geloescht, isEmpty);
      expect(angelegt, hasLength(1));
      expect(geaendert, ['dev-1']);
    });

    test('alle auf einmal gehen jeder in seinen Kalender', () async {
      await GeraeteSchreiber.setZielFuer('b', 'kal-9');
      await GeraeteSchreiber.setZielFuer('c', '');
      final zahl = await GeraeteSchreiber.alleSchreiben(
          [termin(id: 'a'), termin(id: 'b'), termin(id: 'c')]);
      expect(zahl, 2);
      expect(angelegt.map((e) => e.$1), ['kal-7', 'kal-9']);
    });

    test('die Wahl ueberlebt einen Neustart', () async {
      await GeraeteSchreiber.setZielFuer('e1', 'kal-9');
      GeraeteSchreiber.resetForTesting();
      await GeraeteSchreiber.load();
      expect(GeraeteSchreiber.zielFuer('e1'), 'kal-9');
    });

    test('auch ohne Vorgabe geht ein Termin mit eigener Wahl hinueber',
        () async {
      // Wer gar keine Vorgabe setzt, aber einen einzelnen Termin
      // hinueberschreiben will, soll das koennen.
      await GeraeteSchreiber.setZiel(null);
      await GeraeteSchreiber.setZielFuer('e1', 'kal-9');
      expect(await GeraeteSchreiber.schreiben(termin()), isTrue);
      expect(angelegt, [('kal-9', 'Zahnarzt')]);
    });

    test('aufgeraeumt wird in jedem Kalender, in den etwas geht', () async {
      await GeraeteSchreiber.setZielFuer('b', 'kal-9');
      GeraeteSchreiber.lesenHaken = (kalender, __, ___) async => [
            (id: '$kalender-1', titel: 'Zahnarzt', start: start),
            (id: '$kalender-2', titel: 'Zahnarzt', start: start),
          ];
      final zahl = await GeraeteSchreiber.doppelteAufraeumen(
          [termin(id: 'a'), termin(id: 'b')]);
      expect(zahl, 2, reason: 'in beiden Kalendern je eine zu viel');
      expect(geloescht, ['kal-7-2', 'kal-9-2']);
    });
  });
}
