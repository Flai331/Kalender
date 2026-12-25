/// Wo die Sonne an einem Tag steht, in Minuten nach Mitternacht Ortszeit.
///
/// Alles `null` und beide Schalter `false` gibt es nicht: entweder es gibt
/// Zeiten, oder einer der beiden Sonderfaelle gilt (Polartag, Polarnacht).
class Sonnenlauf {
  /// Der obere Rand beruehrt den Horizont.
  final int? aufgang;
  final int? untergang;

  /// Anfang und Ende der buergerlichen Daemmerung: die Sonne steht 6 Grad
  /// unter dem Horizont, draussen reicht das Licht gerade noch zum Lesen.
  final int? daemmerungAb;
  final int? daemmerungBis;

  /// Erstes und letztes Licht: die Sonne steht 12 Grad unter dem
  /// Horizont. Davor ist der Himmel schwarz, danach faerbt er sich. Hier
  /// faengt der Verlauf an, nicht erst bei der buergerlichen Daemmerung —
  /// die dauert im Sommer keine halbe Stunde, und ein Farbverlauf ueber
  /// eine halbe Stunde sieht aus wie ein Strich.
  final int? erstesLicht;
  final int? letztesLicht;

  /// Die Sonne geht an diesem Tag nicht unter.
  final bool durchgehendHell;

  /// Es wird nicht einmal mehr daemmrig.
  final bool durchgehendDunkel;

  const Sonnenlauf({
    this.aufgang,
    this.untergang,
    this.daemmerungAb,
    this.daemmerungBis,
    this.erstesLicht,
    this.letztesLicht,
    this.durchgehendHell = false,
    this.durchgehendDunkel = false,
  });

  /// Wie lang es hell ist, in Minuten. Fuer den Polartag der ganze Tag.
  int get helleMinuten {
    if (durchgehendHell) return 24 * 60;
    if (aufgang == null || untergang == null) return 0;
    return untergang! - aufgang!;
  }

  @override
  bool operator ==(Object other) =>
      other is Sonnenlauf &&
      other.aufgang == aufgang &&
      other.untergang == untergang &&
      other.daemmerungAb == daemmerungAb &&
      other.daemmerungBis == daemmerungBis &&
      other.erstesLicht == erstesLicht &&
      other.letztesLicht == letztesLicht &&
      other.durchgehendHell == durchgehendHell &&
      other.durchgehendDunkel == durchgehendDunkel;

  @override
  int get hashCode => Object.hash(aufgang, untergang, daemmerungAb,
      daemmerungBis, erstesLicht, letztesLicht, durchgehendHell,
      durchgehendDunkel);

  @override
  String toString() => 'Sonnenlauf(auf: $aufgang, unter: $untergang, '
      'daemmerung: $daemmerungAb-$daemmerungBis, '
      'hell: $durchgehendHell, dunkel: $durchgehendDunkel)';
}
