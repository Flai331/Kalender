import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/widgets/formular_rand.dart';

/// Platz für die Leiste unten.
///
/// Android legt die Navigationsleiste — den Strich zum Wischen oder die
/// drei Knöpfe — über den Inhalt. Ohne Zutun steht die letzte Zeile
/// darunter und ist nicht zu lesen.
void main() {
  Future<EdgeInsets> rand(WidgetTester t, MediaQueryData daten,
      {double seiten = 16}) async {
    late EdgeInsets gemessen;
    await t.pumpWidget(MediaQuery(
      data: daten,
      child: Builder(builder: (ctx) {
        gemessen = formularRand(ctx, seiten: seiten);
        return const SizedBox.shrink();
      }),
    ));
    return gemessen;
  }

  testWidgets('die Leiste kommt unten dazu', (t) async {
    final r = await rand(
        t, const MediaQueryData(viewPadding: EdgeInsets.only(bottom: 48)));
    expect(r, const EdgeInsets.fromLTRB(16, 16, 16, 64));
  });

  testWidgets('ohne Leiste bleibt es beim Rand', (t) async {
    expect(await rand(t, const MediaQueryData()),
        const EdgeInsets.all(16));
  });

  testWidgets('mit offener Tastatur bleibt der Platz', (t) async {
    // viewInsets ist die Tastatur, viewPadding die Leiste. Mit „padding"
    // statt „viewPadding" wäre der Platz hier auf null gefallen — und die
    // letzte Zeile beim Tippen wieder unter der Leiste gelandet.
    final r = await rand(
        t,
        const MediaQueryData(
          viewPadding: EdgeInsets.only(bottom: 48),
          viewInsets: EdgeInsets.only(bottom: 320),
          padding: EdgeInsets.zero,
        ));
    expect(r.bottom, 64);
  });

  testWidgets('schmalere Listen bekommen denselben Zuschlag', (t) async {
    final r = await rand(
        t, const MediaQueryData(viewPadding: EdgeInsets.only(bottom: 48)),
        seiten: 12);
    expect(r, const EdgeInsets.fromLTRB(12, 12, 12, 60));
  });

  test('kein Bildschirm scrollt mehr mit festem Rand unten', () {
    // Eine feste Zahl unter einer Liste, die scrollt, ist immer der
    // Anfang desselben Fehlers. Darum hier einmal für alle.
    //
    // Übersprungen wird, wer eine SafeArea hat: dort sitzt unter der
    // Liste eine feste Leiste (ein Knopf über die ganze Breite), und die
    // hält den Platz schon frei. Ein zweiter Zuschlag wäre dort zu viel.
    final schlecht = <String>[];
    for (final datei in Directory('lib').listSync(recursive: true)) {
      if (datei is! File || !datei.path.endsWith('.dart')) continue;
      final text = datei.readAsStringSync();
      if (text.contains('SafeArea')) continue;
      final zeilen = text.split('\n');
      for (var i = 0; i < zeilen.length - 1; i++) {
        final scrollt = zeilen[i].contains('ListView(') ||
            zeilen[i].contains('ListView.builder(') ||
            zeilen[i].contains('SingleChildScrollView(');
        if (!scrollt) continue;
        final naechste = zeilen[i + 1];
        if (naechste.contains('padding: const EdgeInsets')) {
          schlecht.add('${datei.path}:${i + 2}');
        }
      }
    }
    expect(schlecht, isEmpty,
        reason: 'formularRand(context) nehmen, sonst steht die letzte '
            'Zeile unter der Leiste');
  });
}
