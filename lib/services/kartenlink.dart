/// Ein Ziel, so weit es sich aus einem Text herauslesen liess.
///
/// Genau eines der drei Dinge traegt etwas, und in dieser Reihenfolge ist
/// damit etwas anzufangen:
///
/// * [lat] und [lon] — fertig, es muss nichts mehr gefragt werden.
/// * [kurzlink] — erst der Weiterleitung folgen und das Ergebnis noch
///   einmal durch [Kartenlink.lesen] schicken.
/// * [suchtext] — der Geocoder des Geraets muss die Adresse nachschlagen.
///
/// [name] steht unabhaengig davon: die Beschriftung, die im Link stand.
/// Gut genug, um das Adressfeld damit zu fuellen.
typedef Kartenziel = ({
  double? lat,
  double? lon,
  Uri? kurzlink,
  String? suchtext,
  String? name,
});

extension Kartenzielpruefung on Kartenziel {
  /// Steht der Punkt schon fest?
  bool get hatPunkt => lat != null && lon != null;

  /// War ueberhaupt nichts zu holen?
  bool get leer => !hatPunkt && kurzlink == null && suchtext == null;
}

/// Liest Google-Maps-Links, `geo:`-Adressen und blanke Koordinaten.
///
/// Reines Rechnen auf Text: kein Netz, kein Plugin, keine Erlaubnis. Was
/// sich nur ueber eine Weiterleitung aufloesen laesst — die kurzen
/// `maps.app.goo.gl`-Links aus dem Teilen-Knopf — kommt als
/// [Kartenziel.kurzlink] zurueck, statt dass hier heimlich eine Anfrage
/// rausginge. Netz gehoert in den Dienst, nicht in den Parser: sonst liesse
/// sich das hier nicht pruefen, und genau das ist der Teil, der schiefgeht.
class Kartenlink {
  Kartenlink._();

  static const Kartenziel nichts =
      (lat: null, lon: null, kurzlink: null, suchtext: null, name: null);

  /// Hosts, hinter denen sich die eigentliche Adresse erst versteckt.
  static const Set<String> _kurzHosts = {
    'maps.app.goo.gl',
    'goo.gl',
    'g.page',
  };

  /// Abfrage-Werte, in denen ein Ziel stehen kann — als Koordinaten oder
  /// als Text. Die Reihenfolge ist die Reihenfolge der Genauigkeit.
  static const List<String> _zielFelder = [
    'destination',
    'query',
    'daddr',
    'q',
    'll',
    'center',
  ];

  /// Der Hauptweg: Text rein, Ziel raus.
  static Kartenziel lesen(String text) {
    final roh = text.trim();
    if (roh.isEmpty) return nichts;

    final uri = _ersteUri(roh);
    if (uri != null) return _ausUri(uri);

    final punkt = _koordinaten(roh);
    if (punkt != null) {
      return (
        lat: punkt.$1,
        lon: punkt.$2,
        kurzlink: null,
        suchtext: null,
        name: null,
      );
    }
    // Kein Link, keine Koordinaten: dann ist es eine Adresse.
    return (
      lat: null,
      lon: null,
      kurzlink: null,
      suchtext: roh,
      name: null,
    );
  }

  /// Ist das ueberhaupt ein Link auf eine Karte? Fuer die Oberflaeche, die
  /// „Adresse" und „Link" verschieden beschriftet.
  static bool istKartenlink(String text) {
    final uri = _ersteUri(text.trim());
    if (uri == null) return false;
    if (uri.scheme == 'geo') return true;
    final host = uri.host.toLowerCase();
    if (_kurzHosts.contains(host)) return true;
    return host.contains('google.') && uri.path.contains('map') ||
        host == 'maps.google.com' ||
        host.endsWith('openstreetmap.org') ||
        host.endsWith('maps.apple.com');
  }

  // ── Zerlegen ────────────────────────────────────────────────────────────

  static Kartenziel _ausUri(Uri uri) {
    if (uri.scheme == 'geo') return _ausGeo(uri);

    if (_kurzHosts.contains(uri.host.toLowerCase())) {
      return (
        lat: null,
        lon: null,
        kurzlink: uri,
        suchtext: null,
        name: null,
      );
    }

    final name = _name(uri);
    final punkt = _punkt(uri);
    if (punkt != null) {
      return (
        lat: punkt.$1,
        lon: punkt.$2,
        kurzlink: null,
        suchtext: null,
        name: name,
      );
    }
    // Ohne Koordinaten bleibt der Text — der Geocoder kann damit noch was
    // anfangen, wir hier nicht. Ein Ladenname davor fuehrt ihn aber in die
    // Irre, darum zuerst die reine Adresse.
    return (
      lat: null,
      lon: null,
      kurzlink: null,
      suchtext: _suchtext(uri) ?? adressteil(name ?? '') ?? name,
      name: name,
    );
  }

