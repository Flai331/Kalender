import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/calendar_event.dart';
import '../models/travel_times.dart';
import 'dart:async';

import '../models/fortbewegung.dart';
import '../services/departure_reminder_service.dart';
import '../widgets/puffer_wahl.dart';
import '../widgets/stopp_liste.dart';
import '../services/fahrtplaner.dart';
import '../services/travel_service.dart';
import '../widgets/travel_time_picker.dart';

enum _Scope { einzeln, serie }

/// An-/Abfahrtszeit eines importierten Termins einstellen.
///
/// Eigene Termine tragen ihre Zeit selbst, dafür genügt der Termin-Dialog.
/// Importierte können das nicht: sie werden bei jedem Abruf neu aus dem
/// Abonnement gelesen. Bisher musste man sie zum Bearbeiten in die App
/// übernehmen — danach folgten sie dem fremden Kalender nicht mehr. Dieser
/// Dialog schreibt die Zeit daneben, in die Einstellungen, und lässt den
/// Termin am Abonnement.
class TravelOverrideDialog extends StatefulWidget {
  final CalendarEvent event;
  final String calendarName;

  const TravelOverrideDialog({
    super.key,
    required this.event,
    required this.calendarName,
  });

  /// Gibt true zurück, wenn etwas geändert wurde.
  static Future<bool?> show(
      BuildContext context, CalendarEvent event, String calendarName) {
    return showDialog<bool>(
      context: context,
      builder: (_) =>
          TravelOverrideDialog(event: event, calendarName: calendarName),
    );
  }

  @override
  State<TravelOverrideDialog> createState() => _TravelOverrideDialogState();
}

class _TravelOverrideDialogState extends State<TravelOverrideDialog> {
  late _Scope _scope;
  int? _before;
  int? _after;
  bool _rechnet = false;
  Fortbewegung? _mittel;

  String? get _seriesKey => TravelService.seriesKeyOf(widget.event);
  bool get _hasSeries => _seriesKey != null;

  @override
  void initState() {
    super.initState();
    final eigen = TravelService.eventTimes(widget.event.id);
    // Steht für diesen einen Termin schon etwas, ist das der Zustand, den der
    // Nutzer sieht — dann dort weitermachen. Sonst bei einer Serie die Serie
    // anbieten, denn das ist bei wiederkehrenden Terminen fast immer gemeint.
    _scope = (!eigen.isEmpty || !_hasSeries) ? _Scope.einzeln : _Scope.serie;
    _mittel = Fahrtplaner.mittelAm(widget.event.id);
    _loadScope();
  }

  void _loadScope() {
    final t = _scope == _Scope.serie
        ? TravelService.seriesTimes(_seriesKey!)
        : TravelService.eventTimes(widget.event.id);
    _before = t.before;
    _after = t.after;
  }

  /// Was gelten würde, wenn auf der gewählten Ebene nichts steht.
  TravelTimes get _inherited {
    final cal = TravelService.calendarTimes(
        TravelService.calendarIdOf(widget.event));
    if (_scope == _Scope.serie) return cal;
    final serie =
        _hasSeries ? TravelService.seriesTimes(_seriesKey!) : TravelTimes.none;
    return TravelTimes(
      before: serie.before ?? cal.before,
      after: serie.after ?? cal.after,
    );
  }

  String get _inheritLabel =>
      _scope == _Scope.serie ? 'Kalender' : (_hasSeries ? 'Serie' : 'Kalender');

  Future<void> _save() async {
    final t = TravelTimes(before: _before, after: _after);
    if (_scope == _Scope.serie) {
      await TravelService.setSeriesTimes(_seriesKey!, t);
    } else {
      await TravelService.setEventTimes(widget.event.id, t);
    }
    if (mounted) Navigator.pop(context, true);
  }

