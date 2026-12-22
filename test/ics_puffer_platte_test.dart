import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/ics_source.dart';
import 'package:kalender/services/ics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Nach jedem Start stand die Woche leer da, bis die Abonnements
/// geantwortet hatten. Der letzte Abruf liegt jetzt auf der Platte: er wird
/// sofort gezeigt und ersetzt, sobald der neue da ist.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const einTermin = '''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:abc-1
SUMMARY:Zahnarzt
DTSTART:20991110T090000Z
DTEND:20991110T100000Z
END:VEVENT
END:VCALENDAR''';

  late Directory ordner;
  late File datei;
  File puffer() =>
      File('${ordner.path}/${IcsService.pufferDateiname}');

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    IcsService.pufferLeeren();
    ordner = await Directory.systemTemp.createTemp('ics_platte');
    IcsService.pufferOrdner = ordner;
    datei = File('${ordner.path}/kalender.ics');
    await datei.writeAsString(einTermin);
  });

  tearDown(() async {
    IcsService.pufferOrdner = null;
    IcsService.pufferLeeren();
    if (ordner.existsSync()) await ordner.delete(recursive: true);
  });

  test('nach dem Abruf liegt der Stand auf der Platte', () async {
    await IcsService.addFile(datei.path, 'Arbeit');
    await IcsService.abrufen();
    await IcsService.pufferSichern();
    expect(puffer().existsSync(), isTrue);
    final roh = jsonDecode(await puffer().readAsString()) as Map;
    expect((roh['events'] as List), hasLength(1));
    expect(roh['stand'], isA<String>());
  });

  test('beim Start kommt er zurück, ohne zu fragen', () async {
    await IcsService.addFile(datei.path, 'Arbeit');
    await IcsService.abrufen();
    await IcsService.pufferSichern();

    // Wie nach einem Neustart: nichts im Speicher, nur die Datei.
    IcsService.pufferLeeren();
    expect(IcsService.letzterStand, isNull);
    await IcsService.pufferLaden();
    expect(IcsService.letzterStand?.events.single.title, 'Zahnarzt');
  });

  test('die Farbe des Kalenders kommt mit', () async {
    // toJson speichert sie nicht — in der Datenbank hängt sie am Kalender.
    // Ohne sie stünden nach einem Start alle Abo-Termine grau da.
    final quelle = await IcsService.addFile(datei.path, 'Arbeit');
    final sources = await IcsService.getSources();
    await IcsService.saveSources([
      for (final s in sources)
        if (s.id == quelle.id) s.copyWith(color: 0xFFE2C200) else s,
    ]);
    await IcsService.abrufen();
    await IcsService.pufferSichern();

    IcsService.pufferLeeren();
    await IcsService.pufferLaden();
    expect(IcsService.letzterStand?.events.single.calendarColor, 0xFFE2C200);
  });

  test('ein entfernter Kalender kommt nicht wieder', () async {
    await IcsService.addFile(datei.path, 'Arbeit');
    await IcsService.abrufen();
    await IcsService.pufferSichern();

    // Zwischen zwei Starts entfernt: ohne diese Prüfung stünde sein
    // Dienstplan nach dem nächsten Start wieder in der Woche.
    await IcsService.saveSources(const <IcsSource>[]);
    IcsService.pufferLeeren();
    await IcsService.pufferLaden();
    expect(IcsService.letzterStand?.events ?? const [], isEmpty);
  });

  test('eine kaputte Datei stört den Start nicht', () async {
    await puffer().writeAsString('{kein json');
    await IcsService.pufferLaden();
    expect(IcsService.letzterStand, isNull);
  });

  test('ohne Datei passiert nichts', () async {
    await IcsService.pufferLaden();
    expect(IcsService.letzterStand, isNull);
  });

  test('ein Stand im Speicher wird nicht überschrieben', () async {
    await IcsService.addFile(datei.path, 'Arbeit');
    await IcsService.abrufen();
    await IcsService.pufferSichern();
    // Jetzt steht etwas anderes im Speicher — das gilt.
    await datei.writeAsString('''BEGIN:VCALENDAR
VERSION:2.0
END:VCALENDAR''');
    IcsService.pufferVeralten();
    await IcsService.abrufen();
    await IcsService.pufferLaden();
    expect(IcsService.letzterStand?.events ?? const [], isEmpty);
  });

  test('was lange vorbei ist, wird nicht gesichert', () async {
    await datei.writeAsString('''BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:alt-1
SUMMARY:Lange vorbei
DTSTART:20200310T090000Z
DTEND:20200310T100000Z
END:VEVENT
END:VCALENDAR''');
    await IcsService.addFile(datei.path, 'Arbeit');
    await IcsService.abrufen();
    await IcsService.pufferSichern();
    final roh = jsonDecode(await puffer().readAsString()) as Map;
    expect(roh['events'], isEmpty);
  });
}
