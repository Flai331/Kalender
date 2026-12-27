import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/fortbewegung.dart';
import '../services/fahrtplaner.dart';

/// Womit es zu diesem Termin geht - oder zu diesem To-do.
///
/// Null heisst: die Vorgabe aus den Einstellungen. Die steht als erster
/// Knopf mit dabei, damit man sieht, was ohne Wahl gilt.
///
/// Die gemerkte Zahl faellt beim Umstellen weg (das macht
/// [Fahrtplaner.setMittelAm]): eine Zahl fuers Auto taugt nicht als Zahl
/// fuers Rad.
class MittelWahl extends StatelessWidget {
  final String id;
  final Fortbewegung? gewaehlt;
  final ValueChanged<Fortbewegung?> onWahl;

  const MittelWahl({
    super.key,
    required this.id,
    required this.gewaehlt,
    required this.onWahl,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Womit',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        const SizedBox(height: 6),
        Wrap(
          children: [
            _chip(context, 'Vorgabe (${Fahrtplaner.mittel.label})', null),
            for (final m in Fortbewegung.values) _chip(context, m.label, m),
          ],
        ),
      ],
    );
  }

  Widget _chip(BuildContext context, String text, Fortbewegung? m) {
    final an = gewaehlt == m;
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: GestureDetector(
        onTap: () => onWahl(m),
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
