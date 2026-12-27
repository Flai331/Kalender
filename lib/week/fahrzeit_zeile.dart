import 'package:flutter/material.dart';

import '../app_colors.dart';
import '../models/calendar_event.dart';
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

  /// Woher die geltenden Minuten kommen.
  static String herkunft(CalendarEvent event, {String? kalenderName}) {
    // Die gerechnete Fahrzeit sticht jede eingestellte Zahl (siehe
    // TravelService.resolve) - also steht sie auch hier zuerst.
    if (Fahrtplaner.fuer(event.id) != null) return 'gerechnet';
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
  static String text(CalendarEvent event, {String? kalenderName}) {
    final vor = event.travelMinutesBefore;
    final nach = event.travelMinutesAfter;
    if (vor <= 0 && nach <= 0) return 'Keine An-/Abfahrt';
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
