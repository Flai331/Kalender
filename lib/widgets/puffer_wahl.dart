import 'package:flutter/material.dart';

import '../app_colors.dart';

/// Wählt den Puffer: die Minuten, die auf jede gerechnete Fahrt kommen.
///
/// Eine Route rechnet von Tuer zu Tuer, als stuende man schon im Auto.
/// Was dazwischen liegt - Jacke, Schluessel, Einparken, der Weg vom
/// Parkplatz - steht in keiner Karte. Darum diese Zahl.
///
/// [wert] null heisst: erbt von weiter oben. Steht [erbt] dabei, wird die
/// geerbte Zahl im ersten Knopf genannt, damit man sieht, was ohne Wahl
/// gilt.
class PufferWahl extends StatelessWidget {
  final int? wert;
  final int? erbt;
  final String? erbtVon;
  final ValueChanged<int?> onWahl;

  const PufferWahl({
    super.key,
    required this.wert,
    required this.onWahl,
    this.erbt,
    this.erbtVon,
  });

  /// Die Zahlen zur Wahl. Mehr als eine halbe Stunde ist kein Puffer
  /// mehr, sondern ein eigener Termin.
  static const List<int> stufen = [0, 3, 5, 10, 15, 20, 30];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      children: [
        if (erbt != null)
          _knopf(
              erbtVon == null ? 'Vorgabe ($erbt)' : '$erbtVon ($erbt)', null),
        for (final m in stufen) _knopf(m == 0 ? 'Keiner' : '$m Min', m),
      ],
    );
  }

  Widget _knopf(String text, int? minuten) {
    final an = wert == minuten;
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: GestureDetector(
        onTap: () => onWahl(minuten),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color:
                an ? AppColors.primary.withValues(alpha: 0.2) : AppColors.card,
            borderRadius: BorderRadius.circular(8),
            border:
                Border.all(color: an ? AppColors.primary : AppColors.divider),
          ),
          child: Text(text,
              style: TextStyle(
                fontSize: 12,
                color: an ? AppColors.primary : AppColors.textSecondary,
                fontWeight: an ? FontWeight.w600 : FontWeight.normal,
              )),
        ),
      ),
    );
  }
}
