import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/stopp.dart';
import '../services/navi.dart';
import '../widgets/stopp_liste.dart';

/// Was auf dieser einen Fahrt angefahren wird.
///
/// Die Stopps am Termin stehen hier zum Abwählen: wer den Einkauf heute
/// ausnahmsweise überspringt, nimmt ihn für diese Fahrt heraus, ohne ihn am
/// Termin zu löschen. Und wer heute einmalig tanken muss, nimmt ihn hier
/// dazu — der Termin merkt sich davon nichts.
typedef Fahrtwahl = ({List<Stopp> stopps, bool losfahren});

Future<Fahrtwahl?> fahrtBlatt(
  BuildContext context, {
  required String ziel,
  required List<Stopp> amTermin,
}) {
  // Die Stopps des Hinwegs: zum Termin fährt man, der Rückweg ist dann
  // eine eigene Fahrt.
  final gewaehlt = {
    for (final s in Stopp.aufWeg(amTermin, hin: true)) s.id: true
  };
  final dazu = <Stopp>[];

  return showModalBottomSheet<Fahrtwahl>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        final alle = [
          ...Stopp.aufWeg(amTermin, hin: true),
          ...dazu,
        ];
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Fahrt nach $ziel',
                    style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                const Text('Was unterwegs angefahren wird — nur für diese '
                    'Fahrt. Der Termin bleibt, wie er ist.',
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 12)),
                const SizedBox(height: 10),
                if (alle.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('Keine Stopps — es geht geradewegs hin.',
                        style: TextStyle(
                            color: AppColors.textSecondary, fontSize: 13)),
                  ),
                for (final s in alle)
                  CheckboxListTile(
                    value: gewaehlt[s.id] ?? true,
                    onChanged: (an) =>
                        setLocal(() => gewaehlt[s.id] = an ?? false),
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    activeColor: AppColors.primary,
                    title: Text(s.titel,
                        style: const TextStyle(
                            color: AppColors.textPrimary, fontSize: 13)),
                    subtitle: s.minuten > 0
                        ? Text('${s.minuten} Min Aufenthalt',
                            style: const TextStyle(
                                color: AppColors.textSecondary, fontSize: 11))
                        : null,
                  ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () async {
                      final neu = await stoppDialog(ctx);
                      if (neu == null) return;
                      setLocal(() {
                        dazu.add(neu);
                        gewaehlt[neu.id] = true;
                      });
                    },
                    icon: const Icon(Icons.add_location_alt_outlined,
                        size: 16),
                    label: const Text('Stopp für diese Fahrt'),
                    style: TextButton.styleFrom(
                        foregroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(horizontal: 8)),
                  ),
                ),
                if (alle.where((s) => gewaehlt[s.id] ?? true).isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 4, bottom: 4),
                    child: Text(
                        'Mit Stopps öffnet sich Google Maps mit der ganzen '
                        'Route — dort einmal auf „Start" tippen.',
                        style: TextStyle(
                            color: AppColors.textSecondary, fontSize: 11)),
                  ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () => Navigator.pop(
                      ctx,
                      (
                        stopps: alle
                            .where((s) => gewaehlt[s.id] ?? true)
                            .toList(),
                        losfahren: true,
                      ),
                    ),
                    icon: const Icon(Icons.navigation, size: 18),
                    label: const Text('Losfahren'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

/// Aus Stopps werden Haltepunkte für die Karte.
List<Haltepunkt> halteAus(List<Stopp> stopps) => [
      for (final s in stopps.take(Navi.hoechstensHalte))
        (punkt: s.punkt, adresse: s.adresse)
    ];
