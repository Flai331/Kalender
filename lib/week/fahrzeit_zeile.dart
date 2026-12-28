import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/calendar_event.dart';
import '../models/fortbewegung.dart';
import '../services/fahrtplaner.dart';
import '../services/travel_service.dart';

/// Was an An- und Abfahrt an diesem Termin haengt - und woher es kommt.
///
/// Im Blatt zum Termin stand bisher nur, wann er anfaengt. Dass davor
/// zwanzig Minuten Fahrt eingeplant sind, sah man erst, wenn man den
/// Knopf "An-/Abfahrt" druckte - oder gar nicht.
///
/// Die Herkunft gehoert dazu: eine Zahl, die aus der Vorgabe eines
/// Kalenders kommt, aendert man woanders als eine, die an diesem einen
/// Termin haengt.
class FahrzeitZeile extends StatelessWidget {
  final CalendarEvent event;

  /// Der Kalender, aus dem die Vorgabe kaeme. Null heisst: der eigene.
  final String? kalenderName;

  const FahrzeitZeile({super.key, required this.event, this.kalenderName});

  static String _zwei(int n) => n.toString().padLeft(2, '0');

  static String _uhr(DateTime t) => '${_zwei(t.hour)}:${_zwei(t.minute)}';

  static String _tagUhr(DateTime t) =>
      '${_zwei(t.day)}.${_zwei(t.month)} ${_uhr(t)}';

  /// Losfahren, Zeitraum, Rueckkunft - als mehrzeilige Beschriftung.
  ///
  /// Gerechnet wird auf dem Zeitpunkt, nicht auf Minuten seit Mitternacht:
  /// sonst stand vor einem Termin um 00:10 mit zwanzig Minuten Anfahrt
  /// "00:10" statt "23:50" da.
  static String zeitLabel(CalendarEvent e, {bool mitDatum = false}) {
    String f(DateTime t) => mitDatum ? _tagUhr(t) : _uhr(t);
    final vor = e.travelMinutesBefore;
    final nach = e.travelMinutesAfter;
    final los = e.startTime.subtract(Duration(minutes: vor));
    final zurueck = e.endTime.add(Duration(minutes: nach));
    return [
      if (vor > 0) '\u{1F697} Losfahren: ${f(los)}',
      '${f(e.startTime)} \u2013 ${f(e.endTime)}',
      if (nach > 0) '\u{1F3E0} R\u00fcckkunft: ${f(zurueck)}',
    ].join('\n');
  }

  /// Steht die Fahrzeit nur noch nicht fest?
  ///
  /// Von selbst rechnet die App erst [Fahrtplaner.sichtFuer] vor dem
  /// Termin - sonst stuende dort eine Verkehrslage von vorgestern. Ohne
  /// diesen Hinweis sah ein Termin, der erst uebermorgen ist, genauso aus
  /// wie einer, zu dem es nichts zu fahren gibt.
  static DateTime? abWann(CalendarEvent e, DateTime jetzt) {
    if (e.infoOnly || e.isAllDay) return null;
    if ((e.address ?? '').trim().isEmpty) return null;
    if (Fahrtplaner.fuer(e.id) != null) return null;
    // Wer ausdruecklich "Keine" gesagt hat, bekommt kein Versprechen.
    final eigen = TravelService.ownTimesOf(e);
    if (eigen.before == 0 && eigen.after == 0) return null;
    final ab = e.startTime.subtract(Fahrtplaner.sichtFuer(e.id));
    return ab.isAfter(jetzt) ? ab : null;
  }

  /// Woher die geltenden Minuten kommen.
  static String herkunft(CalendarEvent event, {String? kalenderName}) {
    // Die gerechnete Fahrzeit sticht jede eingestellte Zahl (siehe
    // TravelService.resolve) - also steht sie auch hier zuerst.
    if (Fahrtplaner.fuer(event.id) != null) {
      final m = Fahrtplaner.mittelFuer(event.id);
      final womit = m == Fortbewegung.auto ? '' : ' (${m.label})';
      final p = TravelService.pufferFuer(event);
      final mitPuffer = p == 0 ? '' : ', mit $p Min Puffer';
      return 'gerechnet$womit$mitPuffer';
    }
    if (!TravelService.ownTimesOf(event).isEmpty) {
      return 'fuer diesen Termin';
    }
    final serie = TravelService.seriesKeyOf(event);
    if (serie != null && !TravelService.seriesTimes(serie).isEmpty) {
      return 'fuer die ganze Serie';
    }
    return kalenderName == null
        ? 'Vorgabe'
        : 'Vorgabe: $kalenderName';
  }

  /// Die ganze Zeile als Text. Reine Rechnung, darum leicht zu pruefen.
  static String text(CalendarEvent event,
      {String? kalenderName, DateTime? jetzt}) {
    final vor = event.travelMinutesBefore;
    final nach = event.travelMinutesAfter;
    if (vor <= 0 && nach <= 0) {
      final ab = abWann(event, jetzt ?? DateTime.now());
      if (ab != null) {
        return 'Wird ab ${_tagUhr(ab)} gerechnet '
            '(${Fahrtplaner.mittelFuer(event.id).label})';
      }
      return 'Keine An-/Abfahrt';
    }
    final teile = <String>[
      if (vor > 0) 'Anfahrt $vor Min',
      if (nach > 0) 'Abfahrt $nach Min',
    ];
    return '${teile.join(' · ')} — '
        '${herkunft(event, kalenderName: kalenderName)}';
  }

  @override
  Widget build(BuildContext context) {
    // Zu einem Termin, der nur zur Kenntnis dasteht, faehrt man nicht hin.
    if (event.infoOnly) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.directions_car_outlined,
              size: 13, color: AppColors.textSecondary),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              text(event, kalenderName: kalenderName),
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }
}
