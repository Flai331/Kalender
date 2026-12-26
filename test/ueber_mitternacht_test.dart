import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'dart:io';

/// Termine, die über Mitternacht gehen — und deutsche Dialoge.
void main() {
  CalendarEvent termin(DateTime von, DateTime bis) => CalendarEvent(
        id: 'e1',
        title: 'Treffen Max/Stefan',
        startTime: von,
        endTime: bis,
      );

  group('Ein Ende vor dem Anfang', () {
    test('ist die Nacht darauf, nicht eine negative Dauer', () {
      // 18:00 bis 02:00 sind acht Stunden. Vorher kam aus
      // endTime - startTime minus sechzehn, und der Block war im
      // Kalender ein Streifen von 20 Pixeln.
      final e = termin(DateTime(2026, 12, 26, 18), DateTime(2026, 12, 26, 2));
      expect(e.endTime, DateTime(2026, 12, 27, 2));
      expect(e.scheduledDuration, const Duration(hours: 8));
    });

    test('laesst alles andere, wie es ist', () {
      final normal =
          termin(DateTime(2026, 12, 26, 9), DateTime(2026, 12, 26, 10));
      expect(normal.endTime, DateTime(2026, 12, 26, 10));

      final gleich =
          termin(DateTime(2026, 12, 26, 9), DateTime(2026, 12, 26, 9));
      expect(gleich.scheduledDuration, Duration.zero,
          reason: 'gleiche Zeiten sind kein Termin ueber Mitternacht');

      final lang =
          termin(DateTime(2026, 12, 26, 9), DateTime(2026, 12, 28, 9));
      expect(lang.scheduledDuration, const Duration(days: 2));
    });

    test('auch beim Kopieren', () {
      final e = termin(DateTime(2026, 12, 26, 18), DateTime(2026, 12, 27, 2));
      final verschoben = e.copyWith(
        startTime: DateTime(2026, 12, 27, 18),
        endTime: DateTime(2026, 12, 27, 2),
      );
      expect(verschoben.endTime, DateTime(2026, 12, 28, 2));
      expect(verschoben.scheduledDuration, const Duration(hours: 8));
    });
  });

  group('Deutsche Dialoge', () {
    test('die App stellt die Sprache fest ein', () {
      // Ohne das nimmt Flutter en_US, egal was am Handy steht: der
      // Datums-Dialog hiess "Select date" und die Woche fing dort am
      // Sonntag an.
      final main = File('lib/main.dart').readAsStringSync();
      expect(main.contains("locale: const Locale('de')"), isTrue);
      expect(
          main.contains(
              'localizationsDelegates: GlobalMaterialLocalizations.delegates'),
          isTrue);
      expect(main.contains("supportedLocales: const [Locale('de')"), isTrue);
    });

    testWidgets('und damit faengt die Woche am Montag an', (tester) async {
      late MaterialLocalizations l;
      await tester.pumpWidget(MaterialApp(
        locale: const Locale('de'),
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [Locale('de'), Locale('en')],
        home: Builder(builder: (ctx) {
          l = MaterialLocalizations.of(ctx);
          return const SizedBox();
        }),
      ));
      expect(l.firstDayOfWeekIndex, 1, reason: '0 waere Sonntag');
      expect(l.datePickerHelpText, 'Datum auswählen');
      expect(l.cancelButtonLabel, 'Abbrechen');
    });
  });
}
