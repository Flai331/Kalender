import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/ics_source.dart';
import 'package:kalender/services/ics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Knopf „Aktualisieren" in der Kalenderansicht muss sagen, was wirklich
/// herauskam. Ein Kalender, der nicht antwortet, sieht sonst aus wie einer
/// ohne Termine — und das ist genau der Unterschied zwischen „heute nichts
/// vor" und „das Netz war weg".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const einTermin = '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:abc-1
SUMMARY:Zahnarzt
DTSTART:20260310T090000Z
DTEND:20260310T100000Z
END:VEVENT
END:VCALENDAR''';

  const leer = '''BEGIN:VCALENDAR
VERSION:2.0
END:VCALENDAR''';

  late Directory ordner;
  late File datei;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    IcsService.pufferLeeren();
    ordner = await Directory.systemTemp.createTemp('ics_aktual');
    datei = File('${ordner.path}/kalender.ics');
    await datei.writeAsString(einTermin);
  });

  tearDown(() async {
    if (ordner.existsSync()) await ordner.delete(recursive: true);
  });

  group('Abruf mit Fehlern', () {
    test('was antwortet, zählt nicht als Fehler', () async {
      await IcsService.addFile(datei.path, 'Arbeit');
      final abruf = await IcsService.abrufen();
      expect(abruf.fehler, isEmpty);
      expect(abruf.events, hasLength(1));
    });

    test('ein stummer Kalender steht im Ergebnis', () async {
      await IcsService.addFile('${ordner.path}/gibtsnicht.ics', 'Dienstplan');
      final abruf = await IcsService.abrufen();
      expect(abruf.events, isEmpty);
      expect(abruf.fehler.map((s) => s.name), ['Dienstplan']);
    });

    test('der eine stumm, der andere liefert trotzdem', () async {
      // Vorher verschluckte fetchEvents beides gleich: eine leere Liste.
      await IcsService.addFile(datei.path, 'Arbeit');
      await IcsService.addFile('${ordner.path}/weg.ics', 'Dienstplan');

      final abruf = await IcsService.abrufen();
      expect(abruf.events.map((e) => e.title), ['Zahnarzt']);
      expect(abruf.fehler.map((s) => s.name), ['Dienstplan']);
    });

    test('leer, aber gültig ist kein Fehler', () async {
      // „Diese Woche nichts vor" ist eine Antwort, keine Stille.
      final leere = File('${ordner.path}/leer.ics');
      await leere.writeAsString(leer);
      await IcsService.addFile(leere.path, 'Ferien');

      final abruf = await IcsService.abrufen();
      expect(abruf.events, isEmpty);
      expect(abruf.fehler, isEmpty);
    });

    test('ein ausgeblendeter Kalender gilt nicht als stumm', () async {
      // Er wurde gar nicht erst gefragt.
      final quelle =
          await IcsService.addFile('${ordner.path}/weg.ics', 'Dienstplan');
      await IcsService.saveSources([quelle.copyWith(visible: false)]);

      final abruf = await IcsService.abrufen();
      expect(abruf.fehler, isEmpty);
    });

    test('ohne Kalender gibt es nichts zu melden', () async {
      final abruf = await IcsService.abrufen();
      expect(abruf.events, isEmpty);
      expect(abruf.fehler, isEmpty);
    });

    test('fetchEvents liefert weiter nur die Termine', () async {
      await IcsService.addFile(datei.path, 'Arbeit');
      expect(await IcsService.fetchEvents(), hasLength(1));
    });
  });

  group('Wie ein Kalender in der Meldung heißt', () {
    test('sein Name', () {
      const q = IcsSource(id: '1', name: 'Dienstplan', url: 'https://x/a.ics');
      expect(IcsService.quellenName(q), 'Dienstplan');
    });

    test('ohne Namen nur der Host, nie der Pfad', () {
      // Eine Abo-Adresse traegt oft ein Geheimnis im Pfad. Das gehoert in
      // keine Meldung, die man jemandem ueber die Schulter zeigt.
      const q = IcsSource(
          id: '1',
          name: '  ',
          url: 'https://outlook.office365.com/owa/calendar/geheim123/x.ics');
      final text = IcsService.quellenName(q);
      expect(text, 'outlook.office365.com');
      expect(text, isNot(contains('geheim123')));
    });

    test('eine Datei ohne Namen heißt Datei', () {
      const q = IcsSource(
          id: '1', name: '', url: '/pfad/zur/datei.ics', isFile: true);
      expect(IcsService.quellenName(q), 'Datei');
    });
  });

  group('Der Puffer', () {
    test('ein zweiter Abruf kommt aus dem Puffer', () async {
      // Darum geht es: vorher lud jeder Wochenwechsel alle Abonnements
      // wieder aus dem Netz, und solange stand die Woche leer da.
      await IcsService.addFile(datei.path, 'Arbeit');
      expect((await IcsService.abrufen()).events, hasLength(1));

      // Die Datei verschwindet — der Puffer gilt trotzdem weiter.
      await datei.delete();
      expect((await IcsService.abrufen()).events, hasLength(1));
    });

    test('eine Änderung an den Kalendern wirft ihn weg', () async {
      // Sonst stünde ein ausgeblendeter Kalender noch eine Viertelstunde
      // in der Woche, und ein neuer käme erst später dazu.
      await IcsService.addFile(datei.path, 'Arbeit');
      expect(await IcsService.gepufferteEvents(), hasLength(1));

      await IcsService.saveSources([]);
      expect(await IcsService.gepufferteEvents(), isEmpty);
    });

    test('pufferVeralten holt neu, lässt den Stummen aber stehen',
        () async {
      await IcsService.addFile(datei.path, 'Arbeit');
      expect((await IcsService.abrufen()).events, hasLength(1));

      // Die Datei ist weg, der Kalender bleibt in der Liste: genau der
      // Fall, in dem ein Kalender gerade nicht antwortet.
      await datei.delete();
      IcsService.pufferVeralten();
      final zweiter = await IcsService.abrufen();
      expect(zweiter.fehler.map((s) => s.name), ['Arbeit']);
      expect(zweiter.events, hasLength(1),
          reason: 'der letzte Stand eines stummen Kalenders bleibt stehen');
    });

    test('pufferLeeren wirft auch den letzten Stand weg', () async {
      await IcsService.addFile(datei.path, 'Arbeit');
      expect((await IcsService.abrufen()).events, hasLength(1));

      await datei.delete();
      IcsService.pufferLeeren();
      final zweiter = await IcsService.abrufen();
      expect(zweiter.fehler, hasLength(1));
      expect(zweiter.events, isEmpty);
    });

    test('letzterStand gibt es erst nach dem ersten Abruf', () async {
      expect(IcsService.letzterStand, isNull);
      await IcsService.addFile(datei.path, 'Arbeit');
      await IcsService.abrufen();
      expect(IcsService.letzterStand?.events, hasLength(1));
      expect(IcsService.pufferAlter, lessThan(const Duration(seconds: 5)));
    });
  });
}
