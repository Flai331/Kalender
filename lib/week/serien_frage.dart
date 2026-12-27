import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/reichweite.dart';

/// Fragt, wie weit eine Aenderung an einer Serie reicht.
///
/// Dieselbe Frage fuers Loeschen und fuers Aendern, damit die Antwort
/// immer an derselben Stelle steht und dieselben Woerter hat. Null heisst
/// abgebrochen - dann passiert nichts.
Future<Reichweite?> serienFrage(
  BuildContext context, {
  required String titel,
  required bool loeschen,
}) {
  return showDialog<Reichweite>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: AppColors.surface,
      title: Text(loeschen ? 'Was soll weg?' : 'Was soll sich ändern?',
          style: const TextStyle(color: AppColors.textPrimary)),
      content: Text(
        loeschen
            ? '„$titel" gehört zu einer Serie. Auf allen Geräten, die '
                'diesen Kalender haben.'
            : '„$titel" gehört zu einer Serie.',
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
      ),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
      actionsAlignment: MainAxisAlignment.start,
      actionsOverflowButtonSpacing: 0,
      actions: [
        for (final r in Reichweite.values)
          TextButton(
            onPressed: () => Navigator.pop(ctx, r),
            style: TextButton.styleFrom(
                alignment: Alignment.centerLeft,
                minimumSize: const Size(double.infinity, 44)),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(r.label,
                  style: TextStyle(
                      color: loeschen && r == Reichweite.ganzeSerie
                          ? Colors.redAccent
                          : AppColors.primary)),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              minimumSize: const Size(double.infinity, 44)),
          child: const Align(
            alignment: Alignment.centerLeft,
            child: Text('Abbrechen',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
        ),
      ],
    ),
  );
}