  /// `geo:52.5,13.4?q=52.5,13.4(Brandenburger Tor)`
  static Kartenziel _ausGeo(Uri uri) {
    final name = _klammerName(uri.query);
    final punkt = _koordinaten(uri.path) ??
        _koordinaten(_abfrage(uri)['q'] ?? '');
    return (
      lat: punkt?.$1,
      lon: punkt?.$2,
      kurzlink: null,
      suchtext: punkt == null ? name : null,
      name: name,
    );
  }

  /// Wo der Punkt steckt, von genau nach ungenau.
  ///
  /// Die Nadel (`!3d`/`!4d`) ist der Ort selbst; das `@` davor ist nur die
  /// Mitte des Kartenausschnitts und kann daneben liegen, wenn beim Teilen
  /// gerade woanders hingescrollt war.
  static (double, double)? _punkt(Uri uri) {
    final ganz = uri.toString();

    // Die Nadel eines Ortes steht als !8m2!3d<lat>!4d<lon>.
    final nadel = RegExp(r'!8m2!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)')
        .firstMatch(ganz);
    final ausNadel = _paar(nadel);
    if (ausNadel != null) return ausNadel;

    // Sonst das letzte 3d/4d-Paar: bei einer Route ist das Ziel das letzte.
    final alle = RegExp(r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)')
        .allMatches(ganz);
    if (alle.isNotEmpty) {
      final letzte = _paar(alle.last);
      if (letzte != null) return letzte;
    }

    final abfrage = _abfrage(uri);
    for (final feld in _zielFelder) {
      final wert = abfrage[feld];
      if (wert == null) continue;
      final punkt = _koordinaten(wert);
      if (punkt != null) return punkt;
    }

    // @52.5162746,13.3755154,17z — die dritte Zahl ist die Zoomstufe.
    final mitte = RegExp(r'@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)')
        .firstMatch(uri.path);
    final ausMitte = _paar(mitte);
    if (ausMitte != null) return ausMitte;

    // OpenStreetMap: #map=17/52.5162/13.3777
    final osm = RegExp(r'map=\d+(?:\.\d+)?/(-?\d+(?:\.\d+)?)/'
            r'(-?\d+(?:\.\d+)?)')
        .firstMatch(uri.fragment);
    final ausOsm = _paar(osm);
    if (ausOsm != null) return ausOsm;

    // /maps/place/52.5162746,13.3777041
    //
    // Ueber _lesbar, nicht ueber Uri.decodeComponent: das wirft bei
    // Zeichen, die Google ungefragt mitschickt, und riss damit das Lesen
    // des ganzen Links ab - der Ort war dann einfach weg.
    for (final teil in uri.pathSegments) {
      final punkt = _koordinaten(_lesbar(teil));
      if (punkt != null) return punkt;
    }
    return null;
  }

  /// Die reine Adresse aus einer Zeile, die mit einem Namen anfaengt.
  ///
  /// Google schreibt in einen geteilten Ortslink den Namen des Ladens vor
  /// die Adresse: `Meller Kebap Haus, Kampstrasse 13, 49324 Melle`. Der
  /// Geocoder sucht dann nach dem ganzen Satz, findet den Laden nicht und
  /// nimmt, was am aehnlichsten klingt - einmal war das eine Arztpraxis
  /// zwei Staedte weiter. Mit `Kampstrasse 13, 49324 Melle` findet er die
  /// Stelle dagegen sicher.
  ///
  /// Null heisst: da steht kein Name davor, der Text taugt so wie er ist.
  static String? adressteil(String text) {
    final teile = text
        .split(',')
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (teile.length < 2) return null;
    // Die Zeile mit der Postleitzahl: davor steht die Strasse.
    final plz = teile.indexWhere((t) => RegExp(r'^\d{4,5}\s+\S').hasMatch(t));
    if (plz < 1) return null;
    final strasse = RegExp(r'\d').hasMatch(teile[plz - 1]) ? plz - 1 : plz;
    if (strasse < 1) return null;
    return teile.sublist(strasse).join(', ');
  }

