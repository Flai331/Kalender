import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../services/fahrtplaner.dart';
import '../services/navi.dart';

/// Der Ort eines Termins - und ob die App etwas damit anfangen kann.
///
/// Ohne Ort gibt es keine gerechnete Fahrzeit und keine Navigation. Ob die
/// Adresse gefunden wurde, stand bisher nirgends: im Blatt sah ein Termin
/// ohne Ort genauso aus wie einer, dessen Adresse niemand findet. Beides
/// endet bei "keine An-/Abfahrt", aber aus verschiedenen Gruenden, und nur
/// einer davon laesst sich beheben.
///
/// Darum steht hier der Ort mit einem Zeichen dahinter: gefunden, noch
/// nicht gesucht, oder nicht gefunden. Antippen schlaegt ihn nach.
class OrtZeile extends StatefulWidget {
  /// Die Kennung des Termins oder To-dos - fuer den schon gerechneten
  /// Punkt, der zu dieser Adresse gehoert.
  final String id;

  final String? adresse;

  const OrtZeile({super.key, required this.id, required this.adresse});

  @override
  State<OrtZeile> createState() => _OrtZeileState();
}

enum _Stand { ohneOrt, gefunden, offen, sucht, nichts }

class _OrtZeileState extends State<OrtZeile> {
  late _Stand _stand = _lesen();

  _Stand _lesen() {
    final a = widget.adresse?.trim() ?? '';
    if (a.isEmpty) return _Stand.ohneOrt;
    final punkt = Navi.punkt(widget.id, a) ?? Fahrtplaner.ortBekannt(a)?.punkt;
    return punkt == null ? _Stand.offen : _Stand.gefunden;
  }

  Future<void> _suchen() async {
    setState(() => _stand = _Stand.sucht);
    final ziel = await Fahrtplaner.ortSuchen(widget.adresse);
    if (!mounted) return;
    setState(() => _stand = ziel == null ? _Stand.nichts : _Stand.gefunden);
  }

  @override
  Widget build(BuildContext context) {
    final (IconData sinnbild, Color farbe, String hinweis) = switch (_stand) {
      _Stand.ohneOrt => (
          Icons.location_off_outlined,
          AppColors.textSecondary,
          'Kein Ort — ohne ihn keine Fahrzeit und keine Navigation',
        ),
      _Stand.gefunden => (
          Icons.place,
          AppColors.started,
          'Ort gefunden',
        ),
      _Stand.offen => (
          Icons.help_outline,
          AppColors.accent,
          'Noch nicht nachgeschlagen — tippen zum Prüfen',
        ),
      _Stand.sucht => (
          Icons.place_outlined,
          AppColors.textSecondary,
          'Wird nachgeschlagen …',
        ),
      _Stand.nichts => (
          Icons.wrong_location_outlined,
          Colors.redAccent,
          'Nicht gefunden — die Fahrzeit bleibt bei der eingestellten Zahl',
        ),
    };
    final ort = widget.adresse?.trim() ?? '';
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: GestureDetector(
        onTap: _stand == _Stand.offen || _stand == _Stand.nichts
            ? _suchen
            : null,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(sinnbild, size: 13, color: farbe),
            const SizedBox(width: 6),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (ort.isNotEmpty)
                    Text(
                      ort,
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 12),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  Text(
                    hinweis,
                    style: TextStyle(color: farbe, fontSize: 11),
                    maxLines: 2,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
