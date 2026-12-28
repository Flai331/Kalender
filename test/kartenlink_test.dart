import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/kartenlink.dart';

/// Was beim Einfuegen wirklich ankommt.
///
/// Der Teilen-Knopf von Google Maps liefert je nach Weg etwas voellig
/// anderes: mal einen kurzen Link, mal eine lange URL mit Nadel, mal nur
/// einen Namen. Alles davon landet in demselben Feld, und keiner tippt es
/// ab. Darum ist das hier reines Rechnen auf Text — pruefbar ohne Netz,
/// ohne Geraet und ohne Erlaubnis.
void main() {
  group('Lange Google-Links', () {
    test('die Nadel schlaegt die Mitte des Ausschnitts', () {
      // @… ist nur, wohin die Karte gerade geschoben war. !3d/!4d ist der
      // Ort selbst. Wer die Mitte nimmt, landet manchmal eine Strasse
      // daneben — und merkt es nie.
      final z = Kartenlink.lesen(
          'https://www.google.com/maps/place/Brandenburger+Tor/'
          '@52.5162746,13.3755154,17z/data=!3m1!4b1!4m6!3m5'
          '!1s0x47a851c655f20989:0x26bbfb4e84674c63'
          '!8m2!3d52.5162746!4d13.3777041!16zL20vMDFfM2M');
      expect(z.hatPunkt, isTrue);
      expect(z.lat, closeTo(52.5162746, 1e-9));
      expect(z.lon, closeTo(13.3777041, 1e-9), reason: 'die Nadel, nicht @');
      expect(z.name, 'Brandenburger Tor');
      expect(z.kurzlink, isNull);
      expect(z.suchtext, isNull);
    });

    test('ohne Nadel gilt die Mitte', () {
      final z = Kartenlink.lesen(
          'https://www.google.com/maps/@52.5200,13.4050,15z');
      expect(z.lat, closeTo(52.52, 1e-9));
      expect(z.lon, closeTo(13.405, 1e-9));
    });

    test('bei einer Route zaehlt das letzte Paar — das ist das Ziel', () {
      final z = Kartenlink.lesen(
          'https://www.google.com/maps/dir/Start/Ziel/data=!4m14'
          '!1m5!3d53.5511!4d9.9937!1m5!3d52.5163!4d13.3777');
      expect(z.lat, closeTo(52.5163, 1e-9));
      expect(z.lon, closeTo(13.3777, 1e-9));
    });

    test('der Name kommt aus dem Pfad, lesbar gemacht', () {
      final z = Kartenlink.lesen(
          'https://www.google.com/maps/place/Caf%C3%A9+Nord,+Hauptstra%C3'
          '%9Fe+5/@52.5,13.4,17z');
      expect(z.name, 'Café Nord, Hauptstraße 5');
    });

    test('steht im Pfad die Koordinate, ist das kein Name', () {
      final z = Kartenlink.lesen(
          'https://www.google.com/maps/place/52.5162746,13.3777041');
      expect(z.hatPunkt, isTrue);
      expect(z.name, isNull);
    });
  });

  group('Kurze Links', () {
    test('maps.app.goo.gl kommt als Kurzlink zurueck, nicht als Fehler', () {
      // Der Parser geht absichtlich nicht selbst ins Netz: sonst waere
      // genau der Teil, der schiefgeht, nicht pruefbar.
      final z = Kartenlink.lesen('https://maps.app.goo.gl/abC123XyZ');
      expect(z.kurzlink, isNotNull);
      expect(z.kurzlink.toString(), 'https://maps.app.goo.gl/abC123XyZ');
      expect(z.hatPunkt, isFalse);
      expect(z.leer, isFalse, reason: 'es ist etwas da, nur noch nicht fertig');
    });

    test('auch mit Anhaengsel vom Teilen-Knopf', () {
      final z = Kartenlink.lesen('https://maps.app.goo.gl/abC123?g_st=ic');
      expect(z.kurzlink, isNotNull);
    });

    test('goo.gl und g.page zaehlen auch', () {
      expect(Kartenlink.lesen('https://goo.gl/maps/xyz').kurzlink, isNotNull);
      expect(Kartenlink.lesen('https://g.page/laden').kurzlink, isNotNull);
    });
  });

  group('Andere Schreibweisen', () {
    test('api=1 mit Koordinaten', () {
      final z = Kartenlink.lesen('https://www.google.com/maps/search/'
          '?api=1&query=52.5162746%2C13.3777041');
      expect(z.lat, closeTo(52.5162746, 1e-9));
      expect(z.lon, closeTo(13.3777041, 1e-9));
    });

    test('api=1 mit Namen wird zum Suchtext', () {
      final z = Kartenlink.lesen('https://www.google.com/maps/dir/'
          '?api=1&destination=Brandenburger+Tor,+Berlin');
      expect(z.hatPunkt, isFalse);
      expect(z.suchtext, 'Brandenburger Tor, Berlin');
      expect(z.name, 'Brandenburger Tor, Berlin');
    });

    test('geo: mit Namen in Klammern', () {
      final z = Kartenlink.lesen('geo:52.5162746,13.3777041'
          '?q=52.5162746,13.3777041(Brandenburger%20Tor)');
      expect(z.lat, closeTo(52.5162746, 1e-9));
      expect(z.name, 'Brandenburger Tor');
    });

    test('OpenStreetMap', () {
      final z = Kartenlink.lesen(
          'https://www.openstreetmap.org/#map=17/52.5162/13.3777');
      expect(z.lat, closeTo(52.5162, 1e-9));
      expect(z.lon, closeTo(13.3777, 1e-9));
    });

    test('blanke Koordinaten, mit und ohne Leerzeichen', () {
      for (final text in ['52.5162746, 13.3777041', '52.5162746,13.3777041']) {
        final z = Kartenlink.lesen(text);
        expect(z.hatPunkt, isTrue, reason: text);
        expect(z.lat, closeTo(52.5162746, 1e-9));
      }
    });
  });

  group('Was kein Link ist', () {
    test('eine Adresse bleibt Suchtext', () {
      final z = Kartenlink.lesen('Hauptstraße 5, 12345 Musterstadt');
      expect(z.hatPunkt, isFalse);
      expect(z.kurzlink, isNull);
      expect(z.suchtext, 'Hauptstraße 5, 12345 Musterstadt');
    });

    test('leer bleibt leer', () {
      expect(Kartenlink.lesen('').leer, isTrue);
      expect(Kartenlink.lesen('   ').leer, isTrue);
    });

    test('Zahlen ausserhalb der Erde sind keine Koordinaten', () {
      final z = Kartenlink.lesen('95.0, 200.0');
      expect(z.hatPunkt, isFalse);
      expect(z.suchtext, '95.0, 200.0');
    });
  });

  group('Nicht abstuerzen', () {
    test('ein Link mitten im Satz wird gefunden, ohne den Punkt am Ende', () {
      final z = Kartenlink.lesen('Schau mal hier: '
          'https://www.google.com/maps/@52.5200,13.4050,15z.');
      expect(z.lat, closeTo(52.52, 1e-9));
    });

    test('kaputte Prozentkodierung wirft nicht', () {
      final z = Kartenlink.lesen('https://www.google.com/maps/search/'
          '?api=1&query=%ZZ');
      expect(z, isNotNull);
    });

    test('Unsinn mit http davor wirft nicht', () {
      expect(() => Kartenlink.lesen('http://'), returnsNormally);
      expect(() => Kartenlink.lesen('https://%%%'), returnsNormally);
    });
  });

  group('Der Ladenname vor der Adresse', () {
    // Ein geteilter Ortslink sieht so aus - ohne jede Koordinate. Wer den
    // ganzen Satz dem Geocoder vorlegt, bekommt irgendetwas zurueck: hier
    // kam einmal eine Arztpraxis in Osnabrück heraus.
    const echt = 'https://www.google.com/maps/place/'
        'Meller+Kebap+Haus,+Kampstra%C3%9Fe+13,+49324+Melle/'
        'data=!4m2!3m1!1s0x47ba1d420b6059d9:0x478a0e7525b09991!18m1!1e1'
        '?utm_source=mstt_1&entry=gps';

    test('gesucht wird nur nach der Adresse', () {
      final ziel = Kartenlink.lesen(echt);
      expect(ziel.hatPunkt, isFalse, reason: 'da steht keine Koordinate');
      expect(ziel.suchtext, 'Kampstraße 13, 49324 Melle');
    });

    test('der Name bleibt als Beschriftung stehen', () {
      expect(Kartenlink.lesen(echt).name,
          'Meller Kebap Haus, Kampstraße 13, 49324 Melle');
    });

    test('die Adresse wird aus der Zeile geschnitten', () {
      expect(Kartenlink.adressteil('Meller Kebap Haus, Kampstraße 13, '
          '49324 Melle'), 'Kampstraße 13, 49324 Melle');
      expect(
          Kartenlink.adressteil('Zoo Osnabrück, Am Waldzoo 2-3, '
              '49082 Osnabrück'),
          'Am Waldzoo 2-3, 49082 Osnabrück');
    });

    test('ohne Hausnummer bleibt der Ort stehen', () {
      expect(Kartenlink.adressteil('Eisstadion, 49324 Melle'),
          '49324 Melle');
    });

    test('eine reine Adresse bleibt unberührt', () {
      expect(Kartenlink.adressteil('Kampstraße 13, 49324 Melle'), isNull,
          reason: 'da steht kein Name davor, nichts abzuschneiden');
      expect(Kartenlink.adressteil('Melle'), isNull);
      expect(Kartenlink.adressteil('Hauptstraße 5, Berlin'), isNull);
    });

    test('ein Umlaut im Link wirft das Lesen nicht um', () {
      // Uri.decodeComponent warf hier - und mit ihm flog der ganze Link
      // weg, samt Adresse. Herausgekommen ist dann irgendein Ort.
      expect(() => Kartenlink.lesen(echt), returnsNormally);
      expect(Kartenlink.lesen(echt).leer, isFalse);
    });

    test('eine Koordinate im Link sticht die Adresse', () {
      final ziel = Kartenlink.lesen(
          'https://www.google.com/maps/place/Meller+Kebap+Haus,+'
          'Kampstra%C3%9Fe+13,+49324+Melle/data=!8m2!3d52.2036!4d8.3395');
      expect(ziel.hatPunkt, isTrue);
      expect(ziel.lat, 52.2036);
    });
  });

  group('istKartenlink', () {
    test('erkennt Karten und laesst Adressen in Ruhe', () {
      expect(Kartenlink.istKartenlink('https://maps.app.goo.gl/x'), isTrue);
      expect(
          Kartenlink.istKartenlink(
              'https://www.google.com/maps/place/Tor/@52.5,13.4,17z'),
          isTrue);
      expect(Kartenlink.istKartenlink('geo:52.5,13.4'), isTrue);
      expect(Kartenlink.istKartenlink('Hauptstraße 5'), isFalse);
      expect(Kartenlink.istKartenlink('52.5, 13.4'), isFalse);
      expect(Kartenlink.istKartenlink('https://example.com/seite'), isFalse);
    });
  });
}
