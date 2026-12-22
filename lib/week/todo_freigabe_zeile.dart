import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/calendar_event.dart';
import '../services/todo_freigabe_service.dart';
import '../services/travel_service.dart';

/// Der Schalter „To-dos duerfen hier hinein" an einem einzelnen Termin.
///
/// Bisher entschied das der ganze Kalender: ein importierter Termin
/// blockierte den Zeitraum, und wer ein To-do daneben legen wollte, musste
/// die Schranke fuer alle Termine dieses Kalenders aufmachen. Hier steht sie
/// am Termin selbst — und „Vorgabe" laesst weiter den Kalender entscheiden.
///
/// Gespeichert wird sofort beim Antippen: es ist ein Schalter, kein
/// Formular. Der Dialog drumherum braucht dafuer keinen eigenen Knopf.
class TodoFreigabeZeile extends StatefulWidget {
  final CalendarEvent event;

  /// Wie der Kalender des Termins heisst — fuer die Zeile „Vorgabe: …".
  final String kalenderName;

  /// Was der Kalender sagt. Die Wochenansicht kennt die Quellen.
  final bool kalenderErlaubt;

  const TodoFreigabeZeile({
    super.key,
    required this.event,
    required this.kalenderName,
    required this.kalenderErlaubt,
  });

  @override
  State<TodoFreigabeZeile> createState() => _TodoFreigabeZeileState();
}

class _TodoFreigabeZeileState extends State<TodoFreigabeZeile> {
  late bool _serienEbene;

  String? get _serie => TravelService.seriesKeyOf(widget.event);
  bool get _hatSerie => _serie != null;

  @override
  void initState() {
    super.initState();
    // Steht an diesem einen Termin schon etwas, ist das der Zustand, den der
    // Mensch gerade sieht — dann dort weitermachen. Sonst bei einer Serie
    // die Serie anbieten: bei wiederkehrenden Terminen ist fast immer die
    // ganze Reihe gemeint.
    _serienEbene =
        _hatSerie && TodoFreigabe.fuerTermin(widget.event.id) == null;
  }

  bool? get _wert => _serienEbene
      ? TodoFreigabe.fuerSerie(_serie!)
      : TodoFreigabe.fuerTermin(widget.event.id);

  bool get _geerbt => TodoFreigabe.geerbt(widget.event,
      kalender: widget.kalenderErlaubt, serienEbene: _serienEbene);

  Future<void> _setzen(bool? wert) async {
    if (_serienEbene) {
      await TodoFreigabe.setSerie(_serie!, wert);
      // Sonst stuende am einzelnen Vorkommen weiter das Alte und wuerde die
      // Serie stechen — der Schalter sieht dann aus, als tue er nichts.
      await TodoFreigabe.setTermin(widget.event.id, null);
    } else {
      await TodoFreigabe.setTermin(widget.event.id, wert);
    }
    if (mounted) setState(() {});
  }

  Widget _chip(String text, bool gewaehlt, Color farbe, VoidCallback tippen) =>
      Padding(
        padding: const EdgeInsets.only(right: 8),
        child: GestureDetector(
          onTap: tippen,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: gewaehlt ? farbe.withValues(alpha: 0.2) : AppColors.card,
              borderRadius: BorderRadius.circular(8),
              border:
                  Border.all(color: gewaehlt ? farbe : AppColors.divider),
            ),
            child: Text(text,
                style: TextStyle(
                  fontSize: 12,
                  color: gewaehlt ? farbe : AppColors.textSecondary,
                  fontWeight:
                      gewaehlt ? FontWeight.w600 : FontWeight.normal,
                )),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final ebene = _serienEbene ? 'die ganze Serie' : 'diesen Termin';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 14),
        const Text('To-dos hier hinein',
            style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600)),
        if (_hatSerie) ...[
          const SizedBox(height: 6),
          Wrap(children: [
            _chip('Nur dieser', !_serienEbene, AppColors.primary,
                () => setState(() => _serienEbene = false)),
            _chip('Ganze Serie', _serienEbene, AppColors.primary,
                () => setState(() => _serienEbene = true)),
          ]),
        ],
        const SizedBox(height: 6),
        // Wrap statt Row: der Dialog drumherum misst seine Breite selbst
        // (IntrinsicWidth), und auf einem schmalen Handy sollen die Chips
        // umbrechen statt ueberzulaufen.
        Wrap(children: [
          _chip('Vorgabe', _wert == null, AppColors.primary,
              () => _setzen(null)),
          _chip('Erlaubt', _wert == true, AppColors.started,
              () => _setzen(true)),
          _chip('Blockiert', _wert == false, AppColors.fixedTag,
              () => _setzen(false)),
        ]),
        const SizedBox(height: 6),
        Text(
          _wert == null
              ? 'Vorgabe: ${_geerbt ? 'erlaubt' : 'blockiert'} '
                  '(${widget.kalenderName})'
              : _wert == true
                  ? 'To-dos lassen sich über $ebene legen.'
                  : 'Über $ebene lässt sich nichts legen.',
          style: const TextStyle(
              color: AppColors.textSecondary, fontSize: 11),
        ),
      ],
    );
  }
}
