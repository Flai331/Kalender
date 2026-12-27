import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/reichweite.dart';
import 'package:kalender/week/serien_frage.dart';

/// Die Frage selbst: drei Möglichkeiten, und die Antwort kommt zurück.
void main() {
  Future<Reichweite?> frage(WidgetTester t, {required bool loeschen}) async {
    Reichweite? antwort;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () async {
              antwort = await serienFrage(ctx,
                  titel: 'Training', loeschen: loeschen);
            },
            child: const Text('los'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('los'));
    await t.pumpAndSettle();
    return antwort;
  }

  testWidgets('beim Löschen stehen alle drei Möglichkeiten da', (t) async {
    await frage(t, loeschen: true);
    expect(find.text('Was soll weg?'), findsOneWidget);
    expect(find.textContaining('Training'), findsOneWidget);
    for (final r in Reichweite.values) {
      expect(find.text(r.label), findsOneWidget);
    }
    expect(find.text('Abbrechen'), findsOneWidget);
  });

  testWidgets('beim Ändern dieselbe Frage, anderer Titel', (t) async {
    await frage(t, loeschen: false);
    expect(find.text('Was soll sich ändern?'), findsOneWidget);
    expect(find.text('Dieser und alle folgenden'), findsOneWidget);
  });

  testWidgets('die Antwort kommt zurück', (t) async {
    Reichweite? antwort;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () async {
              antwort =
                  await serienFrage(ctx, titel: 'Training', loeschen: true);
            },
            child: const Text('los'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('los'));
    await t.pumpAndSettle();
    await t.tap(find.text('Die ganze Serie'));
    await t.pumpAndSettle();
    expect(antwort, Reichweite.ganzeSerie);
  });

  testWidgets('Abbrechen gibt nichts zurück', (t) async {
    Reichweite? antwort;
    var fertig = false;
    await t.pumpWidget(MaterialApp(
      home: Builder(
        builder: (ctx) => Scaffold(
          body: TextButton(
            onPressed: () async {
              antwort =
                  await serienFrage(ctx, titel: 'Training', loeschen: true);
              fertig = true;
            },
            child: const Text('los'),
          ),
        ),
      ),
    ));
    await t.tap(find.text('los'));
    await t.pumpAndSettle();
    await t.tap(find.text('Abbrechen'));
    await t.pumpAndSettle();
    expect(fertig, isTrue);
    expect(antwort, isNull);
  });
}
