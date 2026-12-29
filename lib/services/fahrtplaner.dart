import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/calendar_event.dart';
import '../models/fortbewegung.dart';
import '../models/place.dart' show distanceKm;
import '../models/stopp.dart';
import '../models/todo.dart';
import 'fahrt_service.dart';
import 'feedback_service.dart';
import 'geo_service.dart';
import 'stopp_service.dart';
import 'zielsuche.dart';

/// Eine Fahrt, die bevorsteht: wohin, und wann es dort losgeht.
typedef Fahrtziel = ({
  String id,
  String adresse,
  DateTime start,

  /// Wann es dort zu Ende ist - fuer die Verkehrslage auf dem Rueckweg.
  DateTime ende,
});

/// Eine gemerkte Fahrzeit — mit allem, was noetig ist, um zu entscheiden,
/// ob sie noch gilt.
///
/// Ohne [von] waere nicht zu erkennen, dass die Zahl von zu Hause stammt
/// und man inzwischen woanders steht. Ohne [adresse] bliebe eine alte Zahl
/// am Termin kleben, nachdem das Ziel geaendert wurde.
typedef Gemerkt = ({
  int minuten,
  Fahrtquelle quelle,
  DateTime stand,
  GeoPoint von,
  GeoPoint nach,
  String adresse,

  /// Der Rueckweg, wenn er ein anderer ist als der Hinweg - also wenn die
  /// Zwischenstopps sich unterscheiden. Null heisst: derselbe Weg.
  int? zurueck,

  /// Woran zu erkennen ist, dass die Stopps sich geaendert haben.
  /// Sonst bliebe eine Zahl kleben, die einen Umweg kennt, den es nicht
  /// mehr gibt (siehe [Fahrtplaner.stoppStand]).
  String stopps,
});

/// Entscheidet, welche Fahrzeiten wirklich gerechnet werden — und merkt sie.
///
/// Der Grund, warum es diesen Dienst ueberhaupt gibt: `scheduleAll` laeuft
/// nach **jeder** Aenderung an einem Termin, also auch beim Verschieben
/// eines Blocks mit dem Finger. Wuerde dabei jedes Mal eine Route gerechnet,
/// liefe das Handy heiss und der freie Dienst waere zu Recht verstimmt.
///
/// Darum: gerechnet wird nur, was bevorsteht, und nur, wenn die gemerkte
/// Zahl nicht mehr taugt. Sie taugt nicht mehr, wenn sie zu alt ist, wenn
/// man inzwischen woanders steht, oder wenn das Ziel ein anderes ist.
class Fahrtplaner {
  Fahrtplaner._();

  /// Ob automatisch gerechnet wird.
  static const String prefAn = 'fahrzeit_automatisch';

  static const String prefZeiten = 'fahrzeit_gemerkt';
  static const String prefOrte = 'fahrzeit_orte';

  /// Womit gerechnet wird, wenn am Termin nichts anderes steht.
  static const String prefMittel = 'fahrzeit_mittel';

  /// Was an einzelnen Terminen davon abweicht (Kennung -> Name).
  static const String prefMittelJe = 'fahrzeit_mittel_je';

  /// Der Puffer: die Vorgabe und was davon abweicht.
  static const String prefPuffer = 'fahrzeit_puffer';
  static const String prefPufferTermin = 'fahrzeit_puffer_termin';
  static const String prefPufferSerie = 'fahrzeit_puffer_serie';
  static const String prefPufferKalender = 'fahrzeit_puffer_kalender';

  /// Wie weit voraus gerechnet wird, je Mittel (Name -> Stunden).
  static const String prefSicht = 'fahrzeit_sicht';

  /// Wie weit voraus gerechnet wird.
  ///
  /// Kuerzer als der Horizont des Weckers (7 Tage): eine Fahrzeit fuer
  /// naechsten Dienstag ist nichts wert, die Verkehrslage von heute erst
  /// recht nicht. Der Wecker fuer uebermorgen steht darum weiter mit der
  /// eingestellten Minutenzahl und wird genauer, sobald der Tag naeher ist.
  static const Duration vorausschau = Duration(hours: 24);

  /// Wie frueh ohne eigene Einstellung gerechnet wird.
  ///
  /// Mit dem Auto faehrt man von zu Hause los, und die Zahl von gestern
  /// Abend stimmt am naechsten Morgen noch. Rad und Fuss haengen dagegen
  /// am Standort: wer sich erst mit dem Auto in die Naehe fahren laesst,
  /// stuende sonst viel zu frueh mit dem Rad vor der Tuer. Darum rechnet
  /// die App dafuer erst kurz vorher - dann stimmt der Startpunkt.
  static int sichtVorgabe(Fortbewegung m) =>
      m == Fortbewegung.auto ? vorausschau.inHours : 3;

