import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;

import 'geo_service.dart';
import 'kartenlink.dart';

/// Ein Ziel, das feststeht: ein Punkt, und wie er heisst.
typedef Ziel = ({GeoPoint punkt, String? name});

/// Macht aus allem, was man einfuegen kann, einen Punkt auf der Karte.
///
/// Drei Wege, und der Reihe nach wird probiert, was ohne Nachfragen geht:
///
/// 1. Im Text stehen schon Koordinaten — [Kartenlink] holt sie heraus,
///    ohne dass irgendetwas das Geraet verlaesst.
/// 2. Es ist ein kurzer Teilen-Link. Dann, und nur dann, geht eine Anfrage
///    an Google: nicht um zu fragen, wo das ist, sondern nur, um der
///    Weiterleitung zu folgen. In der langen Adresse stehen die
///    Koordinaten dann wieder im Klartext.
/// 3. Es ist eine Adresse. Die schlaegt der Geocoder des Geraets nach.
///
/// Der Unterschied ist wichtiger, als er aussieht: Fall 1 und 3 brauchen
/// kein Konto und keinen Schluessel, Fall 2 schickt genau einen Link an
/// Google — den, den man selbst gerade eingefuegt hat.
class Zielsuche {
  Zielsuche._();

  /// Wie oft einer Weiterleitung gefolgt wird, bevor aufgegeben wird.
  /// Kurzlinks brauchen einen Sprung, Google schiebt manchmal einen
  /// zweiten dazwischen. Mehr als das ist eine Schleife.
  static const int _maxSpruenge = 5;

  static const Duration _frist = Duration(seconds: 10);

  /// Nur fuer Tests: statt wirklich ins Netz zu gehen.
  @visibleForTesting
  static Future<String?> Function(Uri uri)? weiterleitung;

  /// Nur fuer Tests: statt den Geocoder des Geraets zu fragen.
  @visibleForTesting
  static Future<GeoPoint> Function(String adresse)? nachschlagen;

  /// Text rein, Ziel raus. Wirft [GeoFehler] mit einem anzeigbaren Satz.
  static Future<Ziel> suchen(String text) async {
    var ziel = Kartenlink.lesen(text);
    if (ziel.leer) {
      throw const GeoFehler('Erst eine Adresse oder einen Karten-Link '
          'einfügen.');
    }

    // Kurzlinks aufloesen, bis Koordinaten dastehen oder Schluss ist.
    var name = ziel.name;
    for (var sprung = 0; ziel.kurzlink != null; sprung++) {
      if (sprung >= _maxSpruenge) {
        throw const GeoFehler('Der Link führt im Kreis. Statt des kurzen '
            'Links die lange Adresse aus dem Browser einfügen.');
      }
      final lang = await _folgen(ziel.kurzlink!);
      ziel = Kartenlink.lesen(lang);
      name ??= ziel.name;
      if (ziel.leer) {
        throw const GeoFehler('Hinter dem Link stand keine Adresse. In '
            'Google Maps auf den Ort tippen und den Link von dort teilen.');
      }
    }

    if (ziel.hatPunkt) {
      return (punkt: GeoPoint(ziel.lat!, ziel.lon!), name: name ?? ziel.name);
    }

    final suchtext = ziel.suchtext;
    if (suchtext == null || suchtext.trim().isEmpty) {
      throw const GeoFehler('Aus dem Link liess sich kein Ort lesen.');
    }
    final punkt = await (nachschlagen ?? GeoService.lookupAddress)(suchtext);
    return (punkt: punkt, name: name ?? suchtext);
  }

  /// Wie [suchen], gibt aber null statt zu werfen — fuer Stellen, an denen
  /// ein fehlendes Ziel kein Fehler ist, sondern nur „dann eben nicht".
  static Future<Ziel?> suchenOderNull(String text) async {
    try {
      return await suchen(text);
    } catch (_) {
      return null;
    }
  }

  // ── Der eine Netzweg ────────────────────────────────────────────────────

  /// Folgt einer Weiterleitung und gibt zurueck, wohin sie zeigt.
  static Future<String> _folgen(Uri uri) async {
    final eigen = weiterleitung;
    if (eigen != null) {
      final ziel = await eigen(uri);
      if (ziel == null) throw const GeoFehler('Der Link antwortet nicht.');
      return ziel;
    }

    final client = http.Client();
    try {
      // Absichtlich ohne automatisches Folgen: wir wollen die Adresse
      // sehen, nicht die Seite dahinter laden.
      final anfrage = http.Request('GET', uri)..followRedirects = false;
      final antwort = await client.send(anfrage).timeout(_frist);
      final ort = antwort.headers['location'];
      if (ort != null && ort.trim().isNotEmpty) {
        return uri.resolve(ort.trim()).toString();
      }

      // Kein Location-Kopf: manchmal kommt stattdessen eine Seite, in der
      // die lange Adresse drinsteht.
      final koerper = await antwort.stream.bytesToString().timeout(_frist);
      final ausHtml = ausSeite(koerper);
      if (ausHtml != null) return ausHtml;

      throw GeoFehler('Der Link liess sich nicht auflösen '
          '(Antwort ${antwort.statusCode}). Die lange Adresse aus dem '
          'Browser einfügen.');
    } on GeoFehler {
      rethrow;
    } on TimeoutException {
      throw const GeoFehler('Der Link hat nicht geantwortet. Das braucht '
          'Internet — später nochmal versuchen.');
    } catch (_) {
      throw const GeoFehler('Der Link liess sich nicht auflösen. Die lange '
          'Adresse aus dem Browser einfügen.');
    } finally {
      client.close();
    }
  }

  /// Die erste Maps-Adresse in einer HTML-Seite.
  @visibleForTesting
  static String? ausSeite(String html) {
    final treffer = RegExp(
      r'''https?://[^"'\s<>\\]*google\.[a-z.]+/maps/[^"'\s<>\\]*''',
      caseSensitive: false,
    ).firstMatch(html);
    return treffer?.group(0)?.replaceAll('&amp;', '&');
  }
}