  /// Die Beschriftung aus `/maps/place/<name>/…`.
  static String? _name(Uri uri) {
    final teile = uri.pathSegments;
    final i = teile.indexOf('place');
    if (i >= 0 && i + 1 < teile.length) {
      final text = _lesbar(teile[i + 1]);
      // Steht dort die Koordinate selbst, ist das kein Name.
      if (text.isNotEmpty && _koordinaten(text) == null) return text;
    }
    final abfrage = _abfrage(uri);
    for (final feld in _zielFelder) {
      final wert = abfrage[feld];
      if (wert == null || wert.isEmpty) continue;
      if (_koordinaten(wert) != null) continue;
      return _lesbar(wert);
    }
    return null;
  }

  /// Was man dem Geocoder vorlegen kann, wenn keine Koordinaten drinstehen.
  static String? _suchtext(Uri uri) {
    final abfrage = _abfrage(uri);
    for (final feld in _zielFelder) {
      final wert = abfrage[feld];
      if (wert != null && wert.trim().isNotEmpty) return _lesbar(wert);
    }
    return null;
  }

  // ── Kleinkram ───────────────────────────────────────────────────────────

  /// Der erste Link im Text. Leute fuegen ein ganzes „Schau mal: …" ein.
  static Uri? _ersteUri(String text) {
    final treffer =
        RegExp(r'(?:https?://|geo:)\S+', caseSensitive: false).firstMatch(text);
    if (treffer == null) return null;
    final roh = _ohneSatzzeichen(treffer.group(0)!);
    try {
      final uri = Uri.parse(roh);
      return uri.scheme.isEmpty ? null : uri;
    } catch (_) {
      return null;
    }
  }

  /// Zeichen, die am Ende eines Links zum Satz gehoeren und nicht zum Link.
  /// Das Ausrufezeichen fehlt mit Absicht: in Maps-Links traegt es die Nadel.
  static const String _satzEnde = '.,;:"\')]}';

  static const Map<String, String> _paarig = {')': '(', ']': '[', '}': '{'};

  /// Schneidet die Satzzeichen hinten ab — eine schliessende Klammer aber
  /// nur, wenn sie keine offene schliesst.
  ///
  /// `geo:…?q=…(Brandenburger Tor)` traegt den Namen genau in dieser
  /// Klammer. Wer sie als Satzzeichen wegwirft, verliert ihn, und zwar
  /// lautlos: herauskommt ein Punkt ohne Beschriftung.
  static String _ohneSatzzeichen(String roh) {
    var text = roh;
    while (text.isNotEmpty) {
      final letztes = text[text.length - 1];
      if (!_satzEnde.contains(letztes)) break;
      final offen = _paarig[letztes];
      if (offen != null && _mal(text, offen) >= _mal(text, letztes)) break;
      text = text.substring(0, text.length - 1);
    }
    return text;
  }

  static int _mal(String text, String zeichen) =>
      zeichen.allMatches(text).length;

  /// `Uri.queryParameters` wirft bei kaputter Prozentkodierung — und ein
  /// kaputter Link soll nur nichts finden, nicht die App anhalten.
  static Map<String, String> _abfrage(Uri uri) {
    try {
      return uri.queryParameters;
    } catch (_) {
      return const {};
    }
  }

  /// „52.5162746, 13.3777041" in beiden ueblichen Schreibweisen.
  static (double, double)? _koordinaten(String text) {
    final treffer = RegExp(
            r'^\s*(-?\d{1,2}(?:\.\d+)?)\s*[,;]\s*(-?\d{1,3}(?:\.\d+)?)\s*$')
        .firstMatch(text);
    return _paar(treffer);
  }

  /// Zwei Zahlen aus einem Treffer, aber nur wenn sie auf der Erde liegen.
  static (double, double)? _paar(RegExpMatch? treffer) {
    if (treffer == null) return null;
    final lat = double.tryParse(treffer.group(1)!);
    final lon = double.tryParse(treffer.group(2)!);
    if (lat == null || lon == null) return null;
    if (lat.abs() > 90 || lon.abs() > 180) return null;
    return (lat, lon);
  }

  /// `Brandenburger+Tor,+Berlin` → `Brandenburger Tor, Berlin`
  static String _lesbar(String roh) {
    var text = roh.replaceAll('+', ' ');
    try {
      text = Uri.decodeComponent(text);
    } catch (_) {
      // Halb kodierter Text ist immer noch besser als gar keiner.
    }
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  /// Der Name in Klammern hinter einer `geo:`-Abfrage.
  static String? _klammerName(String query) {
    final treffer = RegExp(r'\(([^)]+)\)').firstMatch(query);
    if (treffer == null) return null;
    final text = _lesbar(treffer.group(1)!);
    return text.isEmpty ? null : text;
  }
}
