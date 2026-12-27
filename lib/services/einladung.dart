import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/material.dart';

import 'package:uuid/uuid.dart';

import '../app_colors.dart';
import '../models/calendar_event.dart';
import '../week/event_edit_screen.dart';
import 'feedback_service.dart';
import 'ics_service.dart';
import 'local_service.dart';

/// "Zum Kalender hinzufuegen" aus einer anderen App.
///
/// Die Bahn-App, eine Mail mit .ics, ein Veranstaltungsplan: sie alle
/// schicken dieselbe Absicht los, und Android fragt, welche App sie
/// bekommt. Damit die eigene dort ueberhaupt in der Auswahl steht, meldet
/// das Manifest ACTION_INSERT und text/calendar an - genau wie Outlook und
/// der Google-Kalender.
///
/// Hier kommt an, was drinstand. Gespeichert wird nichts von selbst: das
/// Formular geht auf, ausgefuellt, und wer nicht speichert, hat nichts
/// angelegt.
class Einladung {
  const Einladung._();

  static const kanal = MethodChannel('com.example.kalender/einladung');

  /// Fuer Tests: wohin das ausgefuellte Formular geht.
  @visibleForTesting
  static GlobalKey<NavigatorState>? navigator;

  static bool get _geht => !kIsWeb && Platform.isAndroid;

  /// Horcht ab jetzt - und sieht einmal nach, ob schon etwas da liegt.
  ///
  /// Beides ist noetig: bei kaltem Start ist die Absicht schon angekommen,
  /// bevor dieser Empfaenger stand.
  static void start(GlobalKey<NavigatorState> nav) {
    navigator = nav;
    if (!_geht) return;
    kanal.setMethodCallHandler((ruf) async {
      if (ruf.method != 'termin') return null;
      await _oeffne(Map<String, dynamic>.from(ruf.arguments as Map));
      return true;
    });
    unawaited(nachsehen());
  }

  /// Liegt etwas von vorhin da?
  static Future<void> nachsehen() async {
    if (!_geht) return;
    try {
      final daten = await kanal.invokeMethod<Map<Object?, Object?>>('offene');
      if (daten == null) return;
      await _oeffne(Map<String, dynamic>.from(daten));
    } catch (e) {
      FeedbackService.log('Einladung nicht lesbar: $e');
    }
  }

  /// Der naechste glatte Anfang, wenn keine Zeit mitkam.
  static DateTime _naechsteHalbe(DateTime jetzt) {
    final halbe = DateTime(jetzt.year, jetzt.month, jetzt.day, jetzt.hour,
        jetzt.minute < 30 ? 30 : 0);
    return jetzt.minute < 30 ? halbe : halbe.add(const Duration(hours: 1));
  }

  /// Alle Termine, die in einer .ics-Datei standen. Leer, wenn keine
  /// Datei mitkam oder nichts darin zu lesen war.
  ///
  /// Eine Einladung traegt einen Termin, ein Export auch dreissig - und wer
  /// die App als Standard fuer .ics einstellt, oeffnet frueher oder spaeter
  /// so eine Datei.
  static List<CalendarEvent> termineAus(Map<String, dynamic> daten) {
    final ics = daten['ics'] as String?;
    if (ics == null || ics.trim().isEmpty) return const [];
    try {
      return IcsService.ausText(ics);
    } catch (e) {
      FeedbackService.log('ICS nicht lesbar: $e');
      return const [];
    }
  }

  /// Was die andere App geschickt hat, als Termin fuers Formular.
  ///
  /// Reine Rechnung. Ohne Titel, ohne Zeiten, ohne alles bleibt immer noch
  /// ein leeres Formular zur naechsten halben Stunde - besser als nichts
  /// zu tun, denn der Benutzer hat die App ja ausgewaehlt.
  static CalendarEvent vorlageAus(Map<String, dynamic> daten, DateTime jetzt) {
    final ics = daten['ics'] as String?;
    if (ics != null && ics.trim().isNotEmpty) {
      final ausDatei = IcsService.ausText(ics);
      if (ausDatei.isNotEmpty) return ausDatei.first;
    }
    final von = daten['von'] is int
        ? DateTime.fromMillisecondsSinceEpoch(daten['von'] as int)
        : _naechsteHalbe(jetzt);
    final bis = daten['bis'] is int
        ? DateTime.fromMillisecondsSinceEpoch(daten['bis'] as int)
        : von.add(const Duration(hours: 1));
    return CalendarEvent(
      id: '',
      title: (daten['titel'] as String?)?.trim() ?? '',
      description: (daten['beschreibung'] as String?)?.trim() ?? '',
      address: (daten['ort'] as String?)?.trim(),
      startTime: von,
      endTime: bis,
      isAllDay: daten['ganztag'] == true,
    );
  }

  static Future<void> _oeffne(Map<String, dynamic> daten) async {
    final nav = navigator?.currentState;
    if (nav == null) return;
    try {
      // Mehrere Termine in einer Datei: das Formular zeigt immer nur
      // einen, und die anderen waeren stillschweigend weg. Also fragen.
      final alle = termineAus(daten);
      if (alle.length > 1 && !await _alleUebernehmen(nav, alle)) return;
      if (alle.length > 1) return;
      final vorlage = vorlageAus(daten, DateTime.now());
      await nav.push(MaterialPageRoute(
          builder: (_) => EventEditScreen(vorlage: vorlage)));
    } catch (e) {
      FeedbackService.log('Einladung nicht zu oeffnen: $e');
    }
  }

  /// Fragt, was mit einer Datei voller Termine geschehen soll.
  ///
  /// Gibt true zurueck, wenn sie uebernommen wurden - dann ist nichts mehr
  /// zu tun. Bei "Nur den ersten" false, und der Aufrufer macht das
  /// Formular auf.
  static Future<bool> _alleUebernehmen(
      NavigatorState nav, List<CalendarEvent> alle) async {
    final ctx = nav.context;
    final antwort = await showDialog<String>(
      context: ctx,
      builder: (d) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Mehrere Termine',
            style: TextStyle(color: AppColors.textPrimary, fontSize: 16)),
        content: Text(
          'Diese Datei enthält ${alle.length} Termine. '
          'Alle in den Kalender übernehmen, oder nur den ersten ansehen?',
          style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, 'erster'),
            child: const Text('Nur den ersten',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(d, 'alle'),
            child: const Text('Alle übernehmen',
                style: TextStyle(color: AppColors.primary)),
          ),
        ],
      ),
    );
    if (antwort != 'alle') return false;
    // Den Boten vor der Schleife holen: danach ist der Kontext vielleicht
    // schon weg, und dann gaebe es keine Rueckmeldung mehr.
    final messenger = ctx.mounted ? ScaffoldMessenger.maybeOf(ctx) : null;
    const uuid = Uuid();
    var gespeichert = 0;
    for (final e in alle) {
      try {
        await LocalService.saveEvent(e.adoptedAsOwn(newId: uuid.v4()));
        gespeichert++;
      } catch (fehler) {
        FeedbackService.log('Termin aus Datei nicht speicherbar: $fehler');
      }
    }
    messenger?.showSnackBar(SnackBar(
      content: Text('$gespeichert von ${alle.length} Terminen übernommen'),
      duration: const Duration(seconds: 4),
    ));
    return true;
  }
}
