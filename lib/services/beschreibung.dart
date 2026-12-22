/// Macht aus einer Terminbeschreibung lesbaren Text.
///
/// Exchange und Outlook schicken die Beschreibung eines Termins gern als
/// ganze HTML-Seite — mit Kopf, Stilangaben und allem. Ungefiltert stand
/// im Tipp-Fenster dann `<html><head><meta http-equiv=...` statt dessen,
/// was drinsteht, und das Fenster lief ueber die Knoepfe hinaus.
///
/// Reine Rechnung: kein Bildschirm, keine Datenbank. Kein vollstaendiger
/// HTML-Leser und keiner, der es sein will — es geht darum, den Text
/// wieder sichtbar zu machen, nicht darum, Formatierung zu erhalten.
class Beschreibung {
  /// Was zwischen diesen Marken steht, ist kein Text fuer Menschen.
  static final _unsichtbar = RegExp(
      r'<(script|style|head)[^>]*>.*?</\1>',
      caseSensitive: false, dotAll: true);

  /// Marken, hinter denen eine neue Zeile anfaengt.
  static final _umbruch = RegExp(
      r'<\s*(br|/p|/div|/tr|/li|/h[1-6])[^>]*>',
      caseSensitive: false);

  static final _marke = RegExp(r'<[^>]*>', dotAll: true);
  static final _zahlCode = RegExp(r'&#(x?)([0-9a-fA-F]+);');
  static final _vieleLeerzeichen = RegExp(r'[ \t]+');
  static final _vieleZeilen = RegExp(r'\n{3,}');

  static const _namen = {
    '&nbsp;': ' ',
    '&amp;': '&',
    '&lt;': '<',
    '&gt;': '>',
    '&quot;': '"',
    '&apos;': "'",
    '&auml;': 'ä',
    '&ouml;': 'ö',
    '&uuml;': 'ü',
    '&Auml;': 'Ä',
    '&Ouml;': 'Ö',
    '&Uuml;': 'Ü',
    '&szlig;': 'ß',
    '&euro;': '€',
    '&ndash;': '–',
    '&mdash;': '—',
    '&hellip;': '…',
    '&laquo;': '«',
    '&raquo;': '»',
    '&bull;': '•',
  };

  /// [roh] als Text, den man lesen kann.
  ///
  /// Steht keine spitze Klammer drin, bleibt alles, wie es ist: eine
  /// Beschreibung, die jemand von Hand getippt hat, soll niemand
  /// umschreiben. Mit `5 < 7` im Text verliert man im schlimmsten Fall
  /// ein Stueck — dafuer ist eine ganze HTML-Seite nicht mehr im Weg.
  static String lesbar(String roh) {
    if (!roh.contains('<')) return roh.trim();
    var t = roh.replaceAll(_unsichtbar, '');
    t = t.replaceAll(_umbruch, '\n');
    t = t.replaceAll(_marke, '');
    t = _entitaeten(t);
    // Erst jetzt aufraeumen: vorher stuenden die Leerzeichen aus dem
    // Quelltext noch drin, die zwischen den Marken lagen.
    t = t
        .split('\n')
        .map((z) => z.replaceAll(_vieleLeerzeichen, ' ').trim())
        .join('\n');
    t = t.replaceAll(_vieleZeilen, '\n\n');
    return t.trim();
  }

  static String _entitaeten(String t) {
    var out = t;
    _namen.forEach((von, nach) => out = out.replaceAll(von, nach));
    return out.replaceAllMapped(_zahlCode, (m) {
      final zahl = int.tryParse(m[2]!, radix: m[1] == 'x' ? 16 : 10);
      // Steuerzeichen und Unsinn bleiben, wie sie sind — lieber der Code
      // im Text als ein Zeichen, das niemand sehen kann.
      if (zahl == null || zahl < 32 || zahl > 0x10FFFF) return m[0]!;
      return String.fromCharCode(zahl);
    });
  }
}
