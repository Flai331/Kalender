import 'package:device_calendar_plus/device_calendar_plus.dart' as dc;
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/ics_source.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/services/geraete_kalender_service.dart';
import 'package:kalender/services/geraete_schreiber.dart';
import 'package:kalender/services/ics_service.dart';
import 'package:kalender/services/travel_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Die Kalender des Handys.
///
/// Bisher kannte die App nur Abos aus dem Netz. Was im Google- oder
/// Samsung-Kalender des Handys steht, lag daneben — man sah es in der App
/// nicht, und für die Anfahrt zählte es schon gar nicht. Jetzt ist so ein
/// Kalender eine Quelle wie jede andere: dieselbe Farbe, dasselbe
/// Ausblenden, dasselbe „nur zur Info" und dieselbe gerechnete Fahrzeit.
///
/// Gelesen wird nur. Kein Test hier schreibt in den Kalender des Handys,
/// und die App kann es auch nicht.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    GeraeteKalenderService.haekenZurueck();
  });

  tearDown(GeraeteKalenderService.haekenZurueck);

  IcsSource quelle({int? farbe, bool infoOnly = false, String id = 'q1'}) =>
      IcsSource(
        id: id,
        name: 'Handy',
        url: GeraeteKalenderService.urlFuer('7'),
        color: farbe,
        infoOnly: infoOnly,
      );

  dc.Event handyTermin({
    String eventId = 'serie-1',
    String instanceId = 'serie-1/0',
    String title = 'Zahnarzt',
    String? description,
    String? location,
    DateTime? start,
    DateTime? ende,
    bool ganztags = false,
    dc.EventStatus status = dc.EventStatus.confirmed,
  }) {
    final s = start ?? DateTime(2026, 3, 10, 9);
    return dc.Event(
      eventId: eventId,
      instanceId: instanceId,
      calendarId: '7',
      title: title,
      description: description,
      location: location,
      startDate: s,
      endDate: ende ?? s.add(const Duration(hours: 1)),
      isAllDay: ganztags,
      availability: dc.EventAvailability.busy,
      status: status,
      isRecurring: false,
    );
  }

  /// Ein Termin, der wirklich bevorsteht — sonst ist er für den
  /// Fahrtplaner ohnehin kein Kandidat.
  DateTime bald() => DateTime.now().add(const Duration(hours: 2));

  group('Ein Termin des Handys wird ein Termin der App', () {
    test('Titel, Beschreibung und Zeiten kommen an', () {
      final e = GeraeteKalenderService.ausEvent(
        handyTermin(
            description: 'Kontrolle', start: DateTime(2026, 3, 10, 9, 30)),
        quelle(),
      )!;
      expect(e.title, 'Zahnarzt');
      expect(e.description, 'Kontrolle');
      expect(e.startTime, DateTime(2026, 3, 10, 9, 30));
      expect(e.endTime, DateTime(2026, 3, 10, 10, 30));
    });

    test('der Ort wird zur Adresse — daraus rechnet die App die Fahrzeit',
        () {
      final e = GeraeteKalenderService.ausEvent(
        handyTermin(location: 'Bahnhofstr. 5, 28195 Bremen'),
        quelle(),
      )!;
      expect(e.address, 'Bahnhofstr. 5, 28195 Bremen');
    });

    test('ohne Ort bleibt die Adresse leer', () {
      for (final ort in [null, '', '   ']) {
        final e = GeraeteKalenderService.ausEvent(
            handyTermin(location: ort), quelle())!;
        expect(e.address, isNull, reason: 'Ort: "$ort"');
      }
    });

    test('ein abgesagter Termin faellt weg', () {
      expect(
        GeraeteKalenderService.ausEvent(
            handyTermin(status: dc.EventStatus.canceled), quelle()),
        isNull,
      );
      // Die anderen Zustände bleiben drin: „unbestätigt" ist kein „abgesagt".
      for (final s in [
        dc.EventStatus.confirmed,
        dc.EventStatus.tentative,
        dc.EventStatus.none,
      ]) {
        expect(
          GeraeteKalenderService.ausEvent(handyTermin(status: s), quelle()),
          isNotNull,
          reason: s.name,
        );
      }
    });

    test('ein Termin ohne Dauer bekommt eine Stunde', () {
      final s = DateTime(2026, 3, 10, 9);
      final e = GeraeteKalenderService.ausEvent(
          handyTermin(start: s, ende: s), quelle())!;
      expect(e.endTime, DateTime(2026, 3, 10, 10));
    });

    test('ohne Titel steht „Kein Titel" da', () {
      final e = GeraeteKalenderService.ausEvent(
          handyTermin(title: '   '), quelle())!;
      expect(e.title, 'Kein Titel');
    });

    test('ganztaegig bleibt ganztaegig', () {
      final e = GeraeteKalenderService.ausEvent(
          handyTermin(ganztags: true), quelle())!;
      expect(e.isAllDay, isTrue);
    });

    test('Farbe, Quelle und „nur zur Info" kommen vom Kalender', () {
      final e = GeraeteKalenderService.ausEvent(
          handyTermin(), quelle(farbe: 0xFF112233, infoOnly: true))!;
      expect(e.calendarColor, 0xFF112233);
      expect(e.icsSourceId, 'q1');
      expect(e.infoOnly, isTrue);
      // „ics" heißt in dieser App: importiert. Daran hängt, dass die App
      // den Termin nicht als eigenen behandelt.
      expect(e.source, 'ics');
      expect(TravelService.storesOwnTimes(e), isFalse);
    });

    test('jede Wiederholung ist ein eigener Termin, die Serie bleibt eine',
        () {
      final erste = GeraeteKalenderService.ausEvent(
          handyTermin(instanceId: 'serie-1/0'), quelle())!;
      final zweite = GeraeteKalenderService.ausEvent(
          handyTermin(
              instanceId: 'serie-1/1',
              start: DateTime(2026, 3, 17, 9)),
          quelle())!;
      expect(erste.id, isNot(zweite.id));
      // Beide hängen an derselben Serie: eine Zeit, die man dort einstellt,
      // gilt für alle Vorkommen.
      expect(TravelService.seriesKeyOf(erste),
          TravelService.seriesKeyOf(zweite));
      expect(TravelService.seriesKeyOf(erste), 'ics:serie-1');
    });

    test('mit Ort ist er ein Kandidat fuer die Fahrzeit, ohne nicht', () {
      final mit = GeraeteKalenderService.ausEvent(
          handyTermin(location: 'Domshof 1, Bremen', start: bald()),
          quelle())!;
      final ohne = GeraeteKalenderService.ausEvent(
          handyTermin(instanceId: 'serie-2/0', start: bald()), quelle())!;
      final liste = Fahrtplaner.kandidaten(
        events: [mit, ohne],
        todos: const <Todo>[],
        now: DateTime.now(),
      );
      expect(liste.map((k) => k.id), [mit.id]);
      expect(liste.single.adresse, 'Domshof 1, Bremen');
    });
  });

  group('Die eigenen kommen nicht zurueck', () {
    test('was die App hinuebergeschrieben hat, wird uebersprungen',
        () async {
      // Wer in denselben Kalender schreibt, den er abonniert hat, saehe
      // seine Termine sonst doppelt: einmal als eigenen, einmal als
      // importierten.
      GeraeteSchreiber.resetForTesting();
      await GeraeteSchreiber.setZiel('kal-7', name: 'Privat');
      GeraeteSchreiber.anlegenHaken = (_, __, ___) async => 'dev-eigen';
      addTearDown(GeraeteSchreiber.resetForTesting);
      await GeraeteSchreiber.schreiben(CalendarEvent(
        id: 'e1',
        title: 'Zahnarzt',
        startTime: DateTime(2026, 3, 10, 9),
        endTime: DateTime(2026, 3, 10, 10),
      ));

      GeraeteKalenderService.eventsHaken = (von, bis, kalender) async => [
            handyTermin(eventId: 'dev-eigen', instanceId: 'dev-eigen'),
            handyTermin(eventId: 'dev-fremd', instanceId: 'dev-fremd'),
          ];
      final a = await GeraeteKalenderService.events(quelle());
      expect(a.events.map((e) => e.outlookEventId), ['dev-fremd']);
    });
  });

  group('Doppelte Vorkommen', () {
    // Auf dem Handy des Benutzers kamen Serien-Termine mehrfach an: ein
    // Kalender, mehrere gleiche Blöcke am selben Platz, in derselben Farbe.
    // Android gibt dieselbe Wiederholung unter Umständen doppelt heraus.
    test('dieselbe Zeile zweimal zaehlt einmal', () async {
      GeraeteKalenderService.eventsHaken = (von, bis, kalender) async => [
            handyTermin(instanceId: 'serie-1@100'),
            handyTermin(instanceId: 'serie-1@100'),
          ];
      final a = await GeraeteKalenderService.events(quelle());
      expect(a.events, hasLength(1));
    });

    test('ein einzeln geaendertes Vorkommen daneben zaehlt auch einmal',
        () async {
      // Gleicher Titel, gleiche Zeit, eigene Kennung — so kommt ein
      // abgetrenntes Vorkommen aus dem Kalenderspeicher.
      GeraeteKalenderService.eventsHaken = (von, bis, kalender) async => [
            handyTermin(instanceId: 'serie-1@100'),
            handyTermin(eventId: 'extra-7', instanceId: 'extra-7'),
          ];
      final a = await GeraeteKalenderService.events(quelle());
      expect(a.events, hasLength(1));
    });

    test('verschiedene Termine bleiben verschieden', () async {
      final s = DateTime(2026, 3, 10, 9);
      GeraeteKalenderService.eventsHaken = (von, bis, kalender) async => [
            handyTermin(instanceId: 'a', start: s),
            // Andere Uhrzeit.
            handyTermin(
                instanceId: 'b',
                start: s.add(const Duration(hours: 2))),
            // Anderer Titel zur selben Zeit.
            handyTermin(instanceId: 'c', title: 'Sport', start: s),
            // Andere Dauer.
            handyTermin(
                instanceId: 'd',
                start: s,
                ende: s.add(const Duration(hours: 3))),
          ];
      final a = await GeraeteKalenderService.events(quelle());
      expect(a.events, hasLength(4));
    });

    test('die Reihenfolge bleibt, der erste gewinnt', () {
      final s = DateTime(2026, 3, 10, 9);
      final liste = GeraeteKalenderService.ohneDoppelte([
        GeraeteKalenderService.ausEvent(
            handyTermin(instanceId: 'erst', location: 'Bremen', start: s),
            quelle())!,
        GeraeteKalenderService.ausEvent(
            handyTermin(instanceId: 'zweit', start: s), quelle())!,
      ]);
      expect(liste, hasLength(1));
      // Der erste trug die Adresse — die soll nicht verlorengehen.
      expect(liste.single.address, 'Bremen');
    });

    test('ueber zwei Kalender hinweg wird nichts zusammengeworfen', () {
      final s = DateTime(2026, 3, 10, 9);
      final eigen = GeraeteKalenderService.ausEvent(
          handyTermin(instanceId: 'x', start: s), quelle(id: 'q1'))!;
      final fremd = GeraeteKalenderService.ausEvent(
          handyTermin(instanceId: 'y', start: s), quelle(id: 'q2'))!;
      // Jeder Kalender wird einzeln geholt, also auch einzeln entdoppelt.
      expect(GeraeteKalenderService.ohneDoppelte([eigen]), hasLength(1));
      expect(GeraeteKalenderService.ohneDoppelte([fremd]), hasLength(1));
    });
  });

  group('Die Adresse eines Geraetekalenders', () {
    test('`device:` hin und zurueck', () {
      expect(GeraeteKalenderService.urlFuer('42'), 'device:42');
      expect(GeraeteKalenderService.kalenderIdAus('device:42'), '42');
      expect(
          GeraeteKalenderService.kalenderIdAus(
              GeraeteKalenderService.urlFuer('abc/1')),
          'abc/1');
    });

    test('ein Abo ist kein Kalender des Handys', () {
      bool ist(String url) => GeraeteKalenderService.istGeraet(
          IcsSource(id: 'x', name: 'x', url: url));
      expect(ist('device:7'), isTrue);
      expect(ist('https://outlook.live.com/kalender.ics'), isFalse);
      expect(ist('/sdcard/kalender.ics'), isFalse);
      expect(ist(''), isFalse);
    });

    test('geraeteIds nennt nur die Kalender des Handys', () {
      final ids = IcsService.geraeteIds([
        quelle(),
        IcsSource(id: 'q2', name: 'Abo', url: 'https://example.org/a.ics'),
        IcsSource(id: 'q3', name: 'Handy 2', url: 'device:9'),
      ]);
      expect(ids, {'7', '9'});
    });
  });

  group('Was aus dem Kalenderspeicher kommt', () {
    test('die Termine kommen, und der Abruf gilt als geglueckt', () async {
      GeraeteKalenderService.eventsHaken =
          (von, bis, kalender) async => [handyTermin(location: 'Bremen')];
      final a = await GeraeteKalenderService.events(quelle());
      expect(a.ok, isTrue);
      expect(a.events.single.address, 'Bremen');
    });

    test('nur der gewaehlte Kalender wird gelesen, und das in einem Fenster',
        () async {
      DateTime? von;
      DateTime? bis;
      List<String>? ids;
      GeraeteKalenderService.eventsHaken = (v, b, k) async {
        von = v;
        bis = b;
        ids = k;
        return const <dc.Event>[];
      };
      final vorher = DateTime.now();
      await GeraeteKalenderService.events(quelle());
      expect(ids, ['7']);
      // Ein Abo bringt alles mit, der Kalenderspeicher muss gefragt werden.
      expect(von!.isBefore(vorher.subtract(const Duration(days: 179))),
          isTrue);
      expect(bis!.isAfter(vorher.add(const Duration(days: 399))), isTrue);
    });

    test('antwortet er nicht, ist der Abruf nicht geglueckt', () async {
      GeraeteKalenderService.eventsHaken =
          (von, bis, kalender) async => throw Exception('kein Recht');
      final a = await GeraeteKalenderService.events(quelle());
      expect(a.ok, isFalse);
      expect(a.events, isEmpty);
    });

    test('eine Liste, die nicht kommt, sprengt die Einstellungen nicht',
        () async {
      GeraeteKalenderService.kalenderHaken =
          () async => throw Exception('kein Recht');
      expect(await GeraeteKalenderService.kalender(), isEmpty);
    });

    test('die Kalender kommen mit Name, Farbe und Konto', () async {
      GeraeteKalenderService.kalenderHaken = () async => const [
            dc.Calendar(
              id: '7',
              name: 'Privat',
              colorHex: '#3366FF',
              readOnly: false,
              accountName: 'wer@example.org',
              hidden: true,
            ),
            dc.Calendar(id: '8', name: '  ', readOnly: true),
          ];
      final liste = await GeraeteKalenderService.kalender();
      expect(liste.first.name, 'Privat');
      expect(liste.first.farbe, 0xFF3366FF);
      expect(liste.first.konto, 'wer@example.org');
      // Auf dem Handy ausgeblendete bleiben in der Auswahl — sonst suchte
      // man sie hier vergebens.
      expect(liste.first.versteckt, isTrue);
      expect(liste.first.nurLesen, isFalse);
      // Ein Kalender ohne Namen heißt wenigstens irgendwie.
      expect(liste.last.name, 'Kalender');
      expect(liste.last.farbe, isNull);
      expect(liste.last.nurLesen, isTrue);
    });
  });

  group('Der Abruf holt ihn wie jeden anderen Kalender', () {
    test('ein aufgenommener Kalender des Handys ist beim Abruf dabei',
        () async {
      final neu = await IcsService.addGeraet('7', 'Privat', farbe: 0xFF00FF00);
      expect(neu.url, 'device:7');
      GeraeteKalenderService.eventsHaken = (von, bis, kalender) async =>
          [handyTermin(location: 'Domshof 1', title: 'Friseur')];

      final abruf = await IcsService.abrufen();
      expect(abruf.fehler, isEmpty);
      final e = abruf.events.single;
      expect(e.title, 'Friseur');
      expect(e.address, 'Domshof 1');
      expect(e.calendarColor, 0xFF00FF00);
      expect(e.icsSourceId, neu.id);
    });

    test('ein ausgeblendeter wird gar nicht erst gelesen', () async {
      final neu = await IcsService.addGeraet('7', 'Privat');
      await IcsService.saveSources(
          [neu.copyWith(visible: false)]);
      var gefragt = false;
      GeraeteKalenderService.eventsHaken = (von, bis, kalender) async {
        gefragt = true;
        return [handyTermin()];
      };
      final abruf = await IcsService.abrufen();
      expect(gefragt, isFalse);
      expect(abruf.events, isEmpty);
    });

    test('antwortet er nicht, steht sein Name in der Meldung', () async {
      await IcsService.addGeraet('7', 'Privat');
      GeraeteKalenderService.eventsHaken =
          (von, bis, kalender) async => throw Exception('kein Recht');
      final abruf = await IcsService.abrufen();
      expect(abruf.fehler.map(IcsService.quellenName), ['Privat']);
    });

    test('ohne Namen heisst er nicht „device:7"', () async {
      expect(
        IcsService.quellenName(
            IcsSource(id: 'x', name: '  ', url: 'device:7')),
        'Handy-Kalender',
      );
    });
  });

  group('Die Farbe vom Handy', () {
    test('sechs Stellen bekommen volle Deckkraft', () {
      expect(GeraeteKalenderService.farbeAus('#3366FF'), 0xFF3366FF);
      expect(GeraeteKalenderService.farbeAus('3366ff'), 0xFF3366FF);
    });

    test('acht Stellen bleiben, wie sie sind', () {
      expect(GeraeteKalenderService.farbeAus('#803366FF'), 0x803366FF);
    });

    test('Unsinn gibt keine Farbe', () {
      for (final hex in [null, '', 'blau', '#12', '#1234567']) {
        expect(GeraeteKalenderService.farbeAus(hex), isNull,
            reason: 'hex: "$hex"');
      }
    });
  });

  group('Das Recht, die Kalender zu lesen', () {
    test('erteilt, ungefragt, abgelehnt', () async {
      final erwartet = {
        dc.CalendarPermissionStatus.granted: Kalenderrecht.da,
        dc.CalendarPermissionStatus.notDetermined: Kalenderrecht.ungefragt,
        dc.CalendarPermissionStatus.denied: Kalenderrecht.nein,
        dc.CalendarPermissionStatus.restricted: Kalenderrecht.nein,
        // Nur schreiben zu dürfen nützt beim Lesen nichts.
        dc.CalendarPermissionStatus.writeOnly: Kalenderrecht.nein,
      };
      for (final e in erwartet.entries) {
        GeraeteKalenderService.rechtStandHaken = () async => e.key;
        GeraeteKalenderService.rechtHolenHaken = () async => e.key;
        expect(await GeraeteKalenderService.rechtStand(), e.value,
            reason: e.key.name);
        expect(await GeraeteKalenderService.rechtHolen(), e.value,
            reason: e.key.name);
      }
    });

    test('wenn die Frage selbst scheitert, gilt sie als abgelehnt', () async {
      GeraeteKalenderService.rechtHolenHaken =
          () async => throw Exception('kein Android');
      expect(await GeraeteKalenderService.rechtHolen(), Kalenderrecht.nein);
    });
  });
}