  /// Womit es zu diesem Termin geht. Null heisst: die Vorgabe aus den
  /// Einstellungen.
  Widget _mittelWahl() {
    if ((widget.event.address ?? '').trim().isEmpty) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Text('Womit',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        const SizedBox(height: 6),
        Wrap(
          children: [
            _mittelChip('Vorgabe (${Fahrtplaner.mittel.label})', null),
            for (final m in Fortbewegung.values) _mittelChip(m.label, m),
          ],
        ),
      ],
    );
  }

  Widget _mittelChip(String text, Fortbewegung? m) {
    final gewaehlt = _mittel == m;
    return Padding(
      padding: const EdgeInsets.only(right: 8, bottom: 8),
      child: GestureDetector(
        onTap: () async {
          setState(() => _mittel = m);
          // Das Gemerkte faellt dabei weg - und wird gleich neu geholt.
          await Fahrtplaner.setMittelAm(widget.event.id, m);
          await _neuRechnen();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: gewaehlt
                ? AppColors.primary.withValues(alpha: 0.2)
                : AppColors.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: gewaehlt ? AppColors.primary : AppColors.divider),
          ),
          child: Text(text,
              style: TextStyle(
                fontSize: 12,
                color: gewaehlt ? AppColors.primary : AppColors.textSecondary,
                fontWeight: gewaehlt ? FontWeight.w600 : FontWeight.normal,
              )),
        ),
      ),
    );
  }

  /// Der Puffer - fuer diesen Termin oder fuer die ganze Serie, je
  /// nachdem, was oben unter "Gilt fuer" steht.
  Widget _pufferWahl() {
    final serie = TravelService.seriesKeyOf(widget.event);
    final kalender = TravelService.calendarIdOf(widget.event);
    final anSerie = _scope == _Scope.serie && serie != null;
    final wert = anSerie
        ? Fahrtplaner.pufferAnSerie(serie)
        : Fahrtplaner.pufferAm(widget.event.id);
    // Was gilt, wenn hier nichts steht: bei der Serie der Kalender, beim
    // einzelnen Termin die Serie - genau eine Stufe weiter oben.
    final erbt = anSerie
        ? (Fahrtplaner.pufferAnKalender(kalender) ?? Fahrtplaner.puffer)
        : Fahrtplaner.pufferFuer('', serie: serie, kalender: kalender);
    final erbtVon = anSerie
        ? (Fahrtplaner.pufferAnKalender(kalender) == null
            ? 'Vorgabe'
            : 'Kalender')
        : (serie != null && Fahrtplaner.pufferAnSerie(serie) != null
            ? 'Serie'
            : (Fahrtplaner.pufferAnKalender(kalender) != null
                ? 'Kalender'
                : 'Vorgabe'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Text('Puffer auf die gerechnete Fahrt',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
        const SizedBox(height: 6),
        PufferWahl(
          wert: wert,
          erbt: erbt,
          erbtVon: erbtVon,
          onWahl: (m) async {
            if (anSerie) {
              await Fahrtplaner.setPufferAnSerie(serie, m);
            } else {
              await Fahrtplaner.setPufferAm(widget.event.id, m);
            }
            if (!mounted) return;
            setState(() {});
            unawaited(DepartureReminderService.scheduleAll());
          },
        ),
      ],
    );
  }

  /// Der Puffer, der zu diesem Termin gilt.
  int get _puffer => TravelService.pufferFuer(widget.event);

  /// Die gerechnete Fahrzeit - und der Knopf, sie jetzt neu zu holen.
  ///
  /// Sie erneuert sich sonst von selbst, aber erst, wenn sie zu alt ist
  /// oder man woanders steht. Wer gleich wissen will, wie lange es jetzt
  /// dauert, drueckt hier.
  Widget _gerechnet() {
    if ((widget.event.address ?? '').trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final g = Fahrtplaner.fuer(widget.event.id);
    final uhr = g == null
        ? ''
        : '${g.stand.hour.toString().padLeft(2, '0')}:'
            '${g.stand.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Row(
        children: [
          Expanded(
            child: Text(
              g == null
                  ? 'Noch nichts gerechnet'
                  : 'Gerechnet: ${g.minuten + _puffer} Min. '
                      '${Fahrtplaner.mittelFuer(widget.event.id).label}, '
                      '${g.quelle.kurz} (${g.minuten} + '
                      '$_puffer Puffer, Stand $uhr)',
              style: TextStyle(
                  color: g == null ? AppColors.textSecondary : AppColors.accent,
                  fontSize: 11),
            ),
          ),
          TextButton(
            onPressed: _rechnet ? null : _neuRechnen,
            child: Text(_rechnet ? 'Rechnet …' : 'Neu rechnen',
                style: const TextStyle(
                    color: AppColors.primary, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Future<void> _neuRechnen() async {
    setState(() => _rechnet = true);
    final g = await Fahrtplaner.neuRechnen(event: widget.event);
    if (!mounted) return;
    setState(() => _rechnet = false);
    if (g != null) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Keine Fahrzeit zu holen — Standort, Adresse oder der '
          'Termin liegt zu weit voraus'),
      duration: Duration(seconds: 4),
    ));
  }

  Widget _scopeChip(String text, _Scope scope) {
    final selected = _scope == scope;
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        onTap: () => setState(() {
          _scope = scope;
          _loadScope();
        }),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.2)
                : AppColors.card,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: selected ? AppColors.primary : AppColors.divider),
          ),
          child: Text(text,
              style: TextStyle(
                fontSize: 12,
                color:
                    selected ? AppColors.primary : AppColors.textSecondary,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              )),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final inherited = _inherited;
    return AlertDialog(
      backgroundColor: AppColors.surface,
      title: const Text('An- und Abfahrt',
          style: TextStyle(color: AppColors.textPrimary, fontSize: 17)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.event.title,
                style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text('aus „${widget.calendarName}"',
                style: const TextStyle(
                    color: AppColors.textSecondary, fontSize: 12)),
            const SizedBox(height: 14),
            if (_hasSeries) ...[
              const Text('Gilt für',
                  style: TextStyle(
                      color: AppColors.textSecondary, fontSize: 12)),
              const SizedBox(height: 6),
              Row(
                children: [
                  _scopeChip('Nur diesen Termin', _Scope.einzeln),
                  _scopeChip('Ganze Serie', _Scope.serie),
                ],
              ),
              const SizedBox(height: 14),
            ],
            TravelTimePicker(
              label: 'Anfahrt',
              minutes: _before,
              inherited: inherited.before,
              inheritLabel: _inheritLabel,
              onChanged: (v) => setState(() => _before = v),
            ),
            const SizedBox(height: 8),
            TravelTimePicker(
              label: 'Abfahrt',
              minutes: _after,
              inherited: inherited.after,
              inheritLabel: _inheritLabel,
              onChanged: (v) => setState(() => _after = v),
            ),
            _mittelWahl(),
            _pufferWahl(),
            const SizedBox(height: 14),
            StoppListe(
              id: widget.event.id,
              onAenderung: () {
                setState(() {});
                unawaited(DepartureReminderService.scheduleAll());
              },
            ),
            _gerechnet(),
            const SizedBox(height: 12),
            const Text(
                'Der Termin bleibt am Abonnement und folgt weiter '
                'Änderungen aus dem fremden Kalender.',
                style: TextStyle(
                    color: AppColors.textDisabled, fontSize: 11)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Abbrechen',
              style: TextStyle(color: AppColors.textSecondary)),
        ),
        TextButton(
          onPressed: _save,
          child: const Text('Speichern',
              style: TextStyle(
                  color: AppColors.primary, fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}
