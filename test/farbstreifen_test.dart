import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/week/event_block.dart';

/// Welcher Kalender einen Termin macht, war am Block nicht zu erkennen:
/// Fläche und Rahmen tragen die Kalenderfarbe nur blass, bei einem
/// Kalender „nur zur Kenntnis" noch blasser. Jetzt steht links ein
/// Streifen in voller Farbe.
void main() {
  const gelb = Color(0xFFE2C200);

  CalendarEvent termin({bool nurInfo = false, int? farbe = 0xFFE2C200}) {
    final s = DateTime(2026, 3, 10, 9);
    return CalendarEvent(
      id: 'e1',
      title: 'Spätdienst',
      startTime: s,
      endTime: s.add(const Duration(hours: 2)),
      source: 'ics',
      calendarColor: farbe,
      infoOnly: nurInfo,
    );
  }

  Future<void> zeige(WidgetTester tester, CalendarEvent e) =>
      tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SizedBox(width: 52, child: EventBlock(event: e)),
        ),
      ));

  Iterable<Color> streifenFarben(WidgetTester tester) => tester
      .widgetList<ColoredBox>(find.byType(ColoredBox))
      .map((w) => w.color);

  testWidgets('der Streifen trägt die Farbe des Kalenders', (tester) async {
    await zeige(tester, termin());
    expect(streifenFarben(tester), contains(gelb));
  });

  testWidgets('auch bei einem Kalender nur zur Kenntnis', (tester) async {
    // Gerade dort: die Fläche liegt bei 10 Prozent Deckkraft, der Rahmen
    // bei 45 — zwei blasse Kalender nebeneinander sahen gleich aus.
    await zeige(tester, termin(nurInfo: true));
    expect(streifenFarben(tester), contains(gelb));
  });

  testWidgets('ohne Kalenderfarbe bleibt die Farbe des Status', (tester) async {
    await zeige(tester, termin(farbe: null));
    expect(streifenFarben(tester), isNot(contains(gelb)));
    expect(streifenFarben(tester), isNotEmpty);
  });

  testWidgets('der Titel ist noch zu lesen', (tester) async {
    // Der Streifen darf keine Breite kosten: das Polster links geht von
    // 6 auf 3 zurück. Sonst bliebe in einer 52-px-Spalte nichts übrig.
    await zeige(tester, termin());
    expect(find.text('Spätdienst'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
