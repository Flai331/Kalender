import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/place.dart' show distanceKm;
import '../services/fahrtplaner.dart';
import '../services/geo_service.dart';
import '../services/navi.dart';
import 'treffer_wahl.dart';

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

  /// Was an der gefundenen Stelle wirklich steht, und wie weit sie weg
  /// ist. Null heisst: noch nicht nachgeschlagen oder nichts zu holen.
  String? _wirklich;
  double? _km;

  @override
  void initState() {
    super.initState();
    if (_stand == _Stand.gefunden) _nachschauen();
  }

  @override
  void didUpdateWidget(OrtZeile alt) {
    super.didUpdateWidget(alt);
    if (alt.adresse != widget.adresse || alt.id != widget.id) {
      _wirklich = null;
      _km = null;
      setState(() => _stand = _lesen());
      if (_stand == _Stand.gefunden) _nachschauen();
    }
  }

  GeoPoint? get _punkt {
    final a = widget.adresse?.trim() ?? '';
    if (a.isEmpty) return null;
    return Navi.punkt(widget.id, a) ?? Fahrtplaner.ortBekannt(a)?.punkt;
  }

  _Stand _lesen() {
    final a = widget.adresse?.trim() ?? '';
    if (a.isEmpty) return _Stand.ohneOrt;
    return _punkt == null ? _Stand.offen : _Stand.gefunden;
  }

  /// Was gefunden wurde, in Worten - sonst steht da nur "Ort gefunden",
  /// und ob das der richtige Ort ist, sieht niemand.
  Future<void> _nachschauen() async {
    final punkt = _punkt;
    if (punkt == null) return;
    final text = await GeoService.beschreibung(punkt);
    if (!mounted) return;
    setState(() => _wirklich = text);
    // Getrennt: der Standort kann dauern, der Text soll nicht darauf
    // warten.
    final hier = await GeoService.letzterStandort();
    if (!mounted || hier == null) return;
    setState(() => _km = distanceKm(hier.latitude, hier.longitude,
        punkt.latitude, punkt.longitude));
  }

  /// Was in der Zeile steht, wenn der Ort gefunden ist.
  String get _gefundenText {
    final punkt = _punkt;
    final was = _wirklich ?? punkt?.toString();
    if (was == null) return 'Ort gefunden';
    final weit = _km == null ? null : _weit(_km!);
    return 'Gefunden: $was${weit == null ? '' : ' \u00b7 $weit von dir'}';
  }

  Future<void> _suchen() async {
    setState(() => _stand = _Stand.sucht);
    final ziel = await Fahrtplaner.ortSuchen(widget.adresse);
    if (!mounted) return;
    setState(() => _stand = ziel == null ? _Stand.nichts : _Stand.gefunden);
    if (ziel != null) await _nachschauen();
  }

  /// Der gefundene Ort ist der falsche: einen anderen Treffer waehlen.
  Future<void> _anderer() async {
    final a = widget.adresse?.trim() ?? '';
    if (a.isEmpty) return;
    final neu = await trefferWahl(context, adresse: a);
    if (!mounted || !neu) return;
    _wirklich = null;
    setState(() => _stand = _lesen());
    await _nachschauen();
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
          _gefundenText,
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
        onTap: switch (_stand) {
          _Stand.offen || _Stand.nichts => _suchen,
          // Stimmt der Treffer nicht, hilft nur ein anderer.
          _Stand.gefunden => _anderer,
          _ => null,
        },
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
                    maxLines: 3,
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

/// „12 km" oder „800 m" — nicht mehr Stellen, als man braucht.
String _weit(double km) => km < 1
    ? '${(km * 1000).round()} m'
    : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
