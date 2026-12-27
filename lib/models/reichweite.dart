/// Wie weit eine Aenderung an einer Serie reicht.
///
/// Ein Termin aus einer Wiederholung ist kein Termin, sondern einer von
/// vielen. Wer ihn loescht oder aendert, meint mal nur diesen einen (der
/// Zahnarzt faellt diese Woche aus), mal alles ab hier (ab Januar eine
/// Stunde spaeter), mal die ganze Serie (das Training gibt es nicht mehr).
/// Die App kann das nicht erraten - also fragt sie.
enum Reichweite {
  nurDieser('Nur dieser Termin'),
  dieserUndFolgende('Dieser und alle folgenden'),
  ganzeSerie('Die ganze Serie');

  const Reichweite(this.label);

  final String label;

  /// Ob dafuer die Serie selbst angefasst wird - und nicht nur die eine
  /// Wiederholung herausgeloest.
  bool get trifftSerie => this != Reichweite.nurDieser;
}
