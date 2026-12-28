import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/stopp.dart';
import '../services/stopp_service.dart';
import '../widgets/stopp_liste.dart';

/// Der Weg zu einem Termin: was unterwegs angefahren wird.
///
/// Ohne diese Zeile stand im Blatt nur eine Zahl, die größer war als die
/// Strecke — und niemand sah, warum. Jetzt steht der Umweg dabei.
///
/// Tippen macht die Stopps zum Ändern auf; wer keine hat, sieht hier
/// nichts (ein Termin ohne Umweg braucht den Hinweis nicht, dass er
/// keinen hat).
class WegZeile extends StatefulWidget {
  /// Kennung des Termins oder To-dos.
  final String id;

  /// Wird gerufen, wenn sich an den Stopps etwas geändert hat.
  final VoidCallback? onAenderung;

  const WegZeile({super.key, required this.id, this.onAenderung});

  /// Die Zeile als Text — reine Rechnung, darum leicht zu prüfen.
  ///
  /// Leer heißt: nichts anzuzeigen.
  static String text(List<Stopp> stopps) {
    if (stopps.isEmpty) return '';
    final hin = Stopp.aufWeg(stopps, hin: true);
    final zurueck = Stopp.aufWeg(stopps, hin: false);
    final teile = <String>[
      if (hin.isNotEmpty) 'Über ${_kette(hin)}',
      if (zurueck.isNotEmpty) 'Zurück über ${_kette(zurueck)}',
    ];
    return teile.join('\n');
  }

  static String _kette(List<Stopp> stopps) => stopps
      .map((s) => s.minuten > 0 ? '${s.titel} (${s.minuten} Min)' : s.titel)
      .join(' · ');

  @override
  State<WegZeile> createState() => _WegZeileState();
}

class _WegZeileState extends State<WegZeile> {
  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: StoppService.revision,
      builder: (context, _, child) {
        final text = WegZeile.text(StoppService.fuer(widget.id));
        if (text.isEmpty) return const SizedBox.shrink();
        return InkWell(
          onTap: _aendern,
          child: Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.alt_route,
                    size: 13, color: AppColors.textSecondary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(text,
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 12)),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _aendern() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
          child: SingleChildScrollView(
            child: StoppListe(id: widget.id),
          ),
        ),
      ),
    );
    if (!mounted) return;
    widget.onAenderung?.call();
  }
}
