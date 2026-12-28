import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/week/ort_zeile.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Ort im Blatt: steht er da, und wurde er gefunden?
///
/// Vorher sah ein Termin ohne Ort genauso aus wie einer, dessen Adresse
/// niemand findet — beide endeten bei „keine An-/Abfahrt".
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const punkt = GeoPoint(52.2799, 8.0472);

  Future<void> zeigen(WidgetTester tester, {String? adresse}) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: OrtZeile(id: 'e1', adresse: adresse)),
    ));
    await tester.pump();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting(zeiten: {}, orte: {});
    Fahrtplaner.zielWeg = null;
    GeoService.resetForTesting();
    GeoService.beschreibenWeg = (_) async => 'Am Waldzoo 2, 49082 Osnabrück';
    GeoService.letzterStandortWeg = () async => const GeoPoint(52.2, 8.0);
  });

  tearDown(() {
    Fahrtplaner.zielWeg = null;
    GeoService.resetForTesting();
  });

  testWidgets('ohne Ort sagt die Zeile, was fehlt', (tester) async {
    await zeigen(tester);
    expect(find.textContaining('Kein Ort'), findsOneWidget);
  });

  testWidgets('ein bekannter Ort gilt als gefunden', (tester) async {
    Fahrtplaner.resetForTesting(
        zeiten: {}, orte: {'Hilter': (punkt: punkt, name: 'Hilter')});
    await zeigen(tester, adresse: 'Hilter');
    await tester.pumpAndSettle();
    expect(find.text('Hilter'), findsOneWidget);
    expect(find.textContaining('Gefunden: Am Waldzoo 2, 49082 Osnabrück'),
        findsOneWidget,
        reason: 'was dort steht, nicht nur dass etwas dasteht');
    expect(find.textContaining('von dir'), findsOneWidget,
        reason: 'und wo das ungefähr liegt');
  });

  testWidgets('lässt sich nichts nachschlagen, steht der Punkt da',
      (tester) async {
    GeoService.beschreibenWeg = (_) async => null;
    Fahrtplaner.resetForTesting(
        zeiten: {}, orte: {'Hilter': (punkt: punkt, name: 'Hilter')});
    await zeigen(tester, adresse: 'Hilter');
    await tester.pumpAndSettle();
    expect(find.textContaining('Gefunden: 52.2799, 8.0472'), findsOneWidget);
  });

  testWidgets('ein unbekannter Ort will geprüft werden', (tester) async {
    await zeigen(tester, adresse: 'Hilter');
    expect(find.textContaining('Noch nicht nachgeschlagen'), findsOneWidget);
  });

  testWidgets('Tippen schlägt nach — und findet', (tester) async {
    Fahrtplaner.zielWeg = (adresse) async => (punkt: punkt, name: adresse);
    await zeigen(tester, adresse: 'Hilter');
    await tester.tap(find.textContaining('Noch nicht nachgeschlagen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Gefunden:'), findsOneWidget);
    expect(Fahrtplaner.ortBekannt('Hilter')?.punkt, punkt,
        reason: 'einmal nachgeschlagen reicht');
  });

  testWidgets('Tippen schlägt nach — und findet nichts', (tester) async {
    Fahrtplaner.zielWeg = (adresse) async => null;
    await zeigen(tester, adresse: 'Krähenweg 7');
    await tester.tap(find.textContaining('Noch nicht nachgeschlagen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nicht gefunden'), findsOneWidget);
    expect(Fahrtplaner.ortBekannt('Krähenweg 7'), isNull);
  });

  testWidgets('ein Fehler beim Nachschlagen kippt nichts', (tester) async {
    Fahrtplaner.zielWeg = (adresse) async => throw Exception('kein Netz');
    await zeigen(tester, adresse: 'Hilter');
    await tester.tap(find.textContaining('Noch nicht nachgeschlagen'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Nicht gefunden'), findsOneWidget);
  });

  test('ortBekannt sieht über Leerzeichen hinweg', () {
    Fahrtplaner.resetForTesting(
        zeiten: {}, orte: {'Hilter': (punkt: punkt, name: 'Hilter')});
    expect(Fahrtplaner.ortBekannt('  Hilter  ')?.punkt, punkt);
    expect(Fahrtplaner.ortBekannt(''), isNull);
    expect(Fahrtplaner.ortBekannt(null), isNull);
  });

  test('ortSuchen ohne Adresse fragt niemanden', () async {
    var gefragt = false;
    Fahrtplaner.zielWeg = (adresse) async {
      gefragt = true;
      return (punkt: punkt, name: adresse);
    };
    expect(await Fahrtplaner.ortSuchen('  '), isNull);
    expect(gefragt, isFalse);
  });
}
