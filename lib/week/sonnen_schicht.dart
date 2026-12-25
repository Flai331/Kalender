import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:kalender/models/sonnenlauf.dart';

/// Der Farbverlauf hinter dem Tag: Nacht, Daemmerung, Tag, Daemmerung,
/// Nacht.
///
/// Nachts ist die Farbe durchsichtig. Die App ist ohnehin dunkel — noch
/// dunkler wuerde nur die Schrift schlucken. Hell wird also dazugemalt,
/// nicht Dunkel.
class Sonnenfarben {
  const Sonnenfarben._();

  /// Nichts: der gewohnte dunkle Hintergrund.
  static const nacht = Color(0x00000000);

  /// Die blaue Stunde vor dem Aufgang und nach dem Untergang.
  static const daemmerung = Color(0x3D2E3C85);

  /// Der warme Streifen genau am Horizont.
  static const glut = Color(0x40FF8A3D);

  /// Tageslicht: ein Hauch heller als der Hintergrund, leicht warm.
  static const tag = Color(0x1FFFF1D0);

  /// Wie lang der Uebergang von der Glut in den vollen Tag dauert.
  static const int uebergangMinuten = 50;
}

/// Ein Punkt im Verlauf: die Minute nach Mitternacht und die Farbe dort.
typedef Lichtpunkt = ({int minute, Color farbe});

/// Die Farbpunkte eines Tages, von Mitternacht bis Mitternacht.
///
/// Leer, wenn es nichts zu malen gibt (Polarnacht): dann bleibt der
/// Hintergrund, wie er ist.
List<Lichtpunkt> lichtpunkte(Sonnenlauf lauf) {
  if (lauf.durchgehendDunkel) return const [];
  if (lauf.durchgehendHell) {
    return const [
      (minute: 0, farbe: Sonnenfarben.tag),
      (minute: 24 * 60, farbe: Sonnenfarben.tag),
    ];
  }

  final auf = lauf.aufgang;
  final unter = lauf.untergang;
  final ab = lauf.daemmerungAb;
  final bis = lauf.daemmerungBis;

  // Die Sonne kommt nicht ueber den Horizont, es wird aber daemmrig:
  // ein heller Bogen um die Mittagszeit, ohne Glut.
  if (auf == null || unter == null) {
    if (ab == null || bis == null) return const [];
    return [
      (minute: 0, farbe: Sonnenfarben.nacht),
      (minute: ab, farbe: Sonnenfarben.nacht),
      (minute: (ab + bis) ~/ 2, farbe: Sonnenfarben.daemmerung),
      (minute: bis, farbe: Sonnenfarben.nacht),
      (minute: 24 * 60, farbe: Sonnenfarben.nacht),
    ];
  }

  // Der Tag kann kuerzer sein als zwei Uebergaenge: im Dezember sind es
  // hier gut sieben Stunden, in Nordnorwegen eine halbe. Darum nie ueber
  // die Mitte hinaus.
  final mitte = (auf + unter) ~/ 2;
  final hellAb = math.min(auf + Sonnenfarben.uebergangMinuten, mitte);
  final hellBis = math.max(unter - Sonnenfarben.uebergangMinuten, mitte);

  // Nacht → Blau → Glut → Tag und wieder zurueck. Das Blau faengt beim
  // ersten Licht an; fehlt das (hohe Breiten im Sommer), tut es die halbe
  // Strecke bis zur buergerlichen Daemmerung auch.
  final blauAuf = ab ?? auf;
  final blauZu = bis ?? unter;
  final punkte = <Lichtpunkt>[
    (minute: 0, farbe: Sonnenfarben.nacht),
    (minute: lauf.erstesLicht ?? math.max(0, blauAuf - 30),
        farbe: Sonnenfarben.nacht),
    if (ab != null) (minute: ab, farbe: Sonnenfarben.daemmerung),
    (minute: auf, farbe: Sonnenfarben.glut),
    (minute: hellAb, farbe: Sonnenfarben.tag),
    (minute: hellBis, farbe: Sonnenfarben.tag),
    (minute: unter, farbe: Sonnenfarben.glut),
    if (bis != null) (minute: bis, farbe: Sonnenfarben.daemmerung),
    (minute: lauf.letztesLicht ?? math.min(24 * 60, blauZu + 30),
        farbe: Sonnenfarben.nacht),
    (minute: 24 * 60, farbe: Sonnenfarben.nacht),
  ];

  // Streng aufsteigend machen: an kurzen Tagen in hohen Breiten koennen
  // sich die Punkte sonst ueberholen, und ein Verlauf mit ruecklaeufigen
  // Stellen bringt Flutter zum Anhalten.
  var vorher = -1;
  return [
    for (final p in punkte)
      if (p.minute >= vorher) (() {
        vorher = p.minute;
        return p;
      })()
  ];
}

/// Die Farbe zu einer Minute, zwischen den Punkten gemischt.
Color farbeZurMinute(List<Lichtpunkt> punkte, int minute) {
  if (punkte.isEmpty) return Sonnenfarben.nacht;
  if (minute <= punkte.first.minute) return punkte.first.farbe;
  if (minute >= punkte.last.minute) return punkte.last.farbe;
  for (var i = 0; i < punkte.length - 1; i++) {
    final a = punkte[i];
    final b = punkte[i + 1];
    if (minute < a.minute || minute > b.minute) continue;
    if (b.minute == a.minute) return b.farbe;
    final t = (minute - a.minute) / (b.minute - a.minute);
    return Color.lerp(a.farbe, b.farbe, t) ?? a.farbe;
  }
  return punkte.last.farbe;
}

/// Der Verlauf fuer den sichtbaren Ausschnitt einer Tagesspalte.
///
/// `null` heisst: hier ist nichts zu malen.
LinearGradient? sonnenVerlauf(
  Sonnenlauf? lauf, {
  required int vonMinute,
  required int bisMinute,
}) {
  if (lauf == null || bisMinute <= vonMinute) return null;
  final punkte = lichtpunkte(lauf);
  if (punkte.isEmpty) return null;

  // Die Raender werden ausgerechnet, nicht abgeschnitten: faengt die
  // Ansicht um 8 Uhr an und ging die Sonne um 5 auf, soll oben voller Tag
  // stehen und nicht die Glut von damals.
  final spanne = (bisMinute - vonMinute).toDouble();
  final innen = punkte.where((p) => p.minute > vonMinute && p.minute < bisMinute);
  final farben = <Color>[
    farbeZurMinute(punkte, vonMinute),
    for (final p in innen) p.farbe,
    farbeZurMinute(punkte, bisMinute),
  ];
  final stellen = <double>[
    0.0,
    for (final p in innen) ((p.minute - vonMinute) / spanne).clamp(0.0, 1.0),
    1.0,
  ];

  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: farben,
    stops: stellen,
  );
}

/// Legt den Verlauf hinter einen Tag.
///
/// Ganz unten im Stapel: Raster, Termine und To-dos liegen darueber.
class SonnenSchicht extends StatelessWidget {
  final Sonnenlauf? lauf;
  final int vonMinute;
  final int bisMinute;

  const SonnenSchicht({
    super.key,
    required this.lauf,
    required this.vonMinute,
    required this.bisMinute,
  });

  @override
  Widget build(BuildContext context) {
    final verlauf =
        sonnenVerlauf(lauf, vonMinute: vonMinute, bisMinute: bisMinute);
    if (verlauf == null) return const SizedBox.shrink();
    return DecoratedBox(decoration: BoxDecoration(gradient: verlauf));
  }
}
