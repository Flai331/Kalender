import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../app_colors.dart';
import '../models/place.dart';
import '../models/stopp.dart';
import '../services/place_service.dart';
import '../services/stopp_service.dart';

/// Die Zwischenstopps zu einem Termin oder To-do.
///
/// Ein Stopp kostet zweierlei: den Umweg (den rechnet die Route) und die
/// Zeit, die man dort steht — die kennt keine Karte, die muss man sagen.
/// Beides geht in die Fahrzeit und damit in den Losfahr-Wecker ein.
class StoppListe extends StatefulWidget {
  /// Kennung des Termins oder To-dos.
  final String id;

  /// Wird gerufen, wenn sich etwas geändert hat — zum Neuzeichnen.
  final VoidCallback? onAenderung;

  const StoppListe({super.key, required this.id, this.onAenderung});

  @override
  State<StoppListe> createState() => _StoppListeState();
}

class _StoppListeState extends State<StoppListe> {
  List<Stopp> get _stopps => StoppService.fuer(widget.id);

  Future<void> _nachAenderung() async {
    if (!mounted) return;
    setState(() {});
    widget.onAenderung?.call();
  }

  @override
  Widget build(BuildContext context) {
    final liste = _stopps;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Zwischenstopps',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        const SizedBox(height: 6),
        for (final s in liste) _zeile(s),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _neu,
            icon: const Icon(Icons.add_location_alt_outlined, size: 16),
            label: const Text('Stopp hinzufügen'),
            style: TextButton.styleFrom(
                foregroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 8)),
          ),
        ),
        if (liste.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(_summe(liste),
                style: const TextStyle(
                    color: AppColors.textSecondary, fontSize: 11)),
          ),
      ],
    );
  }

  /// Was die Stopps zusätzlich kosten, ohne den Umweg: der steht erst in
  /// der gerechneten Zahl, und die kommt vom Dienst.
  String _summe(List<Stopp> liste) {
    final hin = Stopp.aufenthalt(liste, hin: true);
    final zurueck = Stopp.aufenthalt(liste, hin: false);
    if (hin == 0 && zurueck == 0) {
      return 'Dazu kommt der Umweg, sobald neu gerechnet wird.';
    }
    final teile = <String>[
      if (hin > 0) 'hin $hin Min',
      if (zurueck > 0) 'zurück $zurueck Min',
    ];
    return 'Aufenthalt: ${teile.join(' · ')} — dazu der Umweg.';
  }

  Widget _zeile(Stopp s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(s.ortId == null ? Icons.place_outlined : Icons.bookmark,
                size: 15, color: AppColors.textSecondary),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s.titel,
                      style: const TextStyle(
                          color: AppColors.textPrimary, fontSize: 13)),
                  Text(
                      '${s.weg.label}'
                      '${s.minuten > 0 ? ' · ${s.minuten} Min Aufenthalt' : ''}',
                      style: const TextStyle(
                          color: AppColors.textSecondary, fontSize: 11)),
                ],
              ),
            ),
            IconButton(
              onPressed: () => _bearbeiten(s),
              icon: const Icon(Icons.edit_outlined,
                  size: 16, color: AppColors.textSecondary),
              tooltip: 'Ändern',
            ),
            IconButton(
              onPressed: () async {
                await StoppService.entfernen(widget.id, s.id);
                await _nachAenderung();
              },
              icon: const Icon(Icons.close,
                  size: 16, color: AppColors.textSecondary),
              tooltip: 'Entfernen',
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _neu() async {
    final stopp = await stoppDialog(context);
    if (stopp == null) return;
    await StoppService.hinzufuegen(widget.id, stopp);
    await _nachAenderung();
  }

  Future<void> _bearbeiten(Stopp s) async {
    final neu = await stoppDialog(context, vorhanden: s);
    if (neu == null) return;
    await StoppService.aendern(widget.id, neu);
    await _nachAenderung();
  }
}

