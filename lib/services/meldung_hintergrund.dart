import 'dart:ui' show DartPluginRegistrant, IsolateNameServer;

import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../db/app_database.dart';
import 'feedback_service.dart';
import 'local_service.dart';
import 'sperrbildschirm_service.dart';

/// Ein Knopf einer Meldung, waehrend die App nicht laeuft.
///
/// Android startet dafuer eine eigene, nackte Flutter-Maschine: kein
/// Bildschirm, kein `main()`, keine geladenen Dienste. Alles, was gebraucht
/// wird, muss hier von Hand aufgebaut werden.
///
/// **Dieser Weg ist nicht der Ausnahmefall.** Knoepfe mit
/// `showsUserInterface: false` gehen *immer* ueber den Rundfunk-Empfaenger
/// des Plugins, auch wenn die App gerade offen vor einem liegt — der
/// Rueckruf im Vordergrund sieht sie nie.
///
/// `vm:entry-point` muss dran bleiben: im Release-Build wirft der Baumschnitt
/// sonst eine Funktion weg, die scheinbar niemand ruft.
@pragma('vm:entry-point')
void meldungImHintergrund(NotificationResponse antwort) {
  final aktion = antwort.actionId;
  if (aktion == null || aktion.isEmpty) return;
  // Bewusst ohne await: der Rueckruf des Plugins gibt `void` zurueck. Die
  // Maschine bleibt stehen, solange der Empfaenger lebt — lange genug fuer
  // einen Satz in die Datenbank.
  _erledigen(aktion, antwort.payload);
}

Future<void> _erledigen(String aktion, String? payload) async {
  try {
    WidgetsFlutterBinding.ensureInitialized();
    // Ohne das kennt diese Maschine keine Plugins: `path_provider` faende
    // den Ordner der Datenbank nicht, und `shared_preferences` gaebe es
    // auch nicht.
    DartPluginRegistrant.ensureInitialized();
    await LocalService.init(AppDatabase());
    await SperrbildschirmService.behandeln(aktion, payload);
    // Und der App Bescheid sagen, falls sie gerade laeuft: ihre
    // Datenbank-Streams sehen diesen Schreibvorgang nicht.
    IsolateNameServer.lookupPortByName(SperrbildschirmService.portName)
        ?.send(aktion);
  } catch (e) {
    FeedbackService.log('Knopf "$aktion" im Hintergrund gescheitert: $e');
  }
}
