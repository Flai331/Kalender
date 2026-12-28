import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/place.dart' show distanceKm;
import '../services/fahrtplaner.dart';
import '../services/geo_service.dart';

/// Welcher Treffer gemeint war.
///
/// Der Geocoder nimmt den ersten, den er für den besten hält — und der ist
/// manchmal eine Arztpraxis zwei Städte weiter. Hier stehen alle, mit dem,
/// was wirklich dort steht, und wie weit es weg ist. Antippen setzt ihn.
///
/// Gibt true zurück, wenn etwas gewählt wurde.
Future<bool> trefferWahl(
  BuildContext context, {
  required String adresse,
}) async {
  final gewaehlt = await showModalBottomSheet<GeoPoint>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    builder: (ctx) => _Blatt(adresse: adresse),
  );
  if (gewaehlt == null) return false;
  final name = await GeoService.beschreibung(gewaehlt);
  await Fahrtplaner.ortSetzen(adresse, (punkt: gewaehlt, name: name));
  return true;
}

class _Blatt extends StatefulWidget {
  final String adresse;

  const _Blatt({required this.adresse});

  @override
  State<_Blatt> createState() => _BlattState();
}

/// Ein Treffer, so wie er in der Liste steht.
typedef _Zeile = ({GeoPoint punkt, String? text, double? km});

class _BlattState extends State<_Blatt> {
  List<_Zeile>? _zeilen;
  String? _fehler;

  @override
  void initState() {
    super.initState();
    _laden();
  }

  Future<void> _laden() async {
    try {
      final punkte = await GeoService.punkteZu(widget.adresse);
      final hier = await GeoService.letzterStandort();
      final zeilen = <_Zeile>[];
      for (final p in punkte.take(6)) {
        zeilen.add((
          punkt: p,
          text: await GeoService.beschreibung(p),
          km: hier == null
              ? null
              : distanceKm(hier.latitude, hier.longitude, p.latitude,
                  p.longitude),
        ));
      }
      if (!mounted) return;
      setState(() => _zeilen = zeilen);
    } on GeoFehler catch (e) {
      if (!mounted) return;
      setState(() => _fehler = e.nachricht);
    } catch (_) {
      if (!mounted) return;
      setState(() => _fehler = 'Die Suche hat nicht geantwortet.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final zeilen = _zeilen;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Welcher Ort ist gemeint?',
                style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(widget.adresse,
                style: const TextStyle(
                    color: AppColors.textSecondary, fontSize: 12)),
            const SizedBox(height: 12),
            if (_fehler != null)
              Text(_fehler!,
                  style: const TextStyle(color: Colors.redAccent, fontSize: 13))
            else if (zeilen == null)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (zeilen.isEmpty)
              const Text('Dazu wurde nichts gefunden.',
                  style: TextStyle(
                      color: AppColors.textSecondary, fontSize: 13))
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final z in zeilen)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.place_outlined,
                            color: AppColors.accent, size: 20),
                        title: Text(z.text ?? z.punkt.toString(),
                            style: const TextStyle(
                                color: AppColors.textPrimary, fontSize: 14)),
                        subtitle: Text(
                            [
                              z.punkt.toString(),
                              if (z.km != null) '${_km(z.km!)} von dir',
                            ].join(' · '),
                            style: const TextStyle(
                                color: AppColors.textSecondary, fontSize: 12)),
                        onTap: () => Navigator.pop(context, z.punkt),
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
String _km(double km) => km < 1
    ? '${(km * 1000).round()} m'
    : '${km.toStringAsFixed(km < 10 ? 1 : 0)} km';
