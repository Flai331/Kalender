import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Was im Manifest fehlt, faellt nicht auf: es gibt keinen Fehler, es
/// passiert nur nichts. Genau so sind die geplanten Meldungen jahrelang
/// still ausgefallen — der Wecker wurde gestellt, aber niemand nahm ab.
void main() {
  final manifest =
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync();

  bool hat(String name) => manifest.contains('android:name="$name"');

  group('Geplante Meldungen brauchen ihre Empfaenger', () {
    test('AlarmManager schickt die Meldung an diesen Empfaenger', () {
      expect(
          hat('com.dexterous.flutterlocalnotifications.'
              'ScheduledNotificationReceiver'),
          isTrue,
          reason: 'ohne ihn zeigt keine geplante Meldung sich je — weder '
              'Serien-Erinnerung noch Ortsvorschlag noch Abfahrt');
    });

    test('Knoepfe in Meldungen gehen immer ueber diesen Empfaenger', () {
      expect(
          hat('com.dexterous.flutterlocalnotifications.'
              'ActionBroadcastReceiver'),
          isTrue,
          reason: 'ohne ihn tut jeder Knopf einer Meldung nichts — auch '
              'bei offener App, denn das Plugin schickt Knoepfe ohne '
              'Oberflaeche immer an den Rundfunk-Empfaenger');
    });

    test('nach einem Neustart muessen die Wecker neu gestellt werden', () {
      expect(
          hat('com.dexterous.flutterlocalnotifications.'
              'ScheduledNotificationBootReceiver'),
          isTrue,
          reason: 'AlarmManager vergisst beim Ausschalten alles');
      for (final aktion in [
        'android.intent.action.BOOT_COMPLETED',
        // Die App aktualisiert sich selbst — das ist dasselbe Vergessen.
        'android.intent.action.MY_PACKAGE_REPLACED',
      ]) {
        expect(hat(aktion), isTrue, reason: '$aktion fehlt im intent-filter');
      }
    });
  });

  group('Rechte', () {
    test('weckgenau stellen darf die App ohne Nachfrage', () {
      expect(hat('android.permission.USE_EXACT_ALARM'), isTrue,
          reason: 'SCHEDULE_EXACT_ALARM allein ist ab Android 14 verweigert, '
              'bis der Benutzer es von Hand erlaubt');
      expect(hat('android.permission.SCHEDULE_EXACT_ALARM'), isTrue,
          reason: 'fuer Android 12 und 13');
    });

    test('Meldungen zeigen und nach dem Neustart wieder stellen', () {
      expect(hat('android.permission.POST_NOTIFICATIONS'), isTrue);
      expect(hat('android.permission.RECEIVE_BOOT_COMPLETED'), isTrue);
    });

    test('der Standort fuer die gerechnete Fahrzeit', () {
      // Das Plugin geolocator bringt diese Eintraege nicht mit: sein
      // eigenes Manifest meldet nur den Dienst an. Ohne sie antwortet
      // Android auf jede Nachfrage sofort mit „abgelehnt" — ohne Dialog.
      // Die App kam nie an einen Standort und rechnete nie eine Fahrzeit,
      // obwohl Schalter, Schlüssel und Adresse stimmten. Im Protokoll
      // stand nur „Fahrzeit: kein Standort".
      expect(hat('android.permission.ACCESS_FINE_LOCATION'), isTrue,
          reason: 'ohne sie gibt es nie einen Standort');
      expect(hat('android.permission.ACCESS_COARSE_LOCATION'), isTrue,
          reason: 'der grobe reicht fuer eine Fahrzeit auch');
    });

    test('die Kalender des Handys lesen', () {
      // Nur lesen — aber das Plugin verlangt fuer das Auflisten von
      // Kalendern und Terminen die volle Stufe, und die gibt Android nur
      // mit beiden Eintraegen.
      expect(hat('android.permission.READ_CALENDAR'), isTrue);
      expect(hat('android.permission.WRITE_CALENDAR'), isTrue,
          reason: 'ohne sie bleibt die Liste der Kalender leer');
    });
  });

  group('Nach Karten-Apps fragen', () {
    test('geo: und google.navigation: stehen unter <queries>', () {
      // Seit Android 11 sieht eine App nur, wonach sie hier fragt. Ohne
      // das fände der Knopf „Navigieren" keine Karten-App.
      final q = manifest.substring(
          manifest.indexOf('<queries>'), manifest.indexOf('</queries>'));
      expect(q, contains('android:scheme="geo"'));
      expect(q, contains('android:scheme="google.navigation"'));
    });
  });

  group('Widgets', () {
    final anstehend =
        File('android/app/src/main/res/xml/anstehend_widget_info.xml')
            .readAsStringSync();
    final todos = File('android/app/src/main/res/xml/todo_widget_info.xml')
        .readAsStringSync();

    test('"Was ansteht" ist angemeldet', () {
      expect(hat('.AnstehendWidgetReceiver'), isTrue,
          reason: 'ohne Empfaenger steht das Widget in keiner Auswahl');
      expect(manifest.contains('@xml/anstehend_widget_info'), isTrue);
    });

    test('beide duerfen auf den Sperrbildschirm', () {
      // Seit Android 16 duerfen fremde Widgets wieder dorthin, auf dem
      // Pixel in den Streifen links neben dem Sperrbildschirm. Hosts, die
      // nach der Kategorie filtern, bieten nur an, was "keyguard"
      // nennt - ohne das taucht es dort gar nicht erst auf.
      for (final info in [anstehend, todos]) {
        expect(info.contains('android:widgetCategory="home_screen|keyguard"'),
            isTrue);
        expect(info.contains('not_keyguard'), isFalse,
            reason: 'das waere die ausdrueckliche Absage');
      }
    });

    test('beide Glance-Widgets bekommen ihr Ladebild', () {
      // Ohne initialLayout steht beim Hinzufuegen erst einmal nichts da -
      // und ohne initialKeyguardLayout brach das Hinzufuegen im Streifen
      // neben dem Sperrbildschirm ganz ab ("Widget konnte nicht
      // hinzugefuegt werden").
      for (final info in [anstehend, todos]) {
        for (final art in ['initialLayout', 'initialKeyguardLayout']) {
          expect(
              info.contains(
                  'android:$art="@layout/glance_default_loading_layout"'),
              isTrue,
              reason: '$art fehlt');
        }
      }
    });
  });
}
