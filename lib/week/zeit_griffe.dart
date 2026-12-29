import 'dart:async';

import 'package:flutter/material.dart';

import '../app_colors.dart';

/// Die Griffe zum Verziehen eines Blocks — oben und unten.
///
/// Sie stehen nicht dauernd da. Ein Block ist oft nur ein paar Pixel hoch;
/// ein Griff darauf verschlänge die Fläche zum Antippen, und beim Rollen
/// durch den Tag käme man ihm ständig in die Quere. Darum erscheinen sie
/// erst, wenn man den Block losgelassen hat: lange drücken verschiebt wie
/// bisher, und danach bleiben die Griffe [sichtbar] stehen.
class ZeitGriffe {
  ZeitGriffe._();

  /// Wie lange die Griffe nach dem Loslassen stehen bleiben.
  static const Duration sichtbar = Duration(seconds: 6);

  /// Wessen Griffe gerade zu sehen sind. Null: keine.
  static final ValueNotifier<String?> aktiv = ValueNotifier<String?>(null);

  static Timer? _uhr;

  /// Zeigt die Griffe an diesem Block.
  static void zeigen(String id) {
    aktiv.value = id;
    _neuStarten();
  }

  /// Haelt die Uhr an, solange ein Finger am Griff liegt — sonst
  /// verschwaende er einem unter der Hand.
  static void festhalten() => _uhr?.cancel();

  /// Laesst sie nach dem Zug wieder laufen.
  static void weiterlaufen() => _neuStarten();

  static void weg() {
    _uhr?.cancel();
    _uhr = null;
    aktiv.value = null;
  }

  static void _neuStarten() {
    _uhr?.cancel();
    _uhr = Timer(sichtbar, () => aktiv.value = null);
  }

  /// Nur fuer Tests: ohne wartende Uhr aus der vorigen Pruefung.
  @visibleForTesting
  static void resetForTesting() => weg();
}

/// Der Balken selbst: ein Streifen mit zwei Strichen darin.
class Griff extends StatelessWidget {
  /// Oben oder unten am Block — nur fuer die Rundung.
  final bool oben;

  /// Faerbt sich, solange gezogen wird.
  final bool zieht;

  const Griff({super.key, required this.oben, this.zieht = false});

  /// Wie hoch der Streifen ist, auf den man zielen muss.
  static const double hoehe = 22;

  @override
  Widget build(BuildContext context) {
    final rund = Radius.circular(oben ? 8 : 0);
    return Container(
      height: hoehe,
      decoration: BoxDecoration(
        color: (zieht ? AppColors.primary : Colors.white).withValues(
            alpha: zieht ? 0.55 : 0.22),
        borderRadius: BorderRadius.vertical(
          top: oben ? rund : Radius.zero,
          bottom: oben ? Radius.zero : const Radius.circular(8),
        ),
      ),
      alignment: Alignment.center,
      child: Container(
        width: 28,
        height: 3,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

/// Die Uhrzeit, die gerade unter dem Finger steht.
class GriffZeit extends StatelessWidget {
  final String text;

  const GriffZeit({super.key, required this.text});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(text,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.bold)),
      );
}
