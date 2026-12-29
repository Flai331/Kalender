import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/models/calendar_event.dart';
import 'package:kalender/models/todo.dart';
import 'package:kalender/services/fahrt_service.dart';
import 'package:kalender/services/fahrtplaner.dart';
import 'package:kalender/services/feedback_service.dart';
import 'package:kalender/services/geo_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Der Fahrtplaner entscheidet, wann wirklich eine Route gerechnet wird.
/// Dieser Teil muss rein gerechnet bleiben: er laeuft nach jeder Aenderung
/// an einem Termin, also auch beim Schieben eines Blocks mit dem Finger.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final jetzt = DateTime(2026, 11, 23, 8);
  const hier = GeoPoint(53.5503, 9.9920);
  const dort = GeoPoint(53.5600, 10.0100);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    Fahrtplaner.resetForTesting();
  });

  Gemerkt gemerkt({
    int minuten = 20,
    Fahrtquelle quelle = Fahrtquelle.osm,
    DateTime? stand,
    GeoPoint von = hier,
    String adresse = 'Rathausmarkt 1',
  }) =>
      (
        minuten: minuten,
        quelle: quelle,
        stand: stand ?? jetzt,
        von: von,
        nach: dort,
        adresse: adresse,
        zurueck: null,
        stopps: '',
      );

  Fahrtziel fahrt({
    String id = 'e1',
    String adresse = 'Rathausmarkt 1',
    DateTime? start,
  }) =>
      (id: id, adresse: adresse, start: start ?? jetzt.add(_std(2)),
          ende: (start ?? jetzt.add(_std(2))).add(_std(1)));

  CalendarEvent termin({
    String id = 'e1',
    String? adresse = 'Rathausmarkt 1',
    DateTime? start,
    bool ganztags = false,
    bool nurInfo = false,
    EventStatus status = EventStatus.pending,
  }) {
    final s = start ?? jetzt.add(_std(2));
    return CalendarEvent(
      id: id,
      title: 'Termin $id',
      startTime: s,
      endTime: s.add(_std(1)),
      address: adresse,
      isAllDay: ganztags,
      infoOnly: nurInfo,
      status: status,
    );
  }

  Todo todo({
    String id = 't1',
    String? adresse = 'Jungfernstieg 2',
    DateTime? tag,
    int? stunde = 14,
    int? minute,
    TodoStatus status = TodoStatus.pending,
    bool fertig = false,
  }) =>
      Todo(
        id: id,
        title: 'Todo $id',
        createdAt: jetzt,
        address: adresse,
        scheduledDate: tag ?? DateTime(2026, 11, 23),
        scheduledStartHour: stunde,
        scheduledStartMinute: minute,
        status: status,
        isCompleted: fertig,
      );

  group('Haltbarkeit', () {
    test('Google haelt am kuerzesten von den gemessenen', () {
      expect(Fahrtplaner.haltbarkeit(Fahrtquelle.google),
          lessThan(Fahrtplaner.haltbarkeit(Fahrtquelle.osm)));
    });

    test('die Schätzung soll sich selbst ersetzen', () {
      // Sie entstand, weil gerade kein Dienst antwortete. Sobald wieder
      // einer da ist, gehoert sie ersetzt — also haelt sie am kuerzesten.
      expect(Fahrtplaner.haltbarkeit(Fahrtquelle.gerechnet),
          lessThan(Fahrtplaner.haltbarkeit(Fahrtquelle.google)));
    });
  });

  group('giltNoch', () {
    test('ohne Gemerktes gilt nichts', () {
      expect(
          Fahrtplaner.giltNoch(null,
              fahrt: fahrt(), standort: hier, now: jetzt),
          isFalse);
    });

    test('frisch, am selben Ort, selbes Ziel: gilt', () {
      expect(
          Fahrtplaner.giltNoch(gemerkt(),
              fahrt: fahrt(), standort: hier, now: jetzt),
          isTrue);
    });

    test('anderes Ziel: gilt nicht', () {
      // Sonst klebte die alte Zahl am Termin, nachdem der Ort getauscht
      // wurde — und der Wecker weckte zur falschen Zeit.
      expect(
          Fahrtplaner.giltNoch(gemerkt(adresse: 'Woanders 3'),
              fahrt: fahrt(), standort: hier, now: jetzt),
          isFalse);
    });

    test('zu alt: gilt nicht', () {
      final alt = gemerkt(
          quelle: Fahrtquelle.google, stand: jetzt.subtract(_min(60)));
      expect(
          Fahrtplaner.giltNoch(alt,
              fahrt: fahrt(), standort: hier, now: jetzt),
          isFalse);
    });

    test('jede Quelle hat ihre eigene Frist', () {
      // Zwei Stunden alt: fuer Google laengst vorbei, fuer OSM noch gut.
      final stand = jetzt.subtract(_std(2));
      bool gilt(Fahrtquelle q) => Fahrtplaner.giltNoch(
          gemerkt(quelle: q, stand: stand),
          fahrt: fahrt(),
          standort: hier,
          now: jetzt);
      expect(gilt(Fahrtquelle.google), isFalse);
      expect(gilt(Fahrtquelle.osm), isTrue);
      expect(gilt(Fahrtquelle.gerechnet), isFalse);
    });

    test('woanders stehen: gilt nicht', () {
      expect(
          Fahrtplaner.giltNoch(gemerkt(),
              fahrt: fahrt(),
              standort: const GeoPoint(53.4, 9.8),
              now: jetzt),
          isFalse);
    });

    test('ein paar Schritte weiter: gilt noch', () {
      // Wer in der Wohnung vom Sofa zum Fenster geht, soll keine neue
      // Route ausloesen.
      expect(
          Fahrtplaner.giltNoch(gemerkt(),
              fahrt: fahrt(),
              standort: const GeoPoint(53.5505, 9.9922),
              now: jetzt),
          isTrue);
    });
  });

  group('Kandidaten', () {
    test('nur was bevorsteht', () {
      final liste = Fahrtplaner.kandidaten(
          events: [
            termin(id: 'vorbei', start: jetzt.subtract(_std(1))),
            termin(id: 'gleich', start: jetzt.add(_std(1))),
          ],
          todos: [],
          now: jetzt);
      expect(liste.map((f) => f.id), ['gleich']);
    });

    test('nur innerhalb der Vorausschau', () {
      // Die Verkehrslage von heute sagt nichts ueber naechsten Dienstag.
      final liste = Fahrtplaner.kandidaten(
          events: [
            termin(id: 'morgen', start: jetzt.add(_std(20))),
            termin(id: 'spaeter', start: jetzt.add(_std(30))),
          ],
          todos: [],
          now: jetzt);
      expect(liste.map((f) => f.id), ['morgen']);
    });

    test('ohne Adresse gibt es nichts zu rechnen', () {
      final liste = Fahrtplaner.kandidaten(
          events: [termin(adresse: null), termin(id: 'e2', adresse: '  ')],
          todos: [],
          now: jetzt);
      expect(liste, isEmpty);
    });

    test('ganztägig, nur zur Info und erledigt fallen weg', () {
      final liste = Fahrtplaner.kandidaten(
          events: [
            termin(id: 'tag', ganztags: true),
            termin(id: 'info', nurInfo: true),
            termin(id: 'fertig', status: EventStatus.done),
            termin(id: 'echt'),
          ],
          todos: [],
          now: jetzt);
      expect(liste.map((f) => f.id), ['echt']);
    });

    test('Todos zählen mit, wenn sie im Kalender stehen', () {
      final liste = Fahrtplaner.kandidaten(
          events: [],
          todos: [todo(), todo(id: 'ohne', stunde: null)],
          now: jetzt);
      expect(liste.map((f) => f.id), ['t1']);
      expect(liste.single.adresse, 'Jungfernstieg 2');
    });

    test('erledigte Todos fallen weg', () {
      final liste = Fahrtplaner.kandidaten(
          events: [],
          todos: [
            todo(id: 'a', status: TodoStatus.done),
            todo(id: 'b', fertig: true),
          ],
          now: jetzt);
      expect(liste, isEmpty);
    });

    test('das Nächste steht vorn', () {
      // Wenn gedeckelt wird, soll die Zahl dort landen, wo es gleich
      // losgeht — nicht bei irgendeinem Termin am Abend.
      final liste = Fahrtplaner.kandidaten(
          events: [
            termin(id: 'abend', start: jetzt.add(_std(10))),
            termin(id: 'gleich', start: jetzt.add(_std(1))),
            termin(id: 'mittag', start: jetzt.add(_std(4))),
          ],
          todos: [],
          now: jetzt);
      expect(liste.map((f) => f.id), ['gleich', 'mittag', 'abend']);
    });
  });

  group('Offen', () {
    test('was noch gilt, wird nicht neu gerechnet', () {
      Fahrtplaner.resetForTesting(zeiten: {'e1': gemerkt()});
      final zuTun = Fahrtplaner.offen(
          fahrten: [fahrt(), fahrt(id: 'e2', adresse: 'Neu 1')],
          standort: hier,
          now: jetzt);
      expect(zuTun.map((f) => f.id), ['e2']);
    });

    test('mehr als die Obergrenze kommt nicht auf einmal dran', () {
      final viele = List.generate(
          12, (i) => fahrt(id: 'e$i', adresse: 'Strasse $i'));
      final zuTun =
          Fahrtplaner.offen(fahrten: viele, standort: hier, now: jetzt);
      expect(zuTun, hasLength(Fahrtplaner.hoechstens));
      expect(zuTun.first.id, 'e0');
    });
  });

  group('Durchgang', () {
    late int standortGefragt;
    late List<String> gesucht;

    void wege() {
      Fahrtplaner.standortWeg = () async {
        standortGefragt++;
        return hier;
      };
      Fahrtplaner.zielWeg = (adresse) async {
        gesucht.add(adresse);
        return (punkt: dort, name: null);
      };
      Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async => (
            minuten: 23,
            quelle: Fahrtquelle.google,
            km: 7.1,
            stand: jetzt,
          );
    }

    setUp(() {
      standortGefragt = 0;
      gesucht = [];
      wege();
    });

    test('rechnet und merkt sich das Ergebnis', () async {
      final n = await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(n, 1);
      final g = Fahrtplaner.fuer('e1');
      expect(g?.minuten, 23);
      expect(g?.quelle, Fahrtquelle.google);
      expect(g?.adresse, 'Rathausmarkt 1');
      expect(g?.von.latitude, hier.latitude);
    });

    test('abgeschaltet wird gar nicht erst gefragt', () async {
      await Fahrtplaner.setAn(false);
      final n = await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(n, isNull);
      expect(standortGefragt, 0);
      expect(Fahrtplaner.fuer('e1'), isNull);
    });

    test('ohne etwas zu rechnen wird nicht nach dem Standort gefragt',
        () async {
      // Sonst leuchtet bei jeder Kleinigkeit das Standort-Symbol auf.
      final n = await Fahrtplaner.aktualisieren(
          events: [termin(adresse: null)], todos: [], now: jetzt);
      expect(n, isNull);
      expect(standortGefragt, 0);
    });

    test('ohne Standort bleibt es bei den eingestellten Minuten', () async {
      Fahrtplaner.standortWeg = () async => null;
      final n = await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(n, isNull);
      expect(Fahrtplaner.fuer('e1'), isNull);
    });

    test('und im Protokoll steht, woran es lag', () async {
      // Im Fehlerbericht stand dreimal „kein Standort" und sonst nichts —
      // damit war nicht zu sagen, ob der Standortdienst aus ist, das Recht
      // fehlt oder nur kein Empfang war. Der Grund gehört dazu.
      GeoService.letzterGrund = 'Der Standort ist am Geraet ausgeschaltet.';
      Fahrtplaner.standortWeg = () async => null;
      await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(
          FeedbackService.logEntries.last,
          allOf(contains('kein Standort'),
              contains('am Geraet ausgeschaltet')));
    });

    test('ohne bekannten Grund bleibt die Zeile die alte', () async {
      GeoService.letzterGrund = null;
      Fahrtplaner.standortWeg = () async => null;
      await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      // Vor jedem Eintrag steht die Uhrzeit, deshalb endsWith.
      expect(
          FeedbackService.logEntries.last,
          endsWith(
              'Fahrzeit: kein Standort, bleibt bei den eingestellten '
              'Minuten'));
    });

    test('eine Adresse wird nur einmal nachgeschlagen', () async {
      // Eine Adresse bleibt, wo sie ist. Sie zweimal aufzuloesen waere
      // eine Anfrage fuer eine Antwort, die sich nie aendert.
      final n = await Fahrtplaner.aktualisieren(
          events: [termin(), termin(id: 'e2', start: jetzt.add(_std(3)))],
          todos: [],
          now: jetzt);
      expect(n, 2);
      expect(gesucht, ['Rathausmarkt 1']);
    });

    test('ein unauffindbares Ziel hält die anderen nicht auf', () async {
      Fahrtplaner.zielWeg = (adresse) async =>
          adresse == 'Nirgendwo' ? null : (punkt: dort, name: null);
      final n = await Fahrtplaner.aktualisieren(
          events: [termin(id: 'weg', adresse: 'Nirgendwo'), termin()],
          todos: [],
          now: jetzt);
      expect(n, 1);
      expect(Fahrtplaner.fuer('weg'), isNull);
      expect(Fahrtplaner.fuer('e1')?.minuten, 23);
    });

    test('ein Fehler unterwegs darf den Wecker nicht aufhalten', () async {
      Fahrtplaner.rechnenWeg =
          (von, nach, ab, mittel, zwischen) async => throw StateError('x');
      final n = await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(n, isNull);
    });

    test('Gemerktes zu verschwundenen Terminen fliegt raus', () async {
      Fahrtplaner.resetForTesting(zeiten: {'alt': gemerkt()});
      wege();
      await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(Fahrtplaner.fuer('alt'), isNull);
      expect(Fahrtplaner.fuer('e1'), isNotNull);
    });

    test('Ausschalten wirft das Gemerkte sofort weg', () async {
      await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);
      expect(Fahrtplaner.fuer('e1'), isNotNull);
      await Fahrtplaner.setAn(false);
      expect(Fahrtplaner.alle(), isEmpty);
    });
  });

  group('Gespeichert', () {
    test('übersteht das Beenden der App', () async {
      Fahrtplaner.standortWeg = () async => hier;
      Fahrtplaner.zielWeg = (a) async => (punkt: dort, name: 'Rathaus');
      Fahrtplaner.rechnenWeg = (von, nach, ab, mittel, zwischen) async =>
          (minuten: 23, quelle: Fahrtquelle.osm, km: 7.1, stand: jetzt);
      await Fahrtplaner.aktualisieren(
          events: [termin()], todos: [], now: jetzt);

      Fahrtplaner.resetForTesting();
      expect(Fahrtplaner.fuer('e1'), isNull);
      await Fahrtplaner.load();

      final g = Fahrtplaner.fuer('e1');
      expect(g?.minuten, 23);
      expect(g?.quelle, Fahrtquelle.osm);
      expect(g?.stand, jetzt);
      expect(g?.von.longitude, hier.longitude);
      expect(g?.nach.latitude, dort.latitude);
      expect(g?.adresse, 'Rathausmarkt 1');
    });

    test('kaputt Gespeichertes ist leer, nicht kaputt', () async {
      SharedPreferences.setMockInitialValues({
        Fahrtplaner.prefZeiten: '{kein json',
        Fahrtplaner.prefOrte: '[]',
      });
      await Fahrtplaner.load();
      expect(Fahrtplaner.alle(), isEmpty);
    });

    test('halbe Einträge werden übergangen', () async {
      // Ohne Koordinaten waere nicht zu erkennen, ob man noch dort steht.
      SharedPreferences.setMockInitialValues({
        Fahrtplaner.prefZeiten: jsonEncode({
          'ohne': {'minuten': 20, 'quelle': 'osm', 'stand': '2026-11-23'},
          'gut': {
            'minuten': 20,
            'quelle': 'osm',
            'stand': '2026-11-23T08:00:00.000',
            'vonLat': 53.5,
            'vonLon': 9.9,
            'nachLat': 53.6,
            'nachLon': 10.0,
            'adresse': 'Rathausmarkt 1',
          },
        }),
      });
      await Fahrtplaner.load();
      expect(Fahrtplaner.alle().keys, ['gut']);
    });

    test('eine unbekannte Quelle gilt als geschätzt', () async {
      // Lieber als gerechnet ausweisen und neu holen, als eine alte Zahl
      // faelschlich mit „mit Verkehr" schmuecken.
      SharedPreferences.setMockInitialValues({
        Fahrtplaner.prefZeiten: jsonEncode({
          'e1': {
            'minuten': 20,
            'quelle': 'waymo',
            'stand': '2026-11-23T08:00:00.000',
            'vonLat': 53.5,
            'vonLon': 9.9,
            'nachLat': 53.6,
            'nachLon': 10.0,
            'adresse': 'Rathausmarkt 1',
          },
        }),
      });
      await Fahrtplaner.load();
      expect(Fahrtplaner.fuer('e1')?.quelle, Fahrtquelle.gerechnet);
    });
  });
}

Duration _std(int n) => Duration(hours: n);
Duration _min(int n) => Duration(minutes: n);
