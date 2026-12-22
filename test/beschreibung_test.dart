import 'package:flutter_test/flutter_test.dart';
import 'package:kalender/services/beschreibung.dart';

/// Exchange schickt die Beschreibung eines Termins als ganze HTML-Seite.
/// Im Tipp-Fenster stand dann der Quelltext statt dessen, was drinsteht.
void main() {
  group('Eine Beschreibung lesbar machen', () {
    test('was von Hand getippt ist, bleibt wie es ist', () {
      const roh = 'Unterlagen mitbringen\nParkhaus Ebene 2';
      expect(Beschreibung.lesbar(roh), roh);
    });

    test('nur die Leerzeichen am Rand fallen weg', () {
      expect(Beschreibung.lesbar('  Pause  '), 'Pause');
    });

    test('die ganze Seite von Exchange', () {
      const roh = '<html><head><meta http-equiv="Content-Type" '
          'content="text/html; charset=utf-8">'
          '<meta name="Generator" content="Microsoft Exchange Server">'
          '<style></style></head><body><font size="2">'
          '<span style="font-size:11pt;"><div class="PlainText">'
          'Bitte p&uuml;nktlich sein</div></span></font></body></html>';
      expect(Beschreibung.lesbar(roh), 'Bitte pünktlich sein');
    });

    test('eine Seite ganz ohne Text wird leer', () {
      const roh = '<html><head><style>p{color:red}</style></head>'
          '<body><div>&nbsp;</div></body></html>';
      expect(Beschreibung.lesbar(roh), '');
    });

    test('Absaetze und Umbrueche werden Zeilen', () {
      expect(Beschreibung.lesbar('<p>Eins</p><p>Zwei</p>'), 'Eins\nZwei');
      expect(Beschreibung.lesbar('Eins<br>Zwei<br />Drei'), 'Eins\nZwei\nDrei');
    });

    test('mehr als eine Leerzeile wird zu einer', () {
      expect(Beschreibung.lesbar('<p>A</p><p></p><p></p><p></p><p>B</p>'),
          'A\n\nB');
    });

    test('was im Kopf steht, kommt nicht mit', () {
      const roh = '<html><head><script>alert(1)</script>'
          '<style>body{margin:0}</style></head><body>Termin</body></html>';
      expect(Beschreibung.lesbar(roh), 'Termin');
    });

    test('Umlaute und Zeichen mit Namen', () {
      expect(
          Beschreibung.lesbar(
              '<p>Gr&ouml;&szlig;e &amp; Preis: 5&euro; &ndash; 7&euro;</p>'),
          'Größe & Preis: 5€ – 7€');
    });

    test('Zeichen als Zahl, auch hexadezimal', () {
      expect(Beschreibung.lesbar('<p>Caf&#233; &#x2013; 8 Uhr</p>'),
          'Café – 8 Uhr');
    });

    test('Unsinn als Zahl bleibt stehen', () {
      // Lieber der Code im Text als ein Zeichen, das niemand sehen kann.
      expect(Beschreibung.lesbar('<p>&#0; &#999999999;</p>'),
          '&#0; &#999999999;');
    });

    test('zweimal geputzt aendert nichts mehr', () {
      const roh = '<div>Erst <b>fett</b>, dann<br>neue Zeile</div>';
      final einmal = Beschreibung.lesbar(roh);
      expect(Beschreibung.lesbar(einmal), einmal);
      expect(einmal, 'Erst fett, dann\nneue Zeile');
    });

    test('ein Groesserzeichen im Text kostet den Rest der Zeile', () {
      // Bewusst in Kauf genommen: ohne spitze Klammer wird gar nicht
      // geputzt, und mit einer ist nicht zu entscheiden, ob sie zu einer
      // Marke gehoert. Eine ganze HTML-Seite im Weg waere schlimmer.
      expect(Beschreibung.lesbar('Ab 5 <del> Stueck'), 'Ab 5 Stueck');
    });

    test('leer bleibt leer', () {
      expect(Beschreibung.lesbar(''), '');
    });
  });
}