/// Fragt einen Stopp ab: Ort, Aufenthalt, auf welchem Weg.
///
/// Der Ort kommt entweder aus den gespeicherten Orten — die haben schon
/// Koordinaten, da ist nichts nachzuschlagen — oder als freie Adresse.
Future<Stopp?> stoppDialog(BuildContext context, {Stopp? vorhanden}) async {
  final name = TextEditingController(text: vorhanden?.name ?? '');
  final adresse = TextEditingController(text: vorhanden?.adresse ?? '');
  var minuten = vorhanden?.minuten ?? 0;
  var weg = vorhanden?.weg ?? StoppWeg.hin;
  String? ortId = vorhanden?.ortId;
  double? lat = vorhanden?.lat;
  double? lon = vorhanden?.lon;
  final orte = await PlaceService.all();
  if (!context.mounted) return null;

  return showDialog<Stopp>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(vorhanden == null ? 'Stopp' : 'Stopp ändern',
            style: const TextStyle(color: AppColors.textPrimary)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (orte.isNotEmpty) ...[
                const Text('Aus deinen Orten',
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 12)),
                const SizedBox(height: 6),
                SizedBox(
                  height: 36,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: [
                      for (final o in orte.take(20))
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: GestureDetector(
                            onTap: () => setLocal(() {
                              ortId = o.id;
                              name.text = o.name;
                              adresse.text = o.address;
                              lat = o.latitude;
                              lon = o.longitude;
                            }),
                            child: _ortChip(o, ortId == o.id),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: name,
                style: const TextStyle(
                    color: AppColors.textPrimary, fontSize: 14),
                decoration: _feld('Name', 'Lidl, Oma, Tankstelle'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: adresse,
                style: const TextStyle(
                    color: AppColors.textPrimary, fontSize: 14),
                decoration: _feld('Adresse', 'Hauptstraße 1, Hilter'),
                // Von Hand getippt heisst: nicht mehr der gespeicherte Ort.
                onChanged: (_) => setLocal(() {
                  ortId = null;
                  lat = null;
                  lon = null;
                }),
              ),
              const SizedBox(height: 14),
              const Text('Auf welchem Weg',
                  style:
                      TextStyle(color: AppColors.textSecondary, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                children: [
                  for (final w in StoppWeg.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8, bottom: 8),
                      child: GestureDetector(
                        onTap: () => setLocal(() => weg = w),
                        child: _chip(w.label, weg == w),
                      ),
                    ),
                ],
              ),
              const Text('Aufenthalt',
                  style:
                      TextStyle(color: AppColors.textSecondary, fontSize: 12)),
              const SizedBox(height: 6),
              Wrap(
                children: [
                  for (final m in const [0, 5, 10, 15, 20, 30, 45, 60])
                    Padding(
                      padding: const EdgeInsets.only(right: 8, bottom: 8),
                      child: GestureDetector(
                        onTap: () => setLocal(() => minuten = m),
                        child: _chip(
                            m == 0 ? 'Nur halten' : '$m Min', minuten == m),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () {
              if (adresse.text.trim().isEmpty) return;
              Navigator.pop(
                ctx,
                Stopp(
                  id: vorhanden?.id ?? const Uuid().v4(),
                  name: name.text.trim(),
                  adresse: adresse.text.trim(),
                  ortId: ortId,
                  lat: lat,
                  lon: lon,
                  minuten: minuten,
                  weg: weg,
                ),
              );
            },
            child: const Text('Übernehmen',
                style: TextStyle(color: AppColors.primary)),
          ),
        ],
      ),
    ),
  );
}

InputDecoration _feld(String label, String beispiel) => InputDecoration(
      labelText: label,
      hintText: beispiel,
      labelStyle: const TextStyle(color: AppColors.textSecondary),
      hintStyle: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
      isDense: true,
      enabledBorder: const UnderlineInputBorder(
          borderSide: BorderSide(color: AppColors.divider)),
    );

Widget _ortChip(Place o, bool an) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: an ? AppColors.primary.withValues(alpha: 0.2) : AppColors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: an ? AppColors.primary : AppColors.divider),
      ),
      child: Center(
        child: Text(o.name,
            style: TextStyle(
                fontSize: 12,
                color: an ? AppColors.primary : AppColors.textSecondary)),
      ),
    );

Widget _chip(String text, bool an) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: an ? AppColors.primary.withValues(alpha: 0.2) : AppColors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: an ? AppColors.primary : AppColors.divider),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 12,
              color: an ? AppColors.primary : AppColors.textSecondary,
              fontWeight: an ? FontWeight.w600 : FontWeight.normal)),
    );
