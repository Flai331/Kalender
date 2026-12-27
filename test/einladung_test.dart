import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/einladung.dart';

/// „Zum Kalender hinzufügen" aus einer anderen App.
void main() {
  final jetzt = DateTime(2026, 12, 26, 6, 12);

  group('Was die andere App schickt', () {
    test('wird zum ausgefuellten Formular', () {
      final v = Einladung.vorlageAus({
        'titel': 'ICE 1073 nach München',
        'ort': 'Bremen Hbf',
        'beschreibung': 'Gl. 5',
        'von': DateTime(2026, 12, 26, 6, 40).millisecondsSinceEpoch,
        'bis': DateTime(2026, 12, 26, 7, 35).millisecondsSinceEpoch,
        'ganztag': false,
      }, jetzt);
      expect(v.title, 'ICE 1073 nach München');
      expect(v.address, 'Bremen Hbf');
      expect(v.description, 'Gl. 5');
      expect(v.startTime, DateTime(2026, 12, 26, 6, 40));
      expect(v.endTime, DateTime(2026, 12, 26, 7, 35));
      expect(v.id, isEmpty, reason: 'gespeichert ist noch nichts');
    });

    test('ohne Zeiten: die naechste halbe Stunde, eine Stunde lang', () {
      final v = Einladung.vorlageAus({'titel': 'Treffen'}, jetzt);
      expect(v.startTime, DateTime(2026, 12, 26, 6, 30));
      expect(v.endTime, DateTime(2026, 12, 26, 7, 30));

      final spaet = Einladung.vorlageAus(
          const {}, DateTime(2026, 12, 26, 6, 45));
      expect(spaet.startTime, DateTime(2026, 12, 26, 7, 0));
      expect(spaet.title, isEmpty,
          reason: 'lieber ein leeres Formular als gar nichts');
    });

    test('ganztaegig kommt mit', () {
      final v = Einladung.vorlageAus({
        'titel': 'Urlaub',
        'von': DateTime(2026, 12, 28).millisecondsSinceEpoch,
        'ganztag': true,
      }, jetzt);
      expect(v.isAllDay, isTrue);
    });

    test('eine .ics-Datei wird gelesen', () {
      const ics = '''
BEGIN:VCALENDAR
VERSION:2.0
BEGIN:VEVENT
UID:1@db.de
SUMMARY:ICE 1073 Bremen - Osnabrück
LOCATION:Bremen Hbf
DTSTART:20261226T064000
DTEND:20261226T073500
END:VEVENT
END:VCALENDAR
''';
      final v = Einladung.vorlageAus(const {'ics': ics}, jetzt);
      expect(v.title, 'ICE 1073 Bremen - Osnabrück');
      expect(v.startTime, DateTime(2026, 12, 26, 6, 40));
      expect(v.endTime, DateTime(2026, 12, 26, 7, 35));
    });

    test('eine kaputte .ics-Datei wirft nicht', () {
      final v = Einladung.vorlageAus(const {'ics': 'kein Kalender'}, jetzt);
      expect(v.startTime, isNotNull,
          reason: 'dann eben ein leeres Formular');
    });
  });

  group('Damit die App in der Auswahl steht', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

    test('meldet sie dieselben Aktionen an wie Outlook', () {
      expect(manifest.contains('android.intent.action.INSERT'), isTrue);
      expect(manifest.contains('android.intent.action.INSERT_OR_EDIT'), isTrue);
      expect(manifest.contains('vnd.android.cursor.dir/event'), isTrue,
          reason: 'ohne den Typ fragt Android die App gar nicht erst');
    });

    test('und nimmt auch .ics-Dateien an', () {
      expect(manifest.contains('text/calendar'), isTrue);
    });

    test('auch die alten und ausgedachten Typen', () {
      // Kaum ein Dienst schickt denselben Typ.
      for (final typ in [
        'text/x-vcalendar',
        'application/ics',
        'application/x-ics',
      ]) {
        expect(manifest.contains(typ), isTrue, reason: typ);
      }
    });

    test('und eine Datei, die nur auf .ics endet', () {
      // Ein Browser-Download gibt oft gar keinen Typ mit. Ohne diesen
      // Filter stand die App bei genau den Dateien nicht in der Auswahl,
      // die man von Hand öffnet — und ohne Auswahl gibt es kein „Immer".
      expect(manifest.contains(r'android:pathPattern=".*\\.ics"'), isTrue);
      expect(manifest.contains('android:scheme="content"'), isTrue);
      expect(manifest.contains('android:scheme="file"'), isTrue);
    });
  });

  group('Eine Datei mit mehreren Terminen', () {
    String datei(List<String> titel) {
      final b = StringBuffer('BEGIN:VCALENDAR\r\nVERSION:2.0\r\n');
      for (var i = 0; i < titel.length; i++) {
        b.write('BEGIN:VEVENT\r\n'
            'UID:u$i\r\n'
            'SUMMARY:${titel[i]}\r\n'
            'DTSTART:2026122${i + 1}T090000\r\n'
            'DTEND:2026122${i + 1}T100000\r\n'
            'END:VEVENT\r\n');
      }
      b.write('END:VCALENDAR\r\n');
      return b.toString();
    }

    test('wird ganz gelesen, nicht nur der erste', () {
      final alle = Einladung.termineAus({'ics': datei(['Hin', 'Zurueck'])});
      expect(alle.length, 2);
      expect(alle.map((e) => e.title), containsAll(['Hin', 'Zurueck']));
    });

    test('ein einzelner Termin bleibt ein einzelner', () {
      expect(Einladung.termineAus({'ics': datei(['Hin'])}).length, 1);
    });

    test('ohne Datei ist die Liste leer', () {
      expect(Einladung.termineAus({'titel': 'Treffen'}), isEmpty);
      expect(Einladung.termineAus({'ics': '   '}), isEmpty);
    });

    test('kaputtes ICS wirft nicht', () {
      expect(Einladung.termineAus({'ics': 'BEGIN:VCALENDAR'}), isEmpty);
    });
  });
}