  /// Wie viele Routen hoechstens in einem Durchgang.
  static const int hoechstens = 8;

  /// Ab wie viel Metern Abstand die alte Zahl nicht mehr gilt.
  static const double naheGenugKm = 0.5;

  static Map<String, Gemerkt> _zeiten = {};
  static Map<String, Ziel> _orte = {};
  static Fortbewegung _mittel = Fortbewegung.auto;
  static Map<String, Fortbewegung> _mittelJe = {};
  static Map<String, int> _sicht = {};
  static bool _geladen = false;

  /// Zaehlt bei jeder Aenderung hoch — die Wochenansicht zeichnet dann neu.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Nur fuer Tests: statt wirklich eine Route zu rechnen.
  @visibleForTesting
  static Future<Fahrzeit> Function(GeoPoint von, GeoPoint nach, DateTime? ab,
      Fortbewegung mittel, List<GeoPoint> zwischen)? rechnenWeg;

  /// Nur fuer Tests: statt wirklich den Standort zu holen.
  @visibleForTesting
  static Future<GeoPoint?> Function()? standortWeg;

  /// Nur fuer Tests: statt wirklich eine Adresse aufzuloesen.
  @visibleForTesting
  static Future<Ziel?> Function(String adresse)? zielWeg;

  // ── Laden und Speichern ─────────────────────────────────────────────────

