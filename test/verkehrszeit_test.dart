import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/fortbewegung.dart';
import 'package:kalender/models/stopp.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:kalender/services/stopp_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Für welche Uhrzeit die Verkehrslage gilt.
///
/// Google rechnet die Fahrzeit zu einer Uhrzeit, die man mitschickt. Die
/// richtige ist die der **Abfahrt**, nicht die des Termins: zu einem
/// Termin um 18:00 fährt man bei einer Dreiviertelstunde Weg um 17:15 los
/// — und um 17:15 steht der Verkehr anders als um 18:00.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2026, 12, 29, 14);
  const hier = GeoPoint(52.0, 8.0);
  // Gut 30 km weg: die Luftlinien-Schätzung kommt auf etwa 36 Minuten.
  const dort = GeoPoint(52.28, 8.05);

  CalendarEvent termin({int inStd = 4}) => CalendarEvent(
        id: 'e1',
        title: 'Training',
        address: 'Eishalle',
        startTime: jetzt.add(Duration(hours: inStd)),
        endTime: jetzt.add(Duration(hours: inStd + 2)),
      );

  setUp(() {
    SharedPreferences.setMockInitialValues({'fahrzeit_automatisch': true});
    Fahrtplaner.resetForTesting();
    StoppService.resetForTesting();
    Fahrtplaner.standortWeg = () async => hier;
    Fahrtplaner.zielWeg = (adresse) async => (punkt: dort, name: adresse);
  });

  tearDown(Fahrtplaner.resetForTesting);

  test('gefragt wird nach der Abfahrt, nicht nach dem Termin', () {
    final fahrt = (
      id: 'e1',
      adresse: 'Eishalle',
      start: jetzt.add(const Duration(hours: 4)),
      ende: jetzt.add(const Duration(hours: 6)),
    );
    final grob = FahrtService.geschaetzt(hier, dort).minuten;
    expect(grob, greaterThan(10), reason: 'sonst sagt der Test nichts');
    expect(Fahrtplaner.abfahrt(fahrt, hier, dort, Fortbewegung.auto, jetzt),
        fahrt.start.subtract(Duration(minutes: grob)));
  });

  test('wer schon zu spät ist, fährt jetzt', () {
    final fahrt = (
      id: 'e1',
      adresse: 'Eishalle',
      start: jetzt.add(const Duration(minutes: 5)),
      ende: jetzt.add(const Duration(hours: 2)),
    );
    expect(Fahrtplaner.abfahrt(fahrt, hier, dort, Fortbewegung.auto, jetzt),
        jetzt,
        reason: 'eine Uhrzeit von gestern beantwortet Google nicht');
  });

  test('zu Fuß dauert länger — also fängt die Fahrt früher an', () {
    final fahrt = (
      id: 'e1',
      adresse: 'Eishalle',
      start: jetzt.add(const Duration(hours: 20)),
      ende: jetzt.add(const Duration(hours: 22)),
    );
    final mitAuto =
        Fahrtplaner.abfahrt(fahrt, hier, dort, Fortbewegung.auto, jetzt);
    final zuFuss =
        Fahrtplaner.abfahrt(fahrt, hier, dort, Fortbewegung.fuss, jetzt);
    expect(zuFuss.isBefore(mitAuto), isTrue);
  });

  test('die Uhrzeit geht wirklich mit zur Route', () async {
    DateTime? gefragt;
    Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async {
      gefragt = ab;
      return (minuten: 23, quelle: Fahrtquelle.google, km: 12.0, stand: jetzt);
    };
    await Fahrtplaner.aktualisieren(
        events: [termin()], todos: const [], now: jetzt);
    final grob = FahrtService.geschaetzt(hier, dort).minuten;
    expect(gefragt,
        jetzt.add(const Duration(hours: 4)).subtract(Duration(minutes: grob)));
  });

  test('der Rückweg fragt nach dem Terminende', () async {
    await StoppService.setzen('e1', [
      Stopp(id: 's1', name: 'Tanken', adresse: 'Tankstelle 1')
    ]);
    final gefragt = <DateTime?>[];
    Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async {
      gefragt.add(ab);
      return (minuten: 23, quelle: Fahrtquelle.google, km: 12.0, stand: jetzt);
    };
    await Fahrtplaner.aktualisieren(
        events: [termin()], todos: const [], now: jetzt);
    expect(gefragt.length, 2, reason: 'hin mit Stopp, zurück ohne');
    expect(gefragt.last, jetzt.add(const Duration(hours: 6)),
        reason: 'um sechs Uhr abends steht der Verkehr anders als mittags');
  });
}