  static bool get istGeladen => _geladen;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _zeiten = _zeitenAus(prefs.getString(prefZeiten));
    _orte = _orteAus(prefs.getString(prefOrte));
    _mittel = Fortbewegung.aus(prefs.getString(prefMittel));
    _mittelJe = _mittelAus(prefs.getString(prefMittelJe));
    _sicht = _zahlenAus(prefs.getString(prefSicht));
    _puffer = prefs.getInt(prefPuffer) ?? pufferVorgabe;
    _pufferTermin = _zahlenAus(prefs.getString(prefPufferTermin));
    _pufferSerie = _zahlenAus(prefs.getString(prefPufferSerie));
    _pufferKalender = _zahlenAus(prefs.getString(prefPufferKalender));
    _geladen = true;
    revision.value++;
  }

  @visibleForTesting
  static void resetForTesting({
    Map<String, Gemerkt>? zeiten,
    Map<String, Ziel>? orte,
    Fortbewegung mittel = Fortbewegung.auto,
    Map<String, Fortbewegung>? mittelJe,
    Map<String, int>? sicht,
    int puffer = pufferVorgabe,
    Map<String, int>? pufferTermin,
    Map<String, int>? pufferSerie,
    Map<String, int>? pufferKalender,
  }) {
    _zeiten = zeiten ?? {};
    _orte = orte ?? {};
    _mittel = mittel;
    _mittelJe = mittelJe ?? {};
    _sicht = sicht ?? {};
    _puffer = puffer;
    _pufferTermin = pufferTermin ?? {};
    _pufferSerie = pufferSerie ?? {};
    _pufferKalender = pufferKalender ?? {};
    _geladen = true;
    rechnenWeg = null;
    standortWeg = null;
    zielWeg = null;
  }

  /// Die gemerkte Fahrzeit zu einem Termin oder To-do. Ohne `await`, damit
  /// [TravelService.resolve] sie in `build` benutzen kann.
  static Gemerkt? fuer(String id) => _zeiten[id];

  // ── Womit man hinfaehrt ─────────────────────────────────────

  /// Die Vorgabe: womit gerechnet wird, wenn am Termin nichts steht.
  static Fortbewegung get mittel => _mittel;

  /// Was an diesem Termin eingestellt ist - null heisst: die Vorgabe.
  static Fortbewegung? mittelAm(String id) => _mittelJe[id];

  /// Womit fuer diesen Termin wirklich gerechnet wird.
  static Fortbewegung mittelFuer(String id) => _mittelJe[id] ?? _mittel;

  /// Setzt die Vorgabe. Das Gemerkte faellt dabei weg: eine Zahl fuers
  /// Auto taugt nicht als Zahl fuers Rad.
  static Future<void> setMittel(Fortbewegung m) async {
    if (_mittel == m) return;
    _mittel = m;
    // Nur, was der Vorgabe folgt - ein Termin mit eigenem Mittel bleibt.
    _zeiten.removeWhere((id, _) => !_mittelJe.containsKey(id));
    await _sichern();
  }

  /// Setzt das Mittel fuer einen einzelnen Termin; null nimmt es zurueck.
  static Future<void> setMittelAm(String id, Fortbewegung? m) async {
    if (mittelAm(id) == m) return;
    if (m == null) {
      _mittelJe.remove(id);
    } else {
      _mittelJe[id] = m;
    }
    _zeiten.remove(id);
    await _sichern();
  }

  /// Wie viele Stunden im Voraus mit diesem Mittel gerechnet wird.
  static int sichtStunden(Fortbewegung m) =>
      _sicht[m.name] ?? sichtVorgabe(m);

  /// Setzt sie. Die Vorgabe wieder einzustellen, loescht den Eintrag:
  /// sonst bliebe eine Zahl stehen, die zufaellig mal die Vorgabe war.
  static Future<void> setSicht(Fortbewegung m, int stunden) async {
    if (sichtStunden(m) == stunden) return;
    if (stunden == sichtVorgabe(m)) {
      _sicht.remove(m.name);
    } else {
      _sicht[m.name] = stunden;
    }
    await _sichern();
  }

  /// Wie weit voraus fuer dieses Mittel gerechnet wird.
  static Duration vorausschauFuer(Fortbewegung m) =>
      Duration(hours: sichtStunden(m));

  /// Wie weit voraus fuer diesen Termin gerechnet wird.
  ///
  /// Wer vier Stunden faehrt, muss das frueher als drei Stunden vorher
  /// wissen - sonst kaeme die Zahl erst, wenn man laengst unterwegs sein
  /// muesste. Darum zieht eine bekannte lange Fahrzeit die Grenze vor.
  static Duration sichtFuer(String id) {
    final eigen = vorausschauFuer(mittelFuer(id));
    final bekannt = minutenFuer(id);
    if (bekannt == null) return eigen;
    final noetig = Duration(minutes: bekannt + 60);
    return noetig > eigen ? noetig : eigen;
  }

  // ── Puffer ──────────────────────────────────────

  /// Was zu jeder **gerechneten** Route dazukommt, je Seite.
  ///
  /// Eine Route rechnet die Fahrt von Tuer zu Tuer, als stuende man schon
  /// im Auto. In Wirklichkeit zieht man noch die Jacke an, sucht den
  /// Schluessel und parkt am Ende ein - Minuten, die sonst jedes Mal
  /// fehlen. Eine von Hand eingestellte Zahl bleibt unangetastet: wer sie
  /// hinschreibt, hat sein Rechnen schon getan.
  ///
  /// Einstellbar auf vier Ebenen, die genauere gewinnt - wie bei den
  /// An- und Abfahrtszeiten selbst (siehe [TravelService]):
  /// der Termin, die Serie, der Kalender, sonst die Vorgabe.
  static const int pufferVorgabe = 5;

  static int _puffer = pufferVorgabe;
  static Map<String, int> _pufferTermin = {};
  static Map<String, int> _pufferSerie = {};
  static Map<String, int> _pufferKalender = {};

  /// Die Vorgabe, wenn nirgends etwas Genaueres steht.
  static int get puffer => _puffer;

  /// Was ausdruecklich eingestellt ist - null heisst: erbt von weiter oben.
  static int? pufferAm(String id) => _pufferTermin[id];
  static int? pufferAnSerie(String key) => _pufferSerie[key];
  static int? pufferAnKalender(String id) => _pufferKalender[id];

  /// Der Puffer, der hier wirklich gilt.
  static int pufferFuer(String id, {String? serie, String? kalender}) =>
      _pufferTermin[id] ??
      (serie == null ? null : _pufferSerie[serie]) ??
      (kalender == null ? null : _pufferKalender[kalender]) ??
      _puffer;

  static Future<void> setPuffer(int minuten) async {
    _puffer = minuten < 0 ? 0 : minuten;
    await _sichern();
  }

  static Future<void> setPufferAm(String id, int? minuten) async {
    _setzePuffer(_pufferTermin, id, minuten);
    await _sichern();
  }

  static Future<void> setPufferAnSerie(String key, int? minuten) async {
    _setzePuffer(_pufferSerie, key, minuten);
    await _sichern();
  }

  static Future<void> setPufferAnKalender(String id, int? minuten) async {
    _setzePuffer(_pufferKalender, id, minuten);
    await _sichern();
  }

  /// Null nimmt den Eintrag heraus, statt eine Null zu merken: sonst waere
  /// "zurueck auf Vorgabe" nicht von "null Minuten" zu unterscheiden.
  static void _setzePuffer(Map<String, int> wohin, String key, int? minuten) {
    if (minuten == null) {
      wohin.remove(key);
    } else {
      wohin[key] = minuten < 0 ? 0 : minuten;
    }
  }

  /// Eine gerechnete Fahrzeit mit Puffer.
  static int mitPuffer(int minuten,
          {String? id, String? serie, String? kalender}) =>
      minuten +
      (id == null
          ? _puffer
          : pufferFuer(id, serie: serie, kalender: kalender));

  /// Die gerechnete Fahrzeit zu einer Kennung, mit Puffer - die Zahl, mit
  /// der wirklich geplant wird. Null, wenn nichts gerechnet wurde.
  static int? minutenFuer(String id, {String? serie, String? kalender}) {
    final g = _zeiten[id];
    if (g == null) return null;
    return g.minuten +
        pufferFuer(id, serie: serie, kalender: kalender) +
        Stopp.aufenthalt(StoppService.fuer(id), hin: true);
  }

  /// Dasselbe fuer den Rueckweg.
  ///
  /// Ohne Stopps ist es dieselbe Strecke andersherum und damit dieselbe
  /// Zahl. Mit Stopps kann es eine andere sein: wer auf dem Hinweg jemanden
  /// abholt, faehrt zurueck vielleicht geradewegs nach Hause.
  static int? minutenZurueckFuer(String id,
      {String? serie, String? kalender}) {
    final g = _zeiten[id];
    if (g == null) return null;
    return (g.zurueck ?? g.minuten) +
        pufferFuer(id, serie: serie, kalender: kalender) +
        Stopp.aufenthalt(StoppService.fuer(id), hin: false);
  }

  /// Vergisst, was zu einer Kennung gemerkt ist - fuer "neu rechnen" an
  /// einem einzelnen Termin.
  static Future<void> vergessenFuer(String id) async {
    if (_zeiten.remove(id) != null) await _sichern();
  }

  /// Rechnet die Fahrzeit zu einem einzelnen Termin oder To-do neu.
  ///
  /// Die gemerkte Zahl erneuert sich sonst erst, wenn sie zu alt ist oder
  /// man woanders steht (siehe [_taugt]) - wer sie jetzt wissen will,
  /// kommt hier heraus. Null heisst: es kam keine zustande, etwa weil der
  /// Termin zu weit weg ist, kein Standort da war oder die Adresse nicht
  /// gefunden wurde.
  /// Wie weit [neuRechnen] auf Verlangen vorausschaut.
  ///
  /// Von selbst rechnet die App nur [vorausschau] voraus - die Verkehrslage
  /// von heute sagt ueber uebermorgen nichts, und der freie Dienst soll
  /// nicht fuer jede Woche im Voraus befragt werden. Wer aber ausdruecklich
  /// drueckt, will die Zahl jetzt, auch fuer naechste Woche.
  static const Duration aufVerlangen = Duration(days: 365);

  static Future<Gemerkt?> neuRechnen({
    CalendarEvent? event,
    Todo? todo,
    DateTime? jetzt,
  }) async {
    final id = event?.id ?? todo?.id;
    if (id == null) return null;
    await vergessenFuer(id);
    await aktualisieren(
      events: event == null ? const [] : [event],
      todos: todo == null ? const [] : [todo],
      now: jetzt ?? DateTime.now(),
      aufraeumen: false,
      sicht: aufVerlangen,
    );
    return _zeiten[id];
  }

  /// Steht schon ein Punkt zu dieser Adresse? Null heisst: noch nicht
  /// nachgeschlagen, oder nicht gefunden - beides sieht von hier gleich
  /// aus, denn ein Fehlschlag wird nicht gemerkt (er kann am Netz gelegen
  /// haben, und dann waere er beim naechsten Mal keiner mehr).
  static Ziel? ortBekannt(String? adresse) {
    final a = adresse?.trim() ?? '';
    return a.isEmpty ? null : _orte[a];
  }

  /// Setzt den Punkt zu einer Adresse von Hand - wenn der gefundene
  /// falsch war.
  ///
  /// Die gemerkten Fahrzeiten zu dieser Adresse fallen dabei weg: sie
  /// wurden zum alten, falschen Punkt gerechnet.
  static Future<void> ortSetzen(String adresse, Ziel ziel) async {
    final a = adresse.trim();
    if (a.isEmpty) return;
    _orte[a] = ziel;
    _zeiten.removeWhere((_, g) => g.adresse.trim() == a);
    await _sichern();
  }

  /// Schlaegt eine Adresse nach und merkt sie sich. Null heisst: nichts
  /// gefunden. Wirft nie.
  static Future<Ziel?> ortSuchen(String? adresse) async {
    final a = adresse?.trim() ?? '';
    if (a.isEmpty) return null;
    final da = _orte[a];
    if (da != null) return da;
    try {
      final neu = await (zielWeg ?? Zielsuche.suchenOderNull)(a);
      if (neu == null) return null;
      _orte[a] = neu;
      await _sichern();
      return neu;
    } catch (e) {
      FeedbackService.log('Ort nicht aufloesbar: $e');
      return null;
    }
  }

  /// Alles Gemerkte auf einmal — fuer [DepartureReminderService.plan], das
  /// rein gerechnet bleiben soll und darum nichts selbst nachschlaegt.
  static Map<String, Gemerkt> alle() => Map.unmodifiable(_zeiten);

  static Future<bool> istAn() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(prefAn) ?? true;
  }

  static Future<void> setAn(bool an) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefAn, an);
    // Ausschalten heisst: zurueck zu den eingestellten Minuten, und zwar
    // sofort. Bliebe das Gemerkte liegen, stuende weiter eine gerechnete
    // Zahl am Termin, und der Schalter waere eine Luege.
    if (!an) {
      _zeiten = {};
      await _sichern();
      return;
    }
    revision.value++;
  }

  /// Wirft alles Gemerkte weg — fuer den Knopf „neu rechnen".
  static Future<void> vergessen() async {
    _zeiten = {};
    await _sichern();
  }

  /// Eine Karte Kennung -> Minuten aus dem Gespeicherten. Unlesbares
  /// bleibt leer: ein kaputter Eintrag soll nicht den Start verhindern.
  static Map<String, int> _zahlenAus(String? roh) {
    if (roh == null || roh.isEmpty) return {};
    try {
      final karte = jsonDecode(roh) as Map<String, dynamic>;
      return karte.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  static Future<void> _sichern() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        prefZeiten,
        jsonEncode(
            _zeiten.map((k, v) => MapEntry(k, _gemerktNachJson(v)))));
    await prefs.setString(prefOrte,
        jsonEncode(_orte.map((k, v) => MapEntry(k, _zielNachJson(v)))));
    await prefs.setString(prefMittel, _mittel.name);
    await prefs.setString(prefMittelJe,
        jsonEncode(_mittelJe.map((k, v) => MapEntry(k, v.name))));
    await prefs.setString(prefSicht, jsonEncode(_sicht));
    await prefs.setInt(prefPuffer, _puffer);
    await prefs.setString(prefPufferTermin, jsonEncode(_pufferTermin));
    await prefs.setString(prefPufferSerie, jsonEncode(_pufferSerie));
    await prefs.setString(prefPufferKalender, jsonEncode(_pufferKalender));
    revision.value++;
  }

  // ── Die Entscheidung, rein gerechnet ────────────────────────────────────

  /// Wie lange eine Zahl aus dieser Quelle gilt.
  ///
  /// Eine geschaetzte haelt am kuerzesten: sie entstand, weil gerade kein
  /// Dienst antwortete, und soll sich selbst ersetzen, sobald wieder einer
  /// da ist. Eine von Google haelt auch nicht lange — ihr ganzer Wert ist
  /// der Verkehr von jetzt.
  static Duration haltbarkeit(Fahrtquelle quelle) => switch (quelle) {
        Fahrtquelle.google => const Duration(minutes: 45),
        Fahrtquelle.osm => const Duration(hours: 6),
        Fahrtquelle.gerechnet => const Duration(minutes: 15),
      };

  /// Woran zu erkennen ist, dass sich an den Stopps etwas geaendert hat.
  ///
  /// Die Minuten des Aufenthalts stehen mit Absicht **nicht** drin: die
  /// kommen erst beim Herausgeben dazu, dafuer muss keine Route neu
  /// gerechnet werden. Der Weg aendert sich nur durch Orte und Richtungen.
  @visibleForTesting
  static String stoppStand(String id) => StoppService.fuer(id)
      .map((s) => '${s.id}:${s.adresse}:${s.weg.name}')
      .join('|');

  /// Taugt das Gemerkte noch?
  @visibleForTesting
  static bool giltNoch(
    Gemerkt? alt, {
    required Fahrtziel fahrt,
    required GeoPoint standort,
    required DateTime now,
  }) {
    if (alt == null) return false;
    if (alt.adresse != fahrt.adresse) return false;
    // Ein Stopp dazu oder weg heisst ein anderer Weg.
    if (alt.stopps != stoppStand(fahrt.id)) return false;
    if (now.difference(alt.stand) > haltbarkeit(alt.quelle)) return false;
    final weg = distanceKm(standort.latitude, standort.longitude,
        alt.von.latitude, alt.von.longitude);
    return weg <= naheGenugKm;
  }

  /// Welche Fahrten ueberhaupt in Frage kommen: bevorstehend, mit Ziel.
  @visibleForTesting
  static List<Fahrtziel> kandidaten({
    required List<CalendarEvent> events,
    required List<Todo> todos,
    required DateTime now,
    Duration? sicht,
  }) {
    final out = <Fahrtziel>[];

    void nimm(String id, String? adresse, DateTime start, DateTime ende) {
      final ziel = adresse?.trim() ?? '';
      if (ziel.isEmpty) return;
      // Wie weit vorausgeschaut wird, haengt am Mittel - darum je Fahrt.
      final grenze = now.add(sicht ?? sichtFuer(id));
      if (!start.isAfter(now) || start.isAfter(grenze)) return;
      out.add((id: id, adresse: ziel, start: start, ende: ende));
    }

    for (final e in events) {
      if (e.isAllDay || e.infoOnly) continue;
      if (e.status == EventStatus.done) continue;
      nimm(e.id, e.address, e.startTime, e.endTime);
    }
    for (final t in todos) {
      if (t.status == TodoStatus.done || t.isCompleted) continue;
      final tag = t.scheduledDate;
      final std = t.scheduledStartHour;
      if (tag == null || std == null) continue;
      final anfang = DateTime(tag.year, tag.month, tag.day, std,
          t.scheduledStartMinute ?? 0);
      nimm(t.id, t.address, anfang,
          anfang.add(Duration(minutes: t.estimatedMinutes)));
    }

    // Das Naechste zuerst: wenn die Zahl gedeckelt ist, soll sie dort
    // landen, wo es gleich losgeht.
    out.sort((a, b) => a.start.compareTo(b.start));
    return out;
  }

  /// Was davon wirklich gerechnet werden muss.
  @visibleForTesting
  static List<Fahrtziel> offen({
    required List<Fahrtziel> fahrten,
    required GeoPoint standort,
    required DateTime now,
    int grenze = hoechstens,
  }) =>
      fahrten
          .where((f) => !giltNoch(_zeiten[f.id],
              fahrt: f, standort: standort, now: now))
          .take(grenze)
          .toList();

  // ── Der Durchgang ───────────────────────────────────────────────────────

  /// Frischt die Fahrzeiten auf. Wirft nie.
  ///
  /// Gibt zurueck, wie viele Routen wirklich gerechnet wurden — null, wenn
  /// gar nichts versucht wurde (abgeschaltet, nichts zu tun, kein Standort).
  static Future<int?> aktualisieren({
    required List<CalendarEvent> events,
    required List<Todo> todos,
    required DateTime now,
    bool aufraeumen = true,
    Duration? sicht,
  }) async {
    try {
      if (!await istAn()) return null;
      if (!_geladen) await load();
      // Ohne die Stopps waere der Weg ein anderer, als er wirklich ist.
      if (!StoppService.istGeladen) await StoppService.load();

      final fahrten =
          kandidaten(events: events, todos: todos, now: now, sicht: sicht);
      if (fahrten.isEmpty) {
        // Nichts vor: dann auch nicht nach dem Standort fragen. Sonst
        // leuchtet bei jeder Kleinigkeit das Standort-Symbol auf.
        return null;
      }

      final standort =
          await (standortWeg ?? GeoService.currentPositionOrNull)();
      if (standort == null) {
        // Mit dem Grund. Ohne ihn stand im Fehlerbericht dreimal
        // „kein Standort" und man wusste immer noch nicht, ob der
        // Standortdienst aus ist, das Recht fehlt oder nur kein Empfang war.
        final grund = GeoService.letzterGrund;
        FeedbackService.log('Fahrzeit: kein Standort, bleibt bei den '
            'eingestellten Minuten'
            '${grund == null ? '' : ' — $grund'}');
        return null;
      }

      final zuTun = offen(fahrten: fahrten, standort: standort, now: now);
      if (zuTun.isEmpty) return 0;

      var gerechnet = 0;
      for (final fahrt in zuTun) {
        final ziel = await _ziel(fahrt.adresse);
        if (ziel == null) continue;
        final mittel = mittelFuer(fahrt.id);
        final stopps = StoppService.fuer(fahrt.id);
        final hin = await _punkte(Stopp.aufWeg(stopps, hin: true));
        final fahrzeit = await (rechnenWeg ?? _rechnen)(
            standort, ziel.punkt, abfahrt(fahrt, standort, ziel.punkt,
                mittel, now),
            mittel, hin);
        gerechnet++;

        // Der Rueckweg nur, wenn er ein anderer ist - sonst waere es eine
        // zweite Anfrage fuer dieselbe Zahl.
        int? zurueck;
        if (andererRueckweg(stopps)) {
          final zurueckPunkte = await _punkte(
              Stopp.aufWeg(stopps, hin: false));
          final rueck = await (rechnenWeg ?? _rechnen)(
              ziel.punkt, standort, fahrt.ende, mittel, zurueckPunkte);
          zurueck = rueck.minuten;
          gerechnet++;
        }

        _zeiten[fahrt.id] = (
          minuten: fahrzeit.minuten,
          quelle: fahrzeit.quelle,
          stand: fahrzeit.stand,
          von: standort,
          nach: ziel.punkt,
          adresse: fahrt.adresse,
          zurueck: zurueck,
          stopps: stoppStand(fahrt.id),
        );
      }

      // Nur beim Durchgang ueber alles: wer fuer einen einzelnen Termin
      // rechnet, haette hier sonst das Gemerkte aller anderen weggeraeumt.
      if (aufraeumen) _aufraeumen(events: events, todos: todos);
      await _sichern();
      return gerechnet;
    } catch (e) {
      // Eine Fahrzeit, die nicht kommt, darf den Wecker nicht aufhalten.
      FeedbackService.log('Fahrzeiten nicht aufgefrischt: ${e.runtimeType}');
      return null;
    }
  }

  /// Wann man zu dieser Fahrt wohl losfaehrt.
  ///
  /// Die Verkehrslage wird fuer eine Uhrzeit abgefragt, und die richtige
  /// ist die der **Abfahrt**, nicht die des Termins: zu einem Termin um
  /// 18:00 faehrt man bei einer Dreiviertelstunde Weg um 17:15 los, und um
  /// 17:15 steht der Verkehr anders als um 18:00.
  ///
  /// Wie lange der Weg dauert, weiss man vorher nicht - darum die
  /// Luftlinien-Schaetzung, die ohne Netz auskommt. Sie liegt daneben,
  /// aber um Minuten, nicht um eine Stunde. Schon vorbei heisst: jetzt.
  @visibleForTesting
  static DateTime abfahrt(Fahrtziel fahrt, GeoPoint von, GeoPoint nach,
      Fortbewegung mittel, DateTime now) {
    final grob = FahrtService.geschaetzt(von, nach, mittel).minuten;
    final los = fahrt.start.subtract(Duration(minutes: grob));
    return los.isBefore(now) ? now : los;
  }

  static Future<Fahrzeit> _rechnen(GeoPoint von, GeoPoint nach, DateTime? ab,
          Fortbewegung mittel, List<GeoPoint> zwischen) =>
      FahrtService.rechnen(
          von: von,
          nach: nach,
          abfahrt: ab,
          mittel: mittel,
          zwischen: zwischen);

  /// Ist der Rueckweg ein anderer als der Hinweg?
  ///
  /// Nur dann lohnt die zweite Anfrage. Gleich ist er, wenn jeder Stopp
  /// auf beiden Wegen liegt - dann ist es dieselbe Strecke andersherum.
  @visibleForTesting
  static bool andererRueckweg(List<Stopp> stopps) =>
      stopps.any((s) => s.weg != StoppWeg.beide);

  /// Die Punkte zu den Stopps - aus dem Ort, sonst nachgeschlagen.
  ///
  /// Ein Stopp, zu dem sich nichts finden laesst, faellt weg: lieber die
  /// Strecke ohne ihn als gar keine Zahl.
  static Future<List<GeoPoint>> _punkte(List<Stopp> stopps) async {
    final out = <GeoPoint>[];
    for (final s in stopps) {
      final da = s.punkt;
      if (da != null) {
        out.add(da);
        continue;
      }
      if (s.adresse.trim().isEmpty) continue;
      final ziel = await _ziel(s.adresse);
      if (ziel != null) out.add(ziel.punkt);
    }
    return out;
  }

  /// Adresse zu Koordinaten — einmal, dann gemerkt.
  ///
  /// Eine Adresse bleibt, wo sie ist. Das jedes Mal nachzuschlagen waere
  /// eine Anfrage fuer eine Antwort, die sich nie aendert.
  static Future<Ziel?> _ziel(String adresse) async {
    final da = _orte[adresse];
    if (da != null) return da;
    final neu = await (zielWeg ?? Zielsuche.suchenOderNull)(adresse);
    if (neu == null) {
      FeedbackService.log('Fahrzeit: Ziel nicht aufloesbar');
      return null;
    }
    _orte[adresse] = neu;
    return neu;
  }

  /// Gemerktes zu Terminen, die es nicht mehr gibt, fliegt raus.
  static void _aufraeumen({
    required List<CalendarEvent> events,
    required List<Todo> todos,
  }) {
    final da = {...events.map((e) => e.id), ...todos.map((t) => t.id)};
    _zeiten.removeWhere((id, _) => !da.contains(id));
  }

  // ── JSON ────────────────────────────────────────────────────────────────

  static Map<String, dynamic> _gemerktNachJson(Gemerkt g) => {
        'minuten': g.minuten,
        if (g.zurueck != null) 'zurueck': g.zurueck,
        if (g.stopps.isNotEmpty) 'stopps': g.stopps,
        'quelle': g.quelle.name,
        'stand': g.stand.toIso8601String(),
        'vonLat': g.von.latitude,
        'vonLon': g.von.longitude,
        'nachLat': g.nach.latitude,
        'nachLon': g.nach.longitude,
        'adresse': g.adresse,
      };

  static Map<String, Gemerkt> _zeitenAus(String? roh) {
    final out = <String, Gemerkt>{};
    _jedenEintrag(roh, (schluessel, karte) {
      final stand = DateTime.tryParse('${karte['stand']}');
      final minuten = (karte['minuten'] as num?)?.toInt();
      if (stand == null || minuten == null) return;
      final von = _punktAus(karte['vonLat'], karte['vonLon']);
      final nach = _punktAus(karte['nachLat'], karte['nachLon']);
      if (von == null || nach == null) return;
      out[schluessel] = (
        minuten: minuten,
        quelle: Fahrtquelle.values.firstWhere(
            (q) => q.name == karte['quelle'],
            orElse: () => Fahrtquelle.gerechnet),
        stand: stand,
        von: von,
        nach: nach,
        adresse: '${karte['adresse'] ?? ''}',
        zurueck: (karte['zurueck'] as num?)?.toInt(),
        stopps: '${karte['stopps'] ?? ''}',
      );
    });
    return out;
  }

  static Map<String, dynamic> _zielNachJson(Ziel z) => {
        'lat': z.punkt.latitude,
        'lon': z.punkt.longitude,
        'name': z.name,
      };

  static Map<String, Fortbewegung> _mittelAus(String? roh) {
    if (roh == null || roh.isEmpty) return {};
    try {
      final karte = jsonDecode(roh) as Map<String, dynamic>;
      return karte.map((k, v) => MapEntry(k, Fortbewegung.aus('$v')));
    } catch (e) {
      FeedbackService.log('Fortbewegung nicht lesbar: $e');
      return {};
    }
  }

  static Map<String, Ziel> _orteAus(String? roh) {
    final out = <String, Ziel>{};
    _jedenEintrag(roh, (schluessel, karte) {
      final punkt = _punktAus(karte['lat'], karte['lon']);
      if (punkt == null) return;
      out[schluessel] = (punkt: punkt, name: karte['name'] as String?);
    });
    return out;
  }

  static GeoPoint? _punktAus(Object? lat, Object? lon) {
    if (lat is! num || lon is! num) return null;
    return GeoPoint(lat.toDouble(), lon.toDouble());
  }

  /// Unlesbar Gespeichertes darf die App nicht aufhalten — es ist nur ein
  /// Zwischenspeicher, er faellt beim naechsten Durchgang ohnehin neu an.
  static void _jedenEintrag(
      String? roh, void Function(String, Map<String, dynamic>) tu) {
    if (roh == null || roh.isEmpty) return;
    try {
      final daten = jsonDecode(roh);
      if (daten is! Map) return;
      daten.forEach((schluessel, wert) {
        if (wert is Map<String, dynamic>) tu('$schluessel', wert);
      });
    } catch (_) {
      // nichts; leer ist besser als kaputt
    }
  }
}
