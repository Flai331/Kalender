import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import '../app_colors.dart';
import '../models/calendar_event.dart';
import '../models/todo.dart';
import '../models/yearly_checklist.dart';
import '../models/sonnenlauf.dart';
import '../services/daylight_service.dart';
import '../models/reichweite.dart';
import '../services/geraete_kalender_service.dart';
import '../services/departure_reminder_service.dart';
import '../services/listen_service.dart';
import '../services/local_service.dart';
import '../services/place_reminder_service.dart';
import '../services/todo_lauf.dart';
import '../services/category_service.dart';
import '../services/fahrtplaner.dart';
import '../services/beschreibung.dart';
import '../services/todo_freigabe_service.dart';
import '../services/travel_service.dart';
import '../services/widget_service.dart';
import '../services/geraete_schreiber.dart';
import 'serien_frage.dart';
import '../services/ics_service.dart';
import '../models/ics_source.dart';
import 'week_day_column.dart';
import 'month_grid.dart';
import '../todos/todo_status_dialog.dart';
import '../widgets/feedback_button.dart';
import '../week/event_status_dialog.dart';
import '../week/fahrzeit_zeile.dart';
import '../services/navi.dart';
import '../week/ort_zeile.dart';
import '../week/event_edit_screen.dart';
import '../week/todo_blatt.dart';
import '../week/todo_freigabe_zeile.dart';
import '../week/travel_override_dialog.dart';
import '../todos/todo_edit_screen.dart';
import 'nachholen.dart';
import 'terminbindung.dart';
import 'planungsvorrat.dart';
import 'randzug.dart';
import 'zoomanker.dart';
import '../models/stopp.dart';
import '../services/stopp_service.dart';
import 'fahrt_blatt.dart';
import 'weg_zeile.dart';

const _uuid = Uuid();

/// Der Zeitraum, den die Ansicht zeigt.
enum CalendarView { tag, woche, monat }

class WeekScreen extends StatefulWidget {
  const WeekScreen({super.key});

  @override
  State<WeekScreen> createState() => WeekScreenState();
}

class WeekScreenState extends State<WeekScreen>
    with WidgetsBindingObserver {
  late DateTime _weekStart;
  late DateTime _selectedDay;
  /// Erster Tag des Monats, den die Monatsansicht zeigt.
  late DateTime _month;
  CalendarView _view = CalendarView.woche;

  /// Laeuft gerade ein Abruf von Hand? Hindert am zweiten Tippen und
  /// zeigt den Kringel im Knopf.
  bool _aktualisiertGerade = false;
  final ScrollController _scrollController = ScrollController();

  /// Der Rahmen um den scrollbaren Zeitbereich — von dort kommt das
  /// Sichtfeld fuer den Sog am Rand.
  final GlobalKey _zeitfeldKey = GlobalKey();

  /// Zieht die Ansicht mit, wenn man etwas an ihre Kante haelt.
  late final Randzug _randzug;

  // Daten-Streams
  Stream<List<CalendarEvent>>? _eventsStream;
  Stream<List<Todo>>? _todosStream;
  Stream<List<Todo>>? _unscheduledStream;

  List<CalendarEvent> _events = [];
  List<CalendarEvent> _icsEvents = [];
  List<Todo> _todos = [];
  /// Tag, fuer den zuletzt Liegengebliebenes nachgeholt wurde.
  DateTime? _carriedOverFor;

  /// Der zuletzt bekannte Stand der echten Termine von heute.
  /// Siehe [_belegteZeitenHeute].
  (DateTime, List<Zeitblock>)? _belegtHeute;
  List<Todo> _unscheduled = [];

  /// Laeuft gerade ein Abruf?
  ///
  /// Ohne das stiessen sich zwei an: der Abruf meldet am Ende eine neue
  /// Fassung, und wer darauf hoert, faengt noch einen an.
  bool _icsLaedt = false;

  /// Das To-do, das gerade auf seinen Platz wartet.
  ///
  /// Ein Tipp in der Leiste nimmt es in die Hand, der naechste Tipp im
  /// Kalender setzt es ab. Dazwischen darf man scrollen, blättern und
  /// umschalten — genau das kann ein Zug mit dem Finger nicht, und bei
  /// vielen To-dos ging die Sucherei deshalb hin und her.
  Todo? _inDerHand;

  /// So viele Kacheln stehen höchstens in der Leiste.
  ///
  /// Darueber hinaus hiesse seitwaerts suchen. Der Rest steht hinter der
  /// letzten Kachel im grossen Blatt — untereinander und mit Suche.
  static const _maxKacheln = 8;

  /// Auf welche Liste die Todo-Leiste gefiltert ist. `null` heisst: alle.
  /// Nur hier gemerkt, nicht gespeichert — ein Filter ist ein Handgriff,
  /// keine Einstellung.
  String? _poolListe;
  List<YearlyChecklist> _pendingChecklists = [];
  List<IcsSource> _icsSources = [];
  bool _outlookAllowTodoDrop = false;

  Timer? _nowTimer;
  List<String> _blockingAllDayCats = ['vacation'];
  final Set<String> _noSlotTodos = {};

  /// Die Termine, mit denen der laufende Planungsdurchgang rechnet. Je
  /// Durchgang einmal beschafft und nur, wenn wirklich etwas zu planen ist.
  Planungsvorrat? _vorrat;
  final Set<String> _overriddenIcsIds = {};

  /// Termine, die gerade drueben geloescht werden.
  ///
  /// Das Loeschen selbst geht schnell, aber danach liest die App alle
  /// Kalender neu - rund zehn Sekunden, in denen der Termin sonst noch
  /// dastuende, obwohl er schon weg ist. Er geht darum sofort aus der
  /// Ansicht und kommt nur zurueck, wenn der Kalender das Loeschen nicht
  /// angenommen hat. Anders als `_overriddenIcsIds` wird das hier nicht
  /// gespeichert: ausgeblendet ist er nicht, er ist weg.
  final Set<String> _verschwindend = {};
  static const String _overriddenIcsKey = IcsService.overriddenKey;

  double _hourHeight = 60.0;
  double _baseHourHeight = 60.0;
  bool _isCtrlPressed = false;
  static const int _startHour = 0;
  static const int _endHour = 24;

  double _hourHeightForSnap(int snap) {
    switch (snap) {
      case 15: return 150.0;
      case 5:  return 360.0;
      case 1:  return 720.0;
      default: return _baseHourHeight;
    }
  }

  void _onSnapChanged() {
    final dragging = SnapState.isDraggingNotifier.value;
    final snap    = SnapState.snapNotifier.value;
    final newH    = dragging ? _hourHeightForSnap(snap) : _baseHourHeight;
    if (newH == _hourHeight) return;

    final ratio      = newH / _hourHeight;
    final oldOffset  = _scrollController.hasClients ? _scrollController.offset : 0.0;

    // Vor dem setState abgegriffen: nachher steht die Geometrie schon auf
    // der neuen Stundenhoehe.
    final anker = Zoomanker.anker(
      zeigerPunkt: _randzug.zeigerPunkt,
      sichtfeld: _sichtfeld(),
      zugLaeuft: SnapState.zugLaeuft.value,
    );

    setState(() => _hourHeight = newH);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.jumpTo(Zoomanker.neueStelle(
        stelle: oldOffset,
        anker: anker,
        faktor: ratio,
        hoechstens: _scrollController.position.maxScrollExtent,
      ));
    });
  }

  bool _onKey(KeyEvent event) {
    final isCtrl = HardwareKeyboard.instance.logicalKeysPressed.any((k) =>
        k == LogicalKeyboardKey.controlLeft ||
        k == LogicalKeyboardKey.controlRight);
    if (isCtrl != _isCtrlPressed) setState(() => _isCtrlPressed = isCtrl);
    return false; // don't consume
  }

  void _onCtrlScroll(double dy) {
    final factor = dy > 0 ? 0.88 : 1.12;
    final newBase = (_baseHourHeight * factor).clamp(30.0, 300.0);
    if (newBase == _baseHourHeight) return;

    final oldOffset = _scrollController.hasClients ? _scrollController.offset : 0.0;
    final viewportH = _scrollController.hasClients
        ? _scrollController.position.viewportDimension
        : 0.0;
    final ratio = newBase / _baseHourHeight;

    setState(() {
      _baseHourHeight = newBase;
      _hourHeight = newBase;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final center = oldOffset + viewportH / 2;
      final newOffset = (center * ratio - viewportH / 2)
          .clamp(0.0, _scrollController.position.maxScrollExtent);
      _scrollController.jumpTo(newOffset);
    });
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _selectedDay = DateTime.now();
    _weekStart = _getWeekStart(DateTime.now());
    _month = DateTime(_selectedDay.year, _selectedDay.month, 1);
    _initStreams();
    _loadOverrides().then((_) => _loadIcsEvents());
    _checkYearlyChecklists();
    DaylightService.sonneAn.addListener(_sonneGeaendert);
    // Der Standort kommt erst nach ein paar Augenblicken. Danach einmal neu
    // zeichnen, sonst bliebe der Kalender bis zur naechsten Beruehrung ohne
    // Sonne — beim ersten Start, wenn noch nichts gemerkt ist.
    DaylightService.loadSettings()
        .then((_) => DaylightService.prefetchLocation())
        .then((_) {
      if (mounted) setState(() {});
    });
    _loadBlockingCats();
    SnapState.snapNotifier.addListener(_onSnapChanged);
    SnapState.isDraggingNotifier.addListener(_onSnapChanged);
    _randzug = Randzug(
      scroller: _scrollController,
      sichtfeld: _sichtfeld,
      stundenhoehe: () => _hourHeight,
      nachziehen: SnapState.nachziehen,
    );
    SnapState.zugLaeuft.addListener(_zugGeaendert);
    // Neue An-/Abfahrtsvorgabe oder umbenannte Kategorie: sofort neu
    // zeichnen. Die Termine selbst haben sich nicht geaendert, der Stream
    // meldet also nichts.
    TravelService.revision.addListener(_onTravelChanged);
    TodoFreigabe.revision.addListener(_onTravelChanged);
    IcsService.revision.addListener(_icsPufferNeu);
    CategoryService.revision.addListener(_onTravelChanged);
    // Eine frisch gerechnete Fahrzeit aendert, wie breit der Anfahrtsstreifen
    // am Termin liegt — auch dafuer meldet der Stream nichts.
    Fahrtplaner.revision.addListener(_onTravelChanged);
    HardwareKeyboard.instance.addHandler(_onKey);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToNow();
      _autoShiftOverdueTodos();
    });
    _loadTodoDropSettings();
    _nowTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) {
        setState(() {});
        _autoShiftOverdueTodos();
      }
    });
  }

  /// Das sichtbare Stueck Zeitachse auf dem Bildschirm.
  ///
  /// `null` heisst: gerade keins da — die Monatsansicht hat keine Zeitachse,
  /// und vor dem ersten Bild steht noch nichts.
  Rect? _sichtfeld() {
    final box = _zeitfeldKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  /// Der Finger ist weitergewandert. Nur waehrend eines Zuges interessant —
  /// sonst waere jedes Wischen ein Sog.
  void _zeigerBewegt(PointerMoveEvent e) {
    if (!SnapState.zugLaeuft.value) return;
    _randzug.zeiger(e.position);
  }

  void _zugGeaendert() {
    if (!SnapState.zugLaeuft.value) _randzug.halt();
  }

  DateTime _getWeekStart(DateTime date) {
    // Auf Mitternacht des Montags, sonst fehlen beim Oeffnen am Nachmittag
    // die Termine von heute morgen.
    return addDays(DateTime(date.year, date.month, date.day), -(date.weekday - 1));
  }

  /// Erster Tag, den die aktuelle Ansicht zeigt.
  DateTime get _visibleStart => _view == CalendarView.monat
      ? monthGridDays(_month).first
      : DateTime(_weekStart.year, _weekStart.month, _weekStart.day);

  /// Erster Tag *nach* der aktuellen Ansicht.
  DateTime get _visibleEnd => _view == CalendarView.monat
      ? addDays(monthGridDays(_month).last, 1)
      : addDays(_visibleStart, 7);

  /// Beim Umschalten von Woche auf Tag: **heute**, wenn heute in der
  /// gezeigten Woche liegt — sonst der Montag dieser Woche.
  ///
  /// Wer in dieser Woche steht, meint meistens heute. Wer in eine andere
  /// geblaettert hat, meint ihren Anfang und nicht einen Tag, der dort gar
  /// nicht vorkommt.
  DateTime get _tagDerWoche {
    final start =
        DateTime(_weekStart.year, _weekStart.month, _weekStart.day);
    final jetzt = DateTime.now();
    final heute = DateTime(jetzt.year, jetzt.month, jetzt.day);
    final ende = DateTime(start.year, start.month, start.day + 7);
    return !heute.isBefore(start) && heute.isBefore(ende) ? heute : start;
  }

  /// Der Tag, auf dem die Ansicht gerade steht. Beim Umschalten bleibt man
  /// damit am selben Datum, statt auf heute zurueckzufallen.
  DateTime get _anchorDay => switch (_view) {
        CalendarView.tag => _selectedDay,
        CalendarView.woche => _tagDerWoche,
        CalendarView.monat =>
          (_selectedDay.year == _month.year && _selectedDay.month == _month.month)
              ? _selectedDay
              : _month,
      };

  void _onTravelChanged() {
    if (mounted) setState(() {});
  }

  /// Zurueck aus dem Hintergrund: alles noch einmal lesen.
  ///
  /// Die Knoepfe auf dem Sperrbildschirm schreiben aus einer **eigenen**
  /// Flutter-Maschine in dieselbe Datei. Drift merkt davon nichts — seine
  /// Streams melden nur, was durch dieselbe Verbindung geschrieben wurde.
  /// Ohne dieses Neulesen stuende hier noch "nicht angefangen", waehrend
  /// das To-do laengst laeuft.
  @override
  void didChangeAppLifecycleState(AppLifecycleState zustand) {
    if (zustand != AppLifecycleState.resumed) return;
    if (!mounted) return;
    setState(_initStreams);
  }

  void _initStreams() {
    // Die Monatsansicht braucht den ganzen sichtbaren Monat, nicht nur eine
    // Woche — deshalb hier der Zeitraum der Ansicht.
    _eventsStream = LocalService.eventsForRange(_visibleStart, _visibleEnd);
    _todosStream = LocalService.todosForRange(_visibleStart, _visibleEnd);
    _unscheduledStream = LocalService.unscheduledTodos();
  }

  void reload() {
    setState(() {
      _weekStart = _getWeekStart(_selectedDay);
      _initStreams();
    });
    // Erst die Ausgeblendeten, dann die Termine: beim Wechsel auf diese
    // Ansicht kann in den Einstellungen gerade einer zurueckgeholt worden
    // sein.
    _loadOverrides().then((_) => _loadIcsEvents());
  }

  /// Von Hand aktualisieren.
  ///
  /// Der Knopf tut mehr als [reload]: er wirft den Abo-Puffer weg, damit
  /// wirklich neu geholt wird (sonst gilt ein Abruf 15 Minuten lang), und
  /// stellt danach die Wecker neu — daran haengen die Fahrzeiten. Und er
  /// **sagt, was dabei herauskam**: ein Kalender, der nicht antwortet, sieht
  /// sonst aus wie einer ohne Termine.
  Future<void> _aktualisieren() async {
    if (_aktualisiertGerade) return;
    setState(() {
      _aktualisiertGerade = true;
      _weekStart = _getWeekStart(_selectedDay);
      _initStreams();
    });
    // Auch die Planung holt dann neu, nicht nur die Ansicht.
    IcsService.pufferVeralten();
    final messenger = ScaffoldMessenger.of(context);
    try {
      final fehler = await _loadIcsEvents();
      // Der Knopf frischt auch die gerechneten An- und Abfahrtszeiten auf.
      // Von selbst erneuern sie sich erst, wenn sie zu alt sind oder man
      // woanders steht - wer hier drueckt, will den Stand von jetzt.
      final fahrzeiten = await Fahrtplaner.istAn();
      if (fahrzeiten) await Fahrtplaner.vergessen();
      await DepartureReminderService.scheduleAll();
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
          content: Text(_abrufText(fehler, fahrzeiten: fahrzeiten),
              style: const TextStyle(color: Colors.white)),
          backgroundColor:
              fehler.isEmpty ? AppColors.card : AppColors.fixedTag,
          duration: const Duration(seconds: 3),
        ));
    } finally {
      if (mounted) setState(() => _aktualisiertGerade = false);
    }
  }

  String _abrufText(List<IcsSource> fehler, {bool fahrzeiten = false}) {
    final fahrt = fahrzeiten ? ' Fahrzeiten neu gerechnet.' : '';
    if (fehler.isEmpty) {
      final n = _icsEvents.length;
      if (_icsSources.isEmpty) return 'Aktualisiert.$fahrt';
      return 'Aktualisiert — $n Abo-${n == 1 ? "Termin" : "Termine"} '
          'in dieser Ansicht.$fahrt';
    }
    final namen = fehler.map(IcsService.quellenName).join(', ');
    return 'Keine Antwort von: $namen. Der letzte Stand bleibt stehen.';
  }

  /// Holt die Abo-Termine und gibt zurueck, welche Kalender stumm blieben.
  ///
  /// **Zweimal gezeichnet, wenn es etwas zu zeigen gibt.** Erst der letzte
  /// Stand, ohne zu warten — beim Blaettern steht die Woche damit sofort
  /// da, statt leer zu bleiben, bis ein langsamer Server geantwortet hat.
  /// Gleich danach, was der Abruf bringt. Ist der Puffer frisch, ist das
  /// dieselbe Liste und es aendert sich nichts.
  Future<List<IcsSource>> _loadIcsEvents() async {
    final sofort = IcsService.letzterStand;
    if (sofort != null && mounted) _zeigeIcs(sofort);
    _icsLaedt = true;
    final Abruf abruf;
    try {
      abruf = await IcsService.abrufen();
    } finally {
      _icsLaedt = false;
    }
    if (!mounted) return abruf.fehler;
    _zeigeIcs(abruf);
    return abruf.fehler;
  }

  /// Ein neuer Abruf ist da — auch wenn ihn jemand anders ausgeloest hat.
  ///
  /// Die Planung frischt den Puffer jede Viertelstunde auf. Ohne das hier
  /// saehe die Woche davon nichts, solange niemand blaettert.
  void _icsPufferNeu() {
    if (!mounted) return;
    final stand = IcsService.letzterStand;
    if (stand != null) _zeigeIcs(stand);
    // Gilt der Puffer nicht mehr — jemand hat in den Einstellungen etwas
    // geaendert —, muss wirklich neu geholt werden. Sonst sieht man die
    // Aenderung erst, wenn man das naechste Mal blaettert.
    if (IcsService.pufferAlter == null && !_icsLaedt) _loadIcsEvents();
  }

  /// Uebernimmt einen Abruf in die Ansicht.
  ///
  /// Was ein stummer Kalender zuletzt hergab, steht schon im Abruf selbst
  /// (`IcsService.abrufen`) — hier wird nur noch ausgesiebt, was in den
  /// sichtbaren Zeitraum hineinreicht. Eine Reise ueber den Monatswechsel
  /// soll in beiden Monaten stehen, darum reicht hineinreichen.
  void _zeigeIcs(Abruf abruf) {
    final start = _visibleStart;
    final end = _visibleEnd;
    bool sichtbar(CalendarEvent e) =>
        e.startTime.isBefore(end) &&
        !e.endTime.isBefore(start) &&
        !_overriddenIcsIds.contains(e.id) &&
        !_verschwindend.contains(e.id);
    setState(() {
      // Was die App selbst in einen Kalender des Handys geschrieben hat,
      // kommt von dort zurueck - auf drei Wegen, und nur auf einem davon mit
      // der Kennung von damals. Darum hier noch einmal nach Titel und
      // Beginn, sonst stuende jeder eigene Termin zweimal da.
      _icsEvents = GeraeteSchreiber.ohneZurueckgekommene(
          abruf.events.where(sichtbar).toList(), _events);
    });
  }

  // ── Sonnenstand ──────────────────────────────────────

  /// Der Lauf der Sonne an diesem Tag, oder null.
  ///
  /// Wird bei jedem Bildlauf abgefragt — der Dienst merkt sich die
  /// gerechneten Tage, hier steht also nur die Frage, ob ueberhaupt.
  Sonnenlauf? _sonne(DateTime tag) => DaylightService.sonneAn.value
      ? DaylightService.sonnenlauf(tag)
      : null;

  void _sonneGeaendert() {
    if (mounted) setState(() {});
  }

  /// Welche Abo-Termine ausgeblendet sind.
  ///
  /// Ersetzt die Liste, statt sie zu ergaenzen: in den Einstellungen kann
  /// einer wieder sichtbar gemacht worden sein, und der muss hier auch
  /// wieder auftauchen.
  Future<void> _loadOverrides() async {
    final ids = await IcsService.overriddenIds();
    if (mounted) {
      setState(() {
        _overriddenIcsIds
          ..clear()
          ..addAll(ids);
      });
    }
  }

  /// Nimmt einen Termin aus dem Kalender des Handys heraus - richtig, auf
  /// allen Geraeten, die diesen Kalender haben.
  ///
  /// Anders als "Ausblenden": das versteckt ihn nur hier und laesst ihn
  /// drueben stehen. Darum gibt es diesen Knopf auch nur bei Terminen aus
  /// einem Handy-Kalender; in einem Abonnement aus dem Netz darf die App
  /// nicht schreiben.
  Future<void> _druebenLoeschen(CalendarEvent event) async {
    final serie = GeraeteKalenderService.istWiederholung(event.id);
    final Reichweite? weite = serie
        ? await serienFrage(context, titel: event.title, loeschen: true)
        : (await _loeschenBestaetigen(event))
            ? Reichweite.nurDieser
            : null;
    if (weite == null || !mounted) return;
    // Zuerst aus der Ansicht, dann erst drueben: alles andere sieht aus,
    // als haette der Knopf nicht getroffen.
    final weg = GeraeteKalenderService.betroffene(_icsEvents, event, weite);
    setState(() {
      _verschwindend.addAll(weg);
      _icsEvents = _icsEvents.where((e) => !weg.contains(e.id)).toList();
    });
    final ok =
        await GeraeteSchreiber.druebenEntfernen(event.id, reichweite: weite);
    if (!mounted) return;
    if (!ok) {
      // Er ist doch noch da: zurueck in die Ansicht, sonst fehlt er bis
      // zum naechsten Abruf, ohne geloescht zu sein.
      setState(() => _verschwindend.removeAll(weg));
      await _loadIcsEvents();
      if (!mounted) return;
      // Meist: der Kalender laesst sich nur lesen. Ausblenden geht immer,
      // also steht es gleich als Ausweg daneben.
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text(
            'Das hat der Kalender nicht angenommen — vielleicht ist er '
            'nur zum Lesen.'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(
          label: 'Ausblenden',
          onPressed: () => _ausblenden(event),
        ),
      ));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(weite == Reichweite.nurDieser
          ? '${event.title} gelöscht'
          : '${event.title}: ${weite.label.toLowerCase()} gelöscht'),
      duration: const Duration(seconds: 4),
    ));
    // Jetzt erst die Kalender neu lesen. Der Merker bleibt so lange
    // stehen: ein Abruf, der noch unterwegs war, brachte ihn sonst
    // zurueck.
    await _loadIcsEvents();
    if (!mounted) return;
    setState(() => _verschwindend.removeAll(weg));
  }



  /// Die Rueckfrage vor dem Loeschen eines einzelnen Termins.
  Future<bool> _loeschenBestaetigen(CalendarEvent event) async {
    final ja = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Im Kalender löschen?',
            style: TextStyle(color: AppColors.textPrimary)),
        content: Text(
          '„${event.title}" wird aus dem Kalender des Handys entfernt '
          '— auf allen Geräten, die ihn haben. Einen ganzen Kalender '
          'nur verstecken geht in den Einstellungen.',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Behalten',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Löschen',
                style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    return ja == true;
  }

  /// Nur hier verstecken, drueben stehen lassen.
  Future<void> _ausblenden(CalendarEvent event) async {
    _overriddenIcsIds.add(event.id);
    await _saveOverrides();
    if (!mounted) return;
    setState(() {
      _icsEvents = _icsEvents.where((e) => e.id != event.id).toList();
    });
  }

  /// Einen ausgeblendeten Termin wieder zeigen.
  ///
  /// Ausblenden loescht drueben nichts - es merkt sich nur eine Kennung.
  /// Sie wieder zu vergessen reicht, damit der Termin beim naechsten
  /// Lesen wieder dasteht.
  Future<void> _wiederZeigen(String id) async {
    _overriddenIcsIds.remove(id);
    await _saveOverrides();
    await _loadIcsEvents();
  }

  Future<void> _saveOverrides() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_overriddenIcsKey, _overriddenIcsIds.toList());
  }

  CalendarEvent _convertIcsToApp(CalendarEvent ics) {
    // Beim Übernehmen verliert der Termin seine Herkunft: neue Kennung, keine
    // Quelle, keine Serie. Eine eingestellte An-/Abfahrt hinge damit in der
    // Luft — sie wird als eigener Wert mitgenommen, damit "Bearbeiten" nicht
    // heimlich das Aussehen ändert. War nichts eingestellt, erbt der Termin
    // ab jetzt die Vorgabe des eigenen Kalenders.
    final resolved = TravelService.resolve(ics);
    final before =
        resolved.travelMinutesBefore > 0 ? resolved.travelMinutesBefore : null;
    final after =
        resolved.travelMinutesAfter > 0 ? resolved.travelMinutesAfter : null;
    return ics.adoptedAsOwn(
      newId: _uuid.v4(),
      travelBeforeOverride: before,
      travelAfterOverride: after,
    );
  }

  Future<CalendarEvent> _adoptIcsEvent(
      CalendarEvent icsEvent, CalendarEvent Function(CalendarEvent) transform) async {
    // Guard: already adopted → skip to prevent duplicate entries
    if (_overriddenIcsIds.contains(icsEvent.id)) {
      return _convertIcsToApp(icsEvent);
    }
    final appEvent = transform(_convertIcsToApp(icsEvent));
    _overriddenIcsIds.add(icsEvent.id);
    // Remove from local list BEFORE any async — prevents a double entry
    if (mounted) {
      setState(() {
        _icsEvents = _icsEvents.where((e) => e.id != icsEvent.id).toList();
      });
    }
    _saveOverrides(); // fire-and-forget
    await LocalService.saveEvent(appEvent);
    // Der alte ICS-Termin ist ab jetzt ausgeblendet; seine eigene Einstellung
    // ist damit toter Ballast. Die Serien-Einstellung bleibt — die anderen
    // Vorkommen hängen noch daran.
    await TravelService.setEventTimes(icsEvent.id, null);
    unawaited(DepartureReminderService.scheduleAll());
    return appEvent;
  }

  void _scrollToNow() {
    final now = DateTime.now();
    final offset =
        (16.0 + (now.hour - _startHour) * _hourHeight + now.minute).clamp(0.0, double.infinity);
    if (_scrollController.hasClients) {
      _scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    }
  }

  Future<void> _checkYearlyChecklists() async {
    final checklists = await LocalService.getYearlyChecklists();
    final now = DateTime.now();
    final pending =
        checklists.where((c) => c.shouldTrigger(now)).toList();
    if (pending.isNotEmpty && mounted) {
      setState(() => _pendingChecklists = pending);
    }
  }

  /// Ein Schritt vor (+1) oder zurueck (-1) — je nach Ansicht ein Tag, eine
  /// Woche oder ein Monat.
  void _navigate(int direction) {
    switch (_view) {
      case CalendarView.tag:
        _navigateDay(direction);
      case CalendarView.woche:
        _navigateWeek(direction);
      case CalendarView.monat:
        _navigateMonth(direction);
    }
  }

  /// Wischen nach links blaettert vor, nach rechts zurueck. Die Pfeile oben
  /// in der Titelzeile tun dasselbe, nur findet die am Handy niemand.
  void _onSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    // Darunter war es kein Wischen, sondern ein Verrutschen beim Tippen.
    if (velocity.abs() < 120) return;
    _navigate(velocity < 0 ? 1 : -1);
  }

  void _navigateMonth(int direction) {
    setState(() {
      _month = DateTime(_month.year, _month.month + direction, 1);
      _initStreams();
    });
    _loadIcsEvents();
  }

  void _navigateWeek(int direction) {
    setState(() {
      _weekStart = addDays(_weekStart, 7 * direction);
      _selectedDay = _weekStart;
      _initStreams();
    });
    _loadIcsEvents();
  }

  void _navigateDay(int direction) {
    final next = addDays(_selectedDay, direction);
    final newWeekStart = _getWeekStart(next);
    final weekChanged = !_isSameDay(newWeekStart, _weekStart);
    setState(() {
      _selectedDay = next;
      if (weekChanged) {
        _weekStart = newWeekStart;
        _initStreams();
      }
    });
    if (weekChanged) _loadIcsEvents();
  }

  /// Umschalten zwischen Tag, Woche und Monat, ohne das Datum zu verlieren.
  void _setView(CalendarView view) {
    if (view == _view) return;
    final anchor = _anchorDay;
    setState(() {
      _view = view;
      _selectedDay = anchor;
      _weekStart = _getWeekStart(anchor);
      _month = DateTime(anchor.year, anchor.month, 1);
      _initStreams();
    });
    _loadIcsEvents();
  }

  /// Tippen auf den Titel springt in jeder Ansicht zurueck auf heute.
  void _goToToday() {
    final today = DateTime.now();
    setState(() {
      _selectedDay = today;
      _weekStart = _getWeekStart(today);
      _month = DateTime(today.year, today.month, 1);
      _initStreams();
    });
    _loadIcsEvents();
  }

  /// Tippen auf einen Tag im Monatsraster oeffnet ihn als Tagesansicht.
  void _openDay(DateTime day) {
    setState(() {
      _view = CalendarView.tag;
      _selectedDay = day;
      _weekStart = _getWeekStart(day);
      _initStreams();
    });
    _loadIcsEvents();
  }

  List<CalendarEvent> _eventsForDay(DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    final icsFiltered = _icsEvents.where((e) => !_overriddenIcsIds.contains(e.id));
    final seen = <String>{};
    final all = [..._events, ...icsFiltered]
        .where((e) => seen.add(e.id))
        .toList();
    // Hier werden die An-/Abfahrtszeiten eingesetzt: eigener Wert, sonst
    // Serie, sonst Kalender-Vorgabe. Alles dahinter — Zeichnen, Kollisionen,
    // Auto-Shift — rechnet unveraendert mit travelMinutesBefore/After.
    return TravelService.resolveAll(all.where((e) {
      return !e.isAllDay &&
          e.startTime.isBefore(dayEnd) &&
          e.endTime.isAfter(dayStart);
    }))
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
  }

  List<CalendarEvent> _allDayEventsForDay(DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final icsFiltered = _icsEvents.where((e) => !_overriddenIcsIds.contains(e.id));
    final seen = <String>{};
    final all = [..._events, ...icsFiltered].where((e) => seen.add(e.id)).toList();
    return all.where((e) {
      if (!e.isAllDay) return false;
      final eStart = DateTime(e.startTime.year, e.startTime.month, e.startTime.day);
      // ICS DTEND is exclusive; if end == start treat as 1-day
      var eEnd = DateTime(e.endTime.year, e.endTime.month, e.endTime.day);
      if (!eEnd.isAfter(eStart)) eEnd = eStart.add(const Duration(days: 1));
      return !dayStart.isBefore(eStart) && dayStart.isBefore(eEnd);
    }).toList();
  }

  /// Returns (blockStart, blockEnd) in minutes-since-midnight including travel.
  static (int, int) _eventBlock(CalendarEvent e) {
    final start = e.startTime.hour * 60 + e.startTime.minute;
    final end   = e.endTime.hour   * 60 + e.endTime.minute;
    return (start - e.travelMinutesBefore, end + e.travelMinutesAfter);
  }

  List<Todo> _todosForDay(DateTime day) {
    final dayStart = DateTime(day.year, day.month, day.day);
    final dayEnd = dayStart.add(const Duration(days: 1));
    return _todos.where((t) {
      if (t.scheduledDate == null || t.scheduledStartHour == null) return false;
      final todoStart = DateTime(
        t.scheduledDate!.year, t.scheduledDate!.month, t.scheduledDate!.day,
        t.scheduledStartHour!, t.scheduledStartMinute ?? 0,
      );
      final todoEnd = todoStart.add(Duration(minutes: t.estimatedMinutes));
      return todoStart.isBefore(dayEnd) && todoEnd.isAfter(dayStart);
    }).toList();
  }

  Future<void> _onTodoDrop(
      Todo todo, DateTime day, int hour, int minute) async {
    final dropStart = hour * 60 + minute;
    final dropEnd = dropStart + todo.estimatedMinutes;
    // Include todo's own travel in the drop block
    final todoBlockStart = dropStart - todo.travelMinutesBefore;
    final todoBlockEnd   = dropEnd   + todo.travelMinutesAfter;
    final dayEvents = _eventsForDay(day);

    for (final event in dayEvents) {
      final (evStart, evEnd) = _eventBlock(event);
      final overlaps = todoBlockStart < evEnd && todoBlockEnd > evStart;
      if (overlaps && !_todoDropAllowed(event)) {
        if (mounted) {
          // Der Knopf an der Meldung: wer hier haengenbleibt, will fast
          // immer genau diesen einen Termin freigeben — und nicht erst den
          // Termin antippen, um den Schalter zu suchen. Danach laeuft das
          // Ablegen von selbst weiter.
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(
              content: Text(
                'Nicht erlaubt: "${event.title}" blockiert diesen Zeitraum.',
                style: const TextStyle(color: Colors.white),
              ),
              backgroundColor: Colors.redAccent,
              duration: const Duration(seconds: 6),
              action: SnackBarAction(
                label: 'Erlauben',
                textColor: Colors.white,
                onPressed: () async {
                  await TodoFreigabe.setTermin(event.id, true);
                  if (!mounted) return;
                  await _onTodoDrop(todo, day, hour, minute);
                },
              ),
            ));
        }
        return;
      }
    }

    final updated = todo.copyWith(
      scheduledDate: DateTime(day.year, day.month, day.day),
      scheduledStartHour: hour,
      scheduledStartMinute: minute,
    );
    await LocalService.saveTodo(updated);
    // Die Abfahrt haengt an der neuen Uhrzeit.
    unawaited(DepartureReminderService.scheduleAll());
  }

  /// Am Rand gezogen: der Termin faengt frueher an oder hoert spaeter auf.
  ///
  /// Derselbe Weg wie beim Verschieben - ein Termin aus einem Abo wird
  /// dabei uebernommen, denn in ein webcal schreibt niemand zurueck.
  Future<void> _onEventZiehen(
      CalendarEvent event, DateTime anfang, DateTime ende) async {
    if (event.source == 'ics') {
      await _adoptIcsEvent(
          event, (e) => e.copyWith(startTime: anfang, endTime: ende));
      return;
    }
    await LocalService.saveEvent(
        event.copyWith(startTime: anfang, endTime: ende));
    unawaited(DepartureReminderService.scheduleAll());
  }

  /// Dasselbe am eingeplanten To-do: Anfang und geschaetzte Dauer.
  Future<void> _onTodoZiehen(Todo todo, DateTime anfang, int minuten) async {
    final tag = todo.scheduledDate ?? anfang;
    await LocalService.saveTodo(todo.copyWith(
      scheduledDate: DateTime(tag.year, tag.month, tag.day),
      scheduledStartHour: anfang.hour,
      scheduledStartMinute: anfang.minute,
      estimatedMinutes: minuten,
    ));
    unawaited(DepartureReminderService.scheduleAll());
  }

  Future<void> _onEventDrop(
      CalendarEvent event, DateTime day, int hour, int minute) async {
    final duration = event.endTime.difference(event.startTime);
    final newStart = DateTime(day.year, day.month, day.day, hour, minute);
    final newEnd = newStart.add(duration);

    if (event.source == 'ics') {
      await _adoptIcsEvent(event, (e) => e.copyWith(startTime: newStart, endTime: newEnd));
      return;
    }

    final updated = event.copyWith(startTime: newStart, endTime: newEnd);
    await LocalService.saveEvent(updated);
    unawaited(DepartureReminderService.scheduleAll());
  }

  Future<void> _onEventTap(CalendarEvent event) async {
    // ICS-Event: in App-Event konvertieren und bearbeiten
    if (event.source == 'ics') {
      // Vorher stand hier manchmal „Importierter Kalender": die Liste der
      // Quellen wird einmal beim Oeffnen der Woche geholt, und wer danach
      // in den Einstellungen etwas aendert, sah den alten Stand. Ein Blick
      // in die Einstellungen kostet nichts.
      await _loadTodoDropSettings();
      if (!mounted) return;
      // Ein Termin aus dem Kalenderspeicher des Handys laesst sich dort
      // aendern, wo er liegt. Ein Abo aus dem Netz nicht — in ein
      // webcal schreibt niemand zurueck.
      final istGeraet = GeraeteKalenderService.istGeraeteTermin(event);
      final action = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.surface,
          title: Text(event.title,
              style: const TextStyle(color: AppColors.textPrimary)),
          // Scrollbar, weil eine lange Beschreibung den Inhalt sonst ueber
          // die Knoepfe hinausschob: „Schliessen" lag dann mitten im Text.
          content: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                // Mit Losfahren und Rueckkunft, wie im Blatt zum eigenen
                // Termin: die Uhrzeit zum Aufbrechen ist die, nach der man
                // sich richtet.
                FahrzeitZeile.zeitLabel(event, mitDatum: true),
                style: const TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 13,
                    height: 1.6),
              ),
              _kalenderZeile(event),
              // Der Ort und ob er gefunden wurde: ohne ihn gibt es weder
              // Fahrzeit noch Navigation, und das sah man dem Blatt
              // vorher nicht an.
              OrtZeile(id: event.id, adresse: event.address),
              WegZeile(id: event.id),
              // Was an An- und Abfahrt haengt: vorher sah man das erst,
              // wenn man den Knopf drueckte.
              FahrzeitZeile(
                  event: event, kalenderName: _kalenderName(event)),
              if (_beschreibung(event).isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(_beschreibung(event),
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
              ],
              // Ein Termin nur zur Kenntnis blockiert ohnehin nichts.
              if (!event.infoOnly)
                TodoFreigabeZeile(
                  event: event,
                  kalenderName: _kalenderName(event),
                  kalenderErlaubt: _kalenderErlaubt(event),
                ),
            ],
          )),
          actions: [
            // Nicht „Abbrechen": der Schalter oben speichert sofort, und
            // dieser Knopf nimmt davon nichts zurueck. Er schliesst nur.
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Schließen',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
            // Im Kalender des Handys darf die App wirklich loeschen - dort
            // steht der Termin, und sie hat Schreibrecht. Ein Abonnement
            // aus dem Netz liest sie nur: dort bleibt "Ausblenden" die
            // ehrliche Wahl, denn drueben loeschen kann sie nicht.
            TextButton(
              onPressed: () =>
                  Navigator.pop(ctx, istGeraet ? 'erase' : 'delete'),
              child: Text(istGeraet ? 'Löschen' : 'Ausblenden',
                  style: const TextStyle(color: Colors.redAccent)),
            ),
            // Zu einem Termin, der nur zur Kenntnis dasteht, faehrt man
            // nicht hin: resolve() erzwingt dort 0/0. Der Knopf wuerde einen
            // Dialog oeffnen, dessen Eingabe nirgends ankommt.
            if (!event.infoOnly)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'travel'),
                child: const Text('An-/Abfahrt',
                    style: TextStyle(color: AppColors.primary)),
              ),
            // Der Ort aus dem Abo ist die Adresse, aus der auch die
            // Fahrzeit gerechnet wird - also kann man von hier losfahren.
            if ((event.address ?? '').trim().isNotEmpty)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'navi'),
                onLongPress: () => Navigator.pop(ctx, 'navi-blatt'),
                child: const Text('Navigieren',
                    style: TextStyle(color: AppColors.accent)),
              ),
            // Die Kopie in die App gibt es weiterhin — fuer den Fall,
            // dass man den Termin der App wirklich haben will (eigene
            // Kategorie, Wiederholung, Vorlage). Beim Handy-Kalender ist
            // sie aber nicht mehr der einzige Weg.
            if (istGeraet)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'uebernehmen'),
                child: const Text('Übernehmen',
                    style: TextStyle(color: AppColors.textSecondary)),
              ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'edit'),
              child: Text(istGeraet ? 'Ändern' : 'Bearbeiten',
                  style: const TextStyle(color: AppColors.primary)),
            ),
          ],
        ),
      );
      if (action == null || !mounted) return;
      if (action == 'delete') {
        _overriddenIcsIds.add(event.id);
        _saveOverrides();
        if (mounted) {
          setState(() {
            _icsEvents = _icsEvents.where((e) => e.id != event.id).toList();
          });
          // Mit Rueckgaengig: ausgeblendet ist nicht geloescht, und wer
          // danebengetippt hat, soll nicht in die Einstellungen muessen.
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('${event.title} ausgeblendet'),
            duration: const Duration(seconds: 5),
            action: SnackBarAction(
              label: 'Rückgängig',
              onPressed: () => _wiederZeigen(event.id),
            ),
          ));
        }
        return;
      }
      if (action == 'erase') {
        await _druebenLoeschen(event);
        return;
      }
      if (action == 'navi' || action == 'navi-blatt') {
        await _navi(event, blatt: action == 'navi-blatt');
        return;
      }
      // An-/Abfahrt ohne Übernahme: der Termin bleibt am Abonnement.
      if (action == 'travel') {
        if (!mounted) return;
        await TravelOverrideDialog.show(context, event, _kalenderName(event));
        return;
      }
      // Aendern, wo er liegt: keine Kopie, kein Ziel. Danach muss der
      // Kalender neu gelesen werden — die Kennung einer Wiederholung
      // gilt nach einer Verschiebung nicht mehr.
      if (action == 'edit' && istGeraet) {
        final ergebnis = await Navigator.push<Object?>(
          context,
          MaterialPageRoute(
              builder: (_) => EventEditScreen(event: event, drueben: true)),
        );
        if (!mounted) return;
        // Geloescht: der Termin geht sofort aus der Ansicht, das Neulesen
        // laeuft dahinter. Sonst stuende er noch zehn Sekunden da.
        if (ergebnis is Reichweite) {
          final weg = GeraeteKalenderService.betroffene(
              _icsEvents, event, ergebnis);
          setState(() {
            _verschwindend.addAll(weg);
            _icsEvents = _icsEvents.where((e) => !weg.contains(e.id)).toList();
          });
          IcsService.pufferVeralten();
          await _loadIcsEvents();
          if (!mounted) return;
          setState(() => _verschwindend.removeAll(weg));
          return;
        }
        if (ergebnis == true) {
          IcsService.pufferVeralten();
          await _loadIcsEvents();
        }
        return;
      }
      if (action == 'edit' || action == 'uebernehmen') {
        final appEvent = await _adoptIcsEvent(event, (e) => e);
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => EventEditScreen(event: appEvent)),
        );
      }
      return;
    }

    final result = await EventStatusDialog.show(context: context, event: event);
    if (result == null || !mounted) return;

    final now = DateTime.now();
    CalendarEvent updated;

    switch (result) {
      case 'start':
        updated = event.copyWith(
          status: EventStatus.started,
          actualStart: now,
        );
        await LocalService.saveEvent(updated);
      case 'pause':
        final pausedExtra = event.pauseStart != null
            ? now.difference(event.pauseStart!).inMinutes
            : 0;
        updated = event.copyWith(
          status: EventStatus.paused,
          pausedMinutes: event.pausedMinutes + pausedExtra,
          pauseStart: now,
        );
        await LocalService.saveEvent(updated);
      case 'resume':
        updated = event.copyWith(
          status: EventStatus.started,
          pauseStart: null,
        );
        await LocalService.saveEvent(updated);
      case 'done':
        updated = event.copyWith(
          status: EventStatus.done,
          actualEnd: now,
        );
        await LocalService.saveEvent(updated);
      case 'navi':
        await _navi(event);
      case 'edit':
        if (!mounted) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
              builder: (_) => EventEditScreen(event: event)),
        );
      case 'delete':
        await LocalService.deleteEvent(event.id);
        // Sonst meldet sich die App noch fuer einen Termin, den es nicht
        // mehr gibt.
        await PlaceReminderService.cancelFor(event.id);
        await DepartureReminderService.cancelFor(event.id);
    }
  }

  /// Macht die Navigation zum Ziel eines Termins auf.
  ///
  /// Der gerechnete Punkt geht vor der Adresse: mit ihm hat die App die
  /// Fahrzeit gerechnet, und so faehrt man auch dorthin.
  /// Macht die Navigation zum Ziel eines Termins auf.
  ///
  /// Hat der Termin Zwischenstopps - oder haelt man den Knopf gedrueckt -,
  /// kommt vorher das Fahrt-Blatt: dort steht, was unterwegs angefahren
  /// wird, und dort laesst sich fuer diese eine Fahrt etwas dazunehmen
  /// oder abwaehlen.
  Future<void> _navi(CalendarEvent event, {bool blatt = false}) async {
    var stopps = const <Stopp>[];
    final amTermin = StoppService.fuer(event.id);
    if (blatt || amTermin.isNotEmpty) {
      final wahl = await fahrtBlatt(context,
          ziel: event.title, amTermin: amTermin);
      if (wahl == null || !mounted) return;
      stopps = wahl.stopps;
    }
    final ging = await Navi.starten(
      adresse: event.address,
      punkt: Navi.punkt(event.id, event.address),
      name: event.title,
      zwischen: halteAus(stopps),
      mittel: Fahrtplaner.mittelFuer(event.id),
    );
    if (!mounted || ging) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Keine App für die Navigation gefunden'),
      duration: Duration(seconds: 3),
    ));
  }

  /// Hakt ein To-do ab: Status, Dauer-Lernwert und der Zeitplan dahinter.
  Future<void> _markTodoDone(Todo todo, DateTime now) async {
    // Abhaken, Dauer lernen und den Zeitplan dahinter verschieben macht
    // TodoLauf; hier bleibt nur, was der Bildschirm dazu sagt.
    final delta = await TodoLauf.anwenden(todo, Lauf.fertig, jetzt: now);
    final verschoben = delta != 0;
    if (!mounted) return;

    if (verschoben) {
      // Hier kein "Rückgängig": die Folgetermine sind mitgewandert, ein
      // halbes Zurueck waere schlimmer als keins.
      final msg = delta < 0
          ? '${(-delta)} min früher – Zeitplan vorgezogen'
          : '$delta min später – Zeitplan nach hinten verschoben';
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 2)));
    } else {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${todo.title} erledigt'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Rückgängig',
          onPressed: () => LocalService.saveTodo(todo),
        ),
      ));
    }
  }

  /// Macht ein erledigtes To-do wieder offen. `isCompleted` muss mit
  /// zurueck, sonst bleibt es aus der Todo-Leiste verschwunden.
  Future<void> _reopenTodo(Todo todo) async {
    await LocalService.saveTodo(todo.reopen());
  }

  /// Der Haken im Block: ein Tipp erledigt, ein zweiter macht es wieder auf.
  Future<void> _toggleTodoDone(Todo todo) async {
    if (todo.status == TodoStatus.done) {
      await _reopenTodo(todo);
      return;
    }
    await _markTodoDone(todo, DateTime.now());
  }

  Future<void> _onTodoTap(Todo todo) async {
    final result =
        await TodoStatusDialog.show(context: context, todo: todo);
    if (result == null || !mounted) return;

    // Verschieben steht mit seiner Zahl im Ergebnis ('shift:10'), nicht als
    // eigenes Wort - die drei Knoepfe und die eigene Zahl sind sonst
    // derselbe Fall. Mit Rueckgaengig: ein kleiner Knopf ist schnell
    // danebengedrueckt.
    final minuten = TodoLauf.minutenAus(result);
    if (minuten != null) {
      final vorher = todo;
      await TodoLauf.verschieben(todo, minuten);
      if (!mounted) return;
      final wohin = minuten > 0 ? '$minuten Min. später' : 'auf '
          '${-minuten} Min. früher';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('${todo.title} $wohin'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: 'Rückgängig',
          onPressed: () => TodoLauf.zurueck(vorher),
        ),
      ));
      return;
    }

    final now = DateTime.now();
    Todo updated;

    switch (result) {
      // Start, Pause und Weiter rechnet TodoLauf — dieselben Knoepfe
      // stehen auf dem Sperrbildschirm, und zwei Rechnungen fuer dasselbe
      // laufen frueher oder spaeter auseinander.
      case 'start':
        await TodoLauf.anwenden(todo, Lauf.start, jetzt: now);
      case 'pause':
        await TodoLauf.anwenden(todo, Lauf.pause, jetzt: now);
      case 'resume':
        await TodoLauf.anwenden(todo, Lauf.weiter, jetzt: now);
      case 'done':
        await _markTodoDone(todo, now);
      case 'reopen':
        await _reopenTodo(todo);
      case 'unschedule':
        updated = todo.copyWith(scheduledDate: null,
            scheduledStartHour: null, scheduledStartMinute: null);
        await LocalService.saveTodo(updated);
      case 'navi':
        // Auch beim To-do: Stopps zuerst, dann die Karte.
        var stopps = const <Stopp>[];
        if (StoppService.fuer(todo.id).isNotEmpty) {
          final wahl = await fahrtBlatt(context,
              ziel: todo.title, amTermin: StoppService.fuer(todo.id));
          if (wahl == null || !mounted) return;
          stopps = wahl.stopps;
        }
        final ging = await Navi.starten(
          adresse: todo.address,
          punkt: Navi.punkt(todo.id, todo.address),
          name: todo.title,
          zwischen: halteAus(stopps),
          mittel: Fahrtplaner.mittelFuer(todo.id),
        );
        if (mounted && !ging) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('Keine App für die Navigation gefunden'),
            duration: Duration(seconds: 3),
          ));
        }
      case 'edit':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => TodoEditScreen(todo: todo)),
        );
      case 'delete':
        // Mitsamt seinen Meldungen: sonst stuende es noch auf dem
        // Sperrbildschirm und meldete sich zum Losfahren, obwohl es das
        // To-do nicht mehr gibt.
        await TodoLauf.loeschen(todo.id);
    }
  }

  /// Lange auf eine freie Stelle gedrueckt: dort einen Termin anlegen.
  ///
  /// Das Formular geht erst beim Loslassen auf, mit der Uhrzeit unter dem
  /// Finger und einer Stunde Dauer. Angelegt wird nichts, solange niemand
  /// speichert — wer sich vertippt hat, geht einfach zurueck.
  Future<void> _neuerTerminBei(DateTime start) async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EventEditScreen(start: start)),
    );
  }

  Future<void> _addEvent() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const EventEditScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Der Horcher sitzt ueber dem ganzen Bildschirm, nicht nur ueber der
    // Zeitachse: Zeigerereignisse gehen nach dem Aufsetzen immer denselben
    // Weg wie beim ersten Druck. Saesse er nur um den Zeitbereich, bekaeme
    // ein Zug, der unten in der Todo-Leiste anfaengt, nie einen Sog — und
    // genau der braucht ihn am dringendsten.
    //
    // Der Finger selbst, nicht `details.offset` aus dem DragTarget: das
    // meint die **obere Kante** des Gezogenen und steht bei feinem Raster
    // hunderte Pixel ueber dem Finger.
    return Listener(
      onPointerMove: _zeigerBewegt,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: _buildAppBar(),
        body: Stack(
          children: [
            Column(
              children: [
                if (_pendingChecklists.isNotEmpty) _buildChecklistBanner(),
                Expanded(
                  child: GestureDetector(
                    onHorizontalDragEnd: _onSwipe,
                    child: switch (_view) {
                      CalendarView.tag => _buildDayView(),
                      CalendarView.woche => _buildWeekView(),
                      CalendarView.monat => _buildMonthView(),
                    },
                  ),
                ),
              ],
            ),
            // Snap-Level + Zeit Overlay
            AnimatedBuilder(
              animation: Listenable.merge([
                SnapState.isDraggingNotifier,
                SnapState.snapNotifier,
                SnapState.currentTimeNotifier,
              ]),
              builder: (ctx, _) {
                if (!SnapState.isDraggingNotifier.value) return const SizedBox.shrink();
                final snap = SnapState.snapNotifier.value;
                final time = SnapState.currentTimeNotifier.value;
                return Positioned(
                  bottom: 80,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(24),
                        boxShadow: [BoxShadow(color: Colors.black38, blurRadius: 10)],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (time.isNotEmpty) ...[
                            Text(
                              time,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 1,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(width: 1, height: 20, color: Colors.white38),
                            const SizedBox(width: 10),
                          ],
                          Text(
                            snap == 1 ? '1 min' : '$snap min',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
        // Die Todo-Leiste sitzt im unteren Balken des Scaffolds, nicht als
        // letztes Element der Spalte. Nur so hebt Flutter den Plus-Knopf von
        // selbst darueber — vorher sass er genau auf dem letzten To-do und
        // deckte es zu. Die Hoehe ergibt sich dabei von allein, egal ob die
        // Leiste leer (52 px) oder gefuellt (72 px) ist.
        bottomNavigationBar: _buildTodoPool(),
        floatingActionButton: FloatingActionButton(
          heroTag: 'week_fab',
          onPressed: _addEvent,
          backgroundColor: AppColors.primary,
          child: const Icon(Icons.add, color: Colors.white),
        ),
      ),
    );
  }

  String _dayLabel() {
    const weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
    final wd = weekdays[_selectedDay.weekday - 1];
    return '$wd, ${_selectedDay.day}.${_selectedDay.month}.${_selectedDay.year}';
  }

  String _weekLabel() {
    final weekEnd = addDays(_weekStart, 6);
    return '${_weekStart.day}.${_weekStart.month} – '
        '${weekEnd.day}.${weekEnd.month}.${weekEnd.year}';
  }

  IconData _viewIcon(CalendarView view) => switch (view) {
        CalendarView.tag => Icons.view_day_outlined,
        CalendarView.woche => Icons.view_week_outlined,
        CalendarView.monat => Icons.calendar_month_outlined,
      };

  String _viewName(CalendarView view) => switch (view) {
        CalendarView.tag => 'Tag',
        CalendarView.woche => 'Woche',
        CalendarView.monat => 'Monat',
      };

  /// Monatsraster. Die Termine kommen aus demselben Stream wie in der Woche,
  /// nur ueber den ganzen Monat.
  Widget _buildMonthView() {
    return StreamBuilder<List<CalendarEvent>>(
      stream: _eventsStream,
      builder: (ctx, evSnap) {
        _events = evSnap.data ?? [];
        return MonthGrid(
          month: _month,
          selectedDay: _selectedDay,
          days: monthGridDays(_month),
          entriesForDay: _monthEntriesForDay,
          onDayTap: _openDay,
        );
      },
    );
  }

  /// Was an einem Tag im Monatsraster steht: erst die ganztaegigen Termine,
  /// dann die mit Uhrzeit in zeitlicher Reihenfolge.
  List<CalendarEvent> _monthEntriesForDay(DateTime day) =>
      [..._allDayEventsForDay(day), ..._eventsForDay(day)];

  AppBar _buildAppBar() {
    final label = switch (_view) {
      CalendarView.tag => _dayLabel(),
      CalendarView.woche => _weekLabel(),
      CalendarView.monat => '${monthNames[_month.month - 1]} ${_month.year}',
    };

    return AppBar(
      backgroundColor: AppColors.surface,
      elevation: 0,
      leading: IconButton(
        icon: const Icon(Icons.chevron_left, color: AppColors.textPrimary),
        onPressed: () => _navigate(-1),
      ),
      title: GestureDetector(
        onTap: _goToToday,
        child: Text(
          label,
          style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600),
        ),
      ),
      centerTitle: true,
      actions: [
        IconButton(
          icon: const Icon(Icons.chevron_right, color: AppColors.textPrimary),
          onPressed: () => _navigate(1),
        ),
        IconButton(
          tooltip: 'Abos neu holen und Wecker neu stellen',
          icon: _aktualisiertGerade
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.primary),
                )
              : const Icon(Icons.refresh, color: AppColors.textPrimary),
          onPressed: _aktualisiertGerade ? null : _aktualisieren,
        ),
        PopupMenuButton<CalendarView>(
          icon: Icon(_viewIcon(_view), color: AppColors.textPrimary),
          tooltip: 'Ansicht',
          color: AppColors.surface,
          onSelected: _setView,
          itemBuilder: (ctx) => [
            for (final view in CalendarView.values)
              PopupMenuItem<CalendarView>(
                value: view,
                height: 42,
                child: Row(
                  children: [
                    Icon(_viewIcon(view),
                        size: 18,
                        color: view == _view
                            ? AppColors.primary
                            : AppColors.textSecondary),
                    const SizedBox(width: 10),
                    Text(_viewName(view),
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: view == _view
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: view == _view
                                ? AppColors.primary
                                : AppColors.textPrimary)),
                  ],
                ),
              ),
          ],
        ),
        const FeedbackIconButton(),
      ],
    );
  }

  Widget _buildChecklistBanner() {
    final checklist = _pendingChecklists.first;
    return Container(
      color: AppColors.vacation.withValues(alpha: 0.15),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          const Icon(Icons.event_available,
              color: AppColors.vacation, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '📋 Jahres-Aufgabe: ${checklist.title}',
              style: const TextStyle(
                  color: AppColors.vacation,
                  fontWeight: FontWeight.w600,
                  fontSize: 13),
            ),
          ),
          TextButton(
            onPressed: () async {
              // Todo aus Vorlage erstellen
              final todo = Todo(
                id: _uuid.v4(),
                title: checklist.title,
                description: checklist.template,
                estimatedMinutes: 30,
                createdAt: DateTime.now(),
              );
              await LocalService.saveTodo(todo);
              // lastTriggeredYear aktualisieren
              final updated = checklist.copyWith(
                  lastTriggeredYear: DateTime.now().year);
              await LocalService.saveYearlyChecklist(updated);
              setState(() {
                _pendingChecklists.remove(checklist);
                _initStreams();
              });
            },
            child: const Text('Todo erstellen',
                style: TextStyle(color: AppColors.vacation, fontSize: 12)),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 16, color: AppColors.textSecondary),
            onPressed: () =>
                setState(() => _pendingChecklists.remove(checklist)),
          ),
        ],
      ),
    );
  }

  Widget _buildTodoPool() {
    return StreamBuilder<List<Todo>>(
      stream: _unscheduledStream,
      builder: (ctx, snap) {
        final alle = snap.data ?? [];
        // Gefiltert wird nur, was die Leiste zeigt. Alles andere in der
        // Wochenansicht arbeitet weiter mit allen offenen To-dos.
        _unscheduled = _poolListe == null
            ? alle
            : alle
                .where(
                    (t) => ListenService.echteListe(t.listeId) == _poolListe)
                .toList();
        if (alle.isEmpty) {
          return Container(
            height: 52,
            color: AppColors.surface,
            alignment: Alignment.center,
            child: const Text('Keine offenen Todos – tippe + um neue anzulegen',
                style: TextStyle(color: AppColors.textDisabled, fontSize: 12)),
          );
        }
        return GestureDetector(
          key: const ValueKey('todo_pool'),
          // Ein Wisch nach oben holt das grosse Blatt. Waagerecht scrollt
          // die Kachelreihe weiter — die beiden kommen sich nicht ins
          // Gehege.
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < -120) _blattOeffnen();
          },
          // Die Leiste des Handys aussparen: eine bottomNavigationBar sitzt
          // am unteren Rand, und darueber liegt bei Tastennavigation die
          // Leiste. Von den 72 Punkten blieben so keine 25 — die
          // Kachelreihe steckte dahinter. Die Farbe liegt aussen, sonst
          // sieht man unter der Leiste den Kalender durchscheinen.
          child: Container(
            color: AppColors.surface,
            child: SafeArea(
              top: false,
              child: SizedBox(
                height: 72,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _poolKopf(alle.length),
                    Expanded(
                      child: _inDerHand != null
                          ? _handLeiste()
                          : _unscheduled.isEmpty
                              ? Align(
                                  alignment: Alignment.centerLeft,
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.only(left: 10),
                                    child: Text(
                                        'In „'
                                        '${ListenService.nameOf(_poolListe)}'
                                        '" ist nichts offen',
                                        style: const TextStyle(
                                            color: AppColors.textDisabled,
                                            fontSize: 12)),
                                  ),
                                )
                              : _poolChips(),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// Nimmt ein To-do in die Hand — oder legt es zurueck, wenn es schon
  /// drin liegt.
  void _inDieHand(Todo todo) {
    setState(() => _inDerHand = _inDerHand?.id == todo.id ? null : todo);
  }

  /// Setzt das To-do aus der Hand an der angetippten Stelle ab.
  Future<void> _ausDerHand(DateTime tag, int stunde, int minute) async {
    final todo = _inDerHand;
    if (todo == null) return;
    setState(() => _inDerHand = null);
    await _onTodoDrop(todo, tag, stunde, minute);
  }

  /// Das grosse Blatt mit allen offenen To-dos.
  Future<void> _blattOeffnen() async {
    final gewaehlt = await TodoBlatt.zeigen(context, _unscheduled);
    if (gewaehlt == null || !mounted) return;
    setState(() => _inDerHand = gewaehlt);
  }

  /// Die Zeile, solange ein To-do in der Hand liegt.
  ///
  /// Sie tritt an die Stelle der Kacheln: gewaehlt ist gewaehlt, und der
  /// Platz dafuer wird hier gebraucht.
  Widget _handLeiste() {
    final todo = _inDerHand!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 2, 4, 4),
      child: Row(
        children: [
          Expanded(
            // Der Name fuehrt zum Status-Dialog: anhalten, abhaken und so
            // weiter sind damit nicht verloren, nur einen Tipp weiter.
            // Eigener Aufbau statt _TodoChip: der misst sich nach seinem
            // Inhalt, und ein langer Titel lief hier ueber den Rand.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _onTodoTap(todo),
              child: Row(
                children: [
                  const Icon(Icons.pan_tool_alt_outlined,
                      size: 16, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(todo.title,
                            style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 13,
                                fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                        Text('${todo.estimatedMinutes} min',
                            style: const TextStyle(
                                color: AppColors.textDisabled,
                                fontSize: 10)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          TextButton(
            style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap),
            onPressed: _freienPlatzSuchen,
            child: const Text('Freier Platz',
                style: TextStyle(color: AppColors.primary, fontSize: 12)),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _inDerHand = null),
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.close, size: 18,
                  color: AppColors.textDisabled),
            ),
          ),
        ],
      ),
    );
  }

  /// Sucht den naechsten Platz, der zur Dauer passt, und legt das To-do
  /// aus der Hand dorthin.
  ///
  /// Dieselbe Suche, die liegengebliebene To-dos nachholt: sie laesst
  /// Termine frei, achtet auf An- und Abfahrt und auf die erlaubten
  /// Wochentage, und sie schaut bis zu 30 Tage voraus.
  Future<void> _freienPlatzSuchen() async {
    final todo = _inDerHand;
    if (todo == null) return;
    final jetzt = DateTime.now();
    final heute = DateTime(jetzt.year, jetzt.month, jetzt.day);
    final slot = await _findNextValidSlot(
        todo,
        heute,
        Nachholen.fruehestens(jetzt.hour * 60 + jetzt.minute),
        await _holeVorrat());
    if (!mounted) return;
    if (slot == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(
            content: Text('In den naechsten 30 Tagen ist kein Platz frei, '
                'der lang genug ist.')));
      return;
    }
    final (tag, minute) = slot;
    final start = minute + todo.travelMinutesBefore;
    await _ausDerHand(tag, (start ~/ 60).clamp(0, 23), start % 60);
    if (!mounted) return;
    // Mitspringen: sonst landet es in einer Woche, die man nicht sieht,
    // und es sieht aus, als waere nichts passiert.
    setState(() {
      _selectedDay = tag;
      _weekStart = _getWeekStart(tag);
      _month = DateTime(tag.year, tag.month, 1);
      _initStreams();
    });
    final wann = tag.add(Duration(minutes: start));
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text('${todo.title} \u2014 ${_fmt(wann)}')));
  }

  /// Die Reihe Todo-Chips in der Leiste. Eigene Methode, damit der leere
  /// Fall daneben stehen kann, ohne die Reihe zu verschachteln.
  Widget _poolChips() {
    // Mehr als acht hiesse seitwaerts suchen. Der Rest steht hinter der
    // letzten Kachel im Blatt — untereinander und mit Suche.
    final zeigt = _unscheduled.length > _maxKacheln
        ? _unscheduled.take(_maxKacheln).toList()
        : _unscheduled;
    final rest = _unscheduled.length - zeigt.length;
    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      itemCount: zeigt.length + (rest > 0 ? 1 : 0),
      separatorBuilder: (context, index) => const SizedBox(width: 6),
      itemBuilder: (ctx, i) {
        if (i == zeigt.length) return _mehrKachel(rest);
        final todo = zeigt[i];
        return LongPressDraggable<Todo>(
          data: todo,
          // Ohne diese beiden blieb das feine Raster nach einem
          // abgebrochenen Zug stehen: der naechste Zug fing bei
          // 1 Minute an und liess sich nicht mehr heranzoomen.
          onDragStarted: SnapState.begin,
          onDragEnd: (_) => SnapState.stop(),
          feedback: Material(
            color: Colors.transparent,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black26,
                      blurRadius: 6,
                      offset: const Offset(0, 3))
                ],
              ),
              child: Text(todo.title,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12,
                      fontWeight: FontWeight.w600)),
            ),
          ),
          childWhenDragging: Opacity(
            opacity: 0.3,
            child: _TodoChip(todo: todo),
          ),
          child: GestureDetector(
            // Antippen nimmt es in die Hand. Der Status-Dialog haengt
            // danach am Namen in der Handleiste: die Leiste ist zum
            // Einplanen da, und das war bisher nur mit Ziehen zu haben.
            onTap: () => _inDieHand(todo),
            child: _TodoChip(
              todo: todo,
              onToggleDone: () => _toggleTodoDone(todo),
            ),
          ),
        );
      },
    );
  }

  /// Die letzte Kachel: wie viele nicht mehr hineinpassen, und der Weg
  /// ins grosse Blatt.
  Widget _mehrKachel(int rest) {
    return GestureDetector(
      onTap: _blattOeffnen,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: AppColors.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.unfold_more, size: 16,
                color: AppColors.primary),
            const SizedBox(width: 4),
            Text('+$rest',
                style: const TextStyle(
                    color: AppColors.primary,
                    fontSize: 12,
                    fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    );
  }

  /// Die Kopfzeile der Todo-Leiste: Hinweis, und — sobald es mehr als eine
  /// Liste gibt — der Filter auf eine davon.
  ///
  /// Wer nie eine zweite Liste anlegt, sieht hier nichts Neues.
  Widget _poolKopf(int gesamt) {
    final mehrere = ListenService.alle.length > 1;
    final inDerHand = _inDerHand != null;
    return SizedBox(
      height: 20,
      child: Padding(
        padding: const EdgeInsets.only(left: 10, right: 4, top: 4),
        child: Row(
          children: [
            Expanded(
              child: Text(
                  inDerHand
                      ? 'WOHIN? TIPPE IN DEN KALENDER'
                      : mehrere
                          ? 'TODOS – antippen, dann in den Kalender'
                          : 'TODOS – Haken erledigt, antippen zum Einplanen',
                  style: TextStyle(
                      color: inDerHand
                          ? AppColors.primary
                          : AppColors.textDisabled,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis),
            ),
            if (!inDerHand && mehrere) _poolFilter(gesamt),
          ],
        ),
      ),
    );
  }

  Widget _poolFilter(int gesamt) {
    final name = _poolListe == null
        ? 'Alle Listen'
        : ListenService.nameOf(_poolListe);
    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      tooltip: 'Nach Liste filtern',
      color: AppColors.card,
      position: PopupMenuPosition.over,
      onSelected: (wahl) => setState(
          () => _poolListe = wahl == _alleListen ? null : wahl),
      itemBuilder: (_) => [
        PopupMenuItem(
          value: _alleListen,
          child: Text('Alle Listen ($gesamt)'),
        ),
        for (final l in ListenService.alle)
          PopupMenuItem(
            value: l.id,
            child: Row(
              children: [
                Icon(Icons.circle, size: 10, color: Color(l.farbe)),
                const SizedBox(width: 8),
                Text(l.imOrdner ? '${l.ordner} · ${l.name}' : l.name),
              ],
            ),
          ),
      ],
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_poolListe != null) ...[
            Icon(Icons.circle,
                size: 8, color: Color(ListenService.farbeOf(_poolListe))),
            const SizedBox(width: 4),
          ],
          Text(name,
              style: TextStyle(
                  color: _poolListe == null
                      ? AppColors.textDisabled
                      : AppColors.textSecondary,
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.5)),
          const Icon(Icons.arrow_drop_down,
              size: 14, color: AppColors.textDisabled),
        ],
      ),
    );
  }

  Widget _buildAllDayRow({required List<DateTime> days}) {
    // Collect unique events and compute column spans
    final seenIds = <String>{};
    final spans = <_AllDaySpan>[];
    for (int i = 0; i < days.length; i++) {
      for (final e in _allDayEventsForDay(days[i])) {
        if (!seenIds.add(e.id)) continue;
        final eStart = DateTime(e.startTime.year, e.startTime.month, e.startTime.day);
        var eEnd = DateTime(e.endTime.year, e.endTime.month, e.endTime.day);
        if (!eEnd.isAfter(eStart)) eEnd = eStart.add(const Duration(days: 1));
        int first = days.length, last = -1;
        for (int j = 0; j < days.length; j++) {
          final d = DateTime(days[j].year, days[j].month, days[j].day);
          if (!d.isBefore(eStart) && d.isBefore(eEnd)) {
            if (j < first) first = j;
            if (j > last) last = j;
          }
        }
        if (first <= last) spans.add(_AllDaySpan(event: e, startCol: first, endCol: last));
      }
    }
    if (spans.isEmpty) return const SizedBox.shrink();

    // Assign lanes (rows) to avoid horizontal overlap
    final lanes = <List<_AllDaySpan>>[];
    for (final span in spans) {
      int lane = 0;
      while (true) {
        if (lane >= lanes.length) { lanes.add([span]); break; }
        final clash = lanes[lane].any(
            (s) => s.startCol <= span.endCol && span.startCol <= s.endCol);
        if (!clash) { lanes[lane].add(span); break; }
        lane++;
      }
    }

    const double rowH = 20.0;
    const double rowGap = 2.0;
    final totalH = rowGap + lanes.length * (rowH + rowGap);

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        border: Border(bottom: BorderSide(color: AppColors.divider, width: 0.5)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 46,
            child: Padding(
              padding: const EdgeInsets.only(top: 4, right: 2),
              child: Text('ganzt.',
                  style: const TextStyle(fontSize: 9, color: AppColors.textSecondary),
                  textAlign: TextAlign.right),
            ),
          ),
          Expanded(
            child: LayoutBuilder(builder: (ctx, constraints) {
              final colW = constraints.maxWidth / days.length;
              return SizedBox(
                height: totalH,
                child: Stack(
                  children: [
                    for (int laneIdx = 0; laneIdx < lanes.length; laneIdx++)
                      for (final span in lanes[laneIdx])
                        Positioned(
                          left: span.startCol * colW + 1,
                          top: rowGap + laneIdx * (rowH + rowGap),
                          width: (span.endCol - span.startCol + 1) * colW - 2,
                          height: rowH,
                          child: GestureDetector(
                            onTap: () => _onEventTap(span.event),
                            child: Container(
                              decoration: BoxDecoration(
                                color: (span.event.calendarColor != null
                                        ? Color(span.event.calendarColor!)
                                        : AppColors.forCategory(
                                            span.event.category))
                                    .withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 4),
                              alignment: Alignment.centerLeft,
                              child: Text(
                                span.event.title,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w500),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildWeekView() {
    return StreamBuilder<List<CalendarEvent>>(
      stream: _eventsStream,
      builder: (ctx, evSnap) {
        _events = evSnap.data ?? [];
        return StreamBuilder<List<Todo>>(
          stream: _todosStream,
          builder: (ctx, todoSnap) {
            // Aufgeloest, nicht roh: erst hier steht die gerechnete
            // Fahrzeit im To-do. Daran haengt alles Weitere — der Block,
            // das Ziehen, die Einplanung.
            _todos = TravelService.resolveTodos(todoSnap.data ?? const []);
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            final todayTodos = _todos.where((t) =>
                t.scheduledDate != null &&
                t.scheduledDate!.year == today.year &&
                t.scheduledDate!.month == today.month &&
                t.scheduledDate!.day == today.day).toList();
            // Nur wenn heute ueberhaupt im sichtbaren Zeitraum liegt:
            // sonst waere `todayTodos` leer, blosz weil man eine Woche
            // weitergeblaettert hat — und das Widget stuende leer da.
            if (!today.isBefore(_visibleStart) &&
                today.isBefore(_visibleEnd)) {
              WidgetService.update(todayTodos: todayTodos);
            }
            return Column(
              children: [
                // Fixer Header
                Row(
                  children: [
                    const SizedBox(width: 46),
                    ...List.generate(7, (i) {
                      final day = _weekStart.add(Duration(days: i));
                      final isToday = _isSameDay(day, DateTime.now());
                      return Expanded(
                        child: _DayHeaderWidget(
                          day: day,
                          isToday: isToday,
                        ),
                      );
                    }),
                  ],
                ),
                // Ganztägige Events
                _buildAllDayRow(
                  days: List.generate(7, (i) => _weekStart.add(Duration(days: i))),
                ),
                // Scrollbarer Zeitbereich
                Expanded(
                  child: SingleChildScrollView(
                    key: _zeitfeldKey,
                    controller: _scrollController,
                    physics: _isCtrlPressed ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
                    child: Listener(
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent) {
                          final isCtrl = HardwareKeyboard.instance.logicalKeysPressed.any((k) =>
                              k == LogicalKeyboardKey.controlLeft ||
                              k == LogicalKeyboardKey.controlRight);
                          if (isCtrl) {
                            GestureBinding.instance.pointerSignalResolver.register(event, (e) {
                              if (e is PointerScrollEvent) _onCtrlScroll(e.scrollDelta.dy);
                            });
                          }
                        }
                      },
                      child: Column(
                        children: [
                          const SizedBox(height: 16),
                          SizedBox(
                            height: (_endHour - _startHour) * _hourHeight,
                            child: Stack(
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _TimeAxis(
                                      startHour: _startHour,
                                      endHour: _endHour,
                                      hourHeight: _hourHeight,
                                    ),
                                    ...List.generate(7, (i) {
                                      final day = _weekStart.add(Duration(days: i));
                                      return Expanded(
                                        child: WeekDayColumn(
                                          day: day,
                                          events: _eventsForDay(day),
                                          todos: _todosForDay(day),
                                          isToday: _isSameDay(day, DateTime.now()),
                                          hourHeight: _hourHeight,
                                          startHour: _startHour,
                                          endHour: _endHour,
                                          showHeader: false,
                                          onTodoDrop: _onTodoDrop,
                                          onEventDrop: _onEventDrop,
                                          onEventTap: _onEventTap,
                                          onTodoTap: _onTodoTap,
                                          onTodoToggleDone: _toggleTodoDone,
                                          onTodoDroppedOnEvent: _onTodoDroppedOnEvent,
                                          tippModus: _inDerHand != null,
                                          onLeerTipp: _ausDerHand,
                                          onEventZiehen: _onEventZiehen,
                                          onTodoZiehen: _onTodoZiehen,
                                          onNeuerTermin: _neuerTerminBei,
                                          sonne: _sonne(day),
                                          wochenStart: _weekStart,
                                          tageSichtbar: 7,
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                                _NowLine(
                                  startHour: _startHour,
                                  hourHeight: _hourHeight,
                                  timeAxisWidth: 46,
                                  weekStart: _weekStart,
                                  dayCount: 7,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDayView() {
    return StreamBuilder<List<CalendarEvent>>(
      stream: _eventsStream,
      builder: (ctx, evSnap) {
        _events = evSnap.data ?? [];
        return StreamBuilder<List<Todo>>(
          stream: _todosStream,
          builder: (ctx, todoSnap) {
            // Aufgeloest, nicht roh: erst hier steht die gerechnete
            // Fahrzeit im To-do. Daran haengt alles Weitere — der Block,
            // das Ziehen, die Einplanung.
            _todos = TravelService.resolveTodos(todoSnap.data ?? const []);
            final now = DateTime.now();
            final today = DateTime(now.year, now.month, now.day);
            final todayTodos = _todos.where((t) =>
                t.scheduledDate != null &&
                t.scheduledDate!.year == today.year &&
                t.scheduledDate!.month == today.month &&
                t.scheduledDate!.day == today.day).toList();
            // Nur wenn heute ueberhaupt im sichtbaren Zeitraum liegt:
            // sonst waere `todayTodos` leer, blosz weil man eine Woche
            // weitergeblaettert hat — und das Widget stuende leer da.
            if (!today.isBefore(_visibleStart) &&
                today.isBefore(_visibleEnd)) {
              WidgetService.update(todayTodos: todayTodos);
            }
            return Column(
              children: [
                // Fixer Header
                Row(
                  children: [
                    const SizedBox(width: 46),
                    Expanded(
                      child: _DayHeaderWidget(
                        day: _selectedDay,
                        isToday: _isSameDay(_selectedDay, DateTime.now()),
                      ),
                    ),
                  ],
                ),
                // Ganztägige Events
                _buildAllDayRow(days: [_selectedDay]),
                // Scrollbarer Zeitbereich
                Expanded(
                  child: SingleChildScrollView(
                    key: _zeitfeldKey,
                    controller: _scrollController,
                    physics: _isCtrlPressed ? const NeverScrollableScrollPhysics() : const ClampingScrollPhysics(),
                    child: Listener(
                      onPointerSignal: (event) {
                        if (event is PointerScrollEvent) {
                          final isCtrl = HardwareKeyboard.instance.logicalKeysPressed.any((k) =>
                              k == LogicalKeyboardKey.controlLeft ||
                              k == LogicalKeyboardKey.controlRight);
                          if (isCtrl) {
                            GestureBinding.instance.pointerSignalResolver.register(event, (e) {
                              if (e is PointerScrollEvent) _onCtrlScroll(e.scrollDelta.dy);
                            });
                          }
                        }
                      },
                      child: Column(
                        children: [
                          const SizedBox(height: 16),
                          SizedBox(
                            height: (_endHour - _startHour) * _hourHeight,
                            child: Stack(
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _TimeAxis(
                                      startHour: _startHour,
                                      endHour: _endHour,
                                      hourHeight: _hourHeight,
                                    ),
                                    Expanded(
                                      child: WeekDayColumn(
                                        day: _selectedDay,
                                        events: _eventsForDay(_selectedDay),
                                        todos: _todosForDay(_selectedDay),
                                        isToday: _isSameDay(_selectedDay, DateTime.now()),
                                        hourHeight: _hourHeight,
                                        startHour: _startHour,
                                        endHour: _endHour,
                                        showHeader: false,
                                        onTodoDrop: _onTodoDrop,
                                        onEventDrop: _onEventDrop,
                                        onEventTap: _onEventTap,
                                        onTodoTap: _onTodoTap,
                                        onTodoToggleDone: _toggleTodoDone,
                                        onTodoDroppedOnEvent: _onTodoDroppedOnEvent,
                                        tippModus: _inDerHand != null,
                                        onLeerTipp: _ausDerHand,
                                        onEventZiehen: _onEventZiehen,
                                        onTodoZiehen: _onTodoZiehen,
                                        onNeuerTermin: _neuerTerminBei,
                                        sonne: _sonne(_selectedDay),
                                      ),
                                    ),
                                  ],
                                ),
                                _NowLine(
                                  startHour: _startHour,
                                  hourHeight: _hourHeight,
                                  timeAxisWidth: 46,
                                  weekStart: _selectedDay,
                                  dayCount: 1,
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 16),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  bool _isSameDay(DateTime a, DateTime b) =>
      a.year == b.year && a.month == b.month && a.day == b.day;

  String _fmt(DateTime dt) =>
      '${dt.day.toString().padLeft(2, '0')}.${dt.month.toString().padLeft(2, '0')} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  Future<void> _loadTodoDropSettings() async {
    final sources = await IcsService.getSources();
    final outlook = await IcsService.getOutlookAllowTodoDrop();
    if (mounted) setState(() { _icsSources = sources; _outlookAllowTodoDrop = outlook; });
  }

  /// Darf hier ein To-do hinein?
  ///
  /// Den Ausschlag gibt der Termin selbst, dann seine Serie, und erst zuletzt
  /// der Kalender ([_kalenderErlaubt]). Frueher entschied allein der
  /// Kalender — wer ein To-do neben einen einzelnen Termin legen wollte,
  /// musste die Schranke fuer alle seine Termine aufmachen.
  bool _todoDropAllowed(CalendarEvent event) =>
      TodoFreigabe.darfHinein(event, kalender: _kalenderErlaubt(event));

  /// Was der Kalender des Termins sagt — die unterste Ebene der Kette.
  bool _kalenderErlaubt(CalendarEvent event) {
    if (event.source == 'app') return true;
    if (event.source == 'outlook') return _outlookAllowTodoDrop;
    if (event.source == 'ics' && event.icsSourceId != null) {
      final src = _icsSources.where((s) => s.id == event.icsSourceId).firstOrNull;
      return src?.allowTodoDrop ?? false;
    }
    return false;
  }

  /// Wie der Kalender eines importierten Termins heisst.
  String _kalenderName(CalendarEvent event) {
    final match = _icsSources.where((s) => s.id == event.icsSourceId).toList();
    if (match.isNotEmpty) {
      final name = match.first.name.trim();
      // Ein Abonnement ohne Namen hiess bisher gar nichts. quellenName
      // macht daraus wenigstens die Adresse oder „Handy-Kalender".
      return name.isEmpty ? IcsService.quellenName(match.first) : name;
    }
    if (event.source == 'outlook') return 'Outlook';
    return 'Importierter Kalender';
  }

  /// Die Beschreibung, so dass ein Mensch sie lesen kann.
  ///
  /// Exchange schickt sie als ganze HTML-Seite. Im Tipp-Fenster stand dann
  /// `<html><head><meta http-equiv=…` statt dessen, was drinsteht.
  String _beschreibung(CalendarEvent event) =>
      Beschreibung.lesbar(event.description);

  /// Welcher Kalender diesen Termin macht: Punkt in seiner Farbe, Name.
  ///
  /// Die Farbe allein reichte nicht. Im Block steht sie blass im
  /// Hintergrund, und bei einem Kalender nur zur Kenntnis noch blasser —
  /// welcher Kalender den Termin schickt, war daran nicht zu erkennen.
  Widget _kalenderZeile(CalendarEvent event) {
    final farbe = event.calendarColor != null
        ? Color(event.calendarColor!)
        : AppColors.primary;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: farbe, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              _kalenderName(event),
              style: const TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DaylightService.sonneAn.removeListener(_sonneGeaendert);
    _nowTimer?.cancel();
    SnapState.snapNotifier.removeListener(_onSnapChanged);
    SnapState.isDraggingNotifier.removeListener(_onSnapChanged);
    SnapState.zugLaeuft.removeListener(_zugGeaendert);
    _randzug.halt();
    TravelService.revision.removeListener(_onTravelChanged);
    TodoFreigabe.revision.removeListener(_onTravelChanged);
    IcsService.revision.removeListener(_icsPufferNeu);
    CategoryService.revision.removeListener(_onTravelChanged);
    Fahrtplaner.revision.removeListener(_onTravelChanged);
    HardwareKeyboard.instance.removeHandler(_onKey);
    _scrollController.dispose();
    super.dispose();
  }

  // ── Constraint-Helpers ─────────────────────────────────────────────────────

  Future<void> _loadBlockingCats() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _blockingAllDayCats =
          prefs.getStringList('blocking_allday_cats') ?? ['vacation'];
    });
  }

  Future<void> _onTodoDroppedOnEvent(Todo todo, CalendarEvent event) async {
    if (event.isAllDay) return;

    final evStart = event.startTime.hour * 60 + event.startTime.minute;
    final evEnd = event.endTime.hour * 60 + event.endTime.minute;
    final total = todo.travelMinutesBefore + todo.estimatedMinutes + todo.travelMinutesAfter;

    if (evEnd - evStart < total) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Todo passt zeitlich nicht in diesen Termin.'),
      ));
      return;
    }

    final newStart = evStart + todo.travelMinutesBefore;
    final updated = todo.copyWith(
      scheduledDate: event.startTime,
      scheduledStartHour: newStart ~/ 60,
      scheduledStartMinute: newStart % 60,
      contextMode: TodoContextMode.opportunistic,
      requiredCategory: event.category,
      // Auf den Dienstplan gezogen heisst: in **diesem** Kalender. Ohne das
      // wuerde ein gleich kategorisierter Termin aus einem anderen Kalender
      // auch zaehlen.
      requiredCalendarId: TravelService.calendarIdOf(event),
    );
    await LocalService.saveTodo(updated);
  }

  /// Die Termine fuer einen Planungsdurchgang — **nicht** nur die sichtbare
  /// Woche.
  ///
  /// `_events` und `_icsEvents` halten, was die Ansicht zeigt. Die Suche
  /// nach einem Platz geht bis zu 30 Tage voraus und sah dahinter nur leere
  /// Tage: der naechste Dienst galt als nicht vorhanden. Darum hier aus der
  /// Datenbank und aus dem Abo-Puffer, einmal je Durchgang.
  Future<Planungsvorrat> _holeVorrat() async {
    final bestand = _vorrat;
    if (bestand != null) return bestand;
    final lokal = await LocalService.getAllEvents();
    final abos = await IcsService.gepufferteEvents();
    final gesehen = <String>{};
    final alle = [...lokal, ...abos]
        .where((e) => !_overriddenIcsIds.contains(e.id))
        .where((e) => gesehen.add(e.id))
        .toList();
    return _vorrat = Planungsvorrat.aus(TravelService.resolveAll(alle));
  }

  /// Die Termine eines Tages aus der **angezeigten** Woche, die Zeit
  /// belegen. Fuer die Planung gibt es den [Planungsvorrat].
  List<CalendarEvent> _timedEventsOnDay(DateTime day) {
    final icsFiltered = _icsEvents.where((e) => !_overriddenIcsIds.contains(e.id));
    final seen = <String>{};
    return TravelService.resolveAll([..._events, ...icsFiltered]
        .where((e) => seen.add(e.id))
        // Hiermit sucht die App freie Zeit. Ein Termin nur zur Kenntnis
        // belegt keine — sonst waere der Tag eines anderen Menschen auf
        // einmal der eigene.
        .where((e) => !e.infoOnly)
        .where((e) =>
            !e.isAllDay &&
            e.startTime.year == day.year &&
            e.startTime.month == day.month &&
            e.startTime.day == day.day))
      ..sort((a, b) => a.startTime.compareTo(b.startTime));
  }

  /// Gibt (day, minuteOfDay) des nächsten gültigen Slots zurück.
  /// Gibt null zurück wenn kein Slot in 30 Tagen gefunden.
  Future<(DateTime, int)?> _findNextValidSlot(
      Todo todo, DateTime fromDay, int fromMinute,
      Planungsvorrat vorrat) async {
    DateTime day = fromDay;
    int startMinute = fromMinute;
    final total =
        todo.travelMinutesBefore + todo.estimatedMinutes + todo.travelMinutesAfter;

    for (int attempt = 0; attempt < 30; attempt++) {
      // Wochentag-Filter
      if (todo.allowedWeekdays != null &&
          todo.allowedWeekdays!.isNotEmpty &&
          !todo.allowedWeekdays!.contains(day.weekday)) {
        day = day.add(const Duration(days: 1));
        startMinute = 0;
        continue;
      }

      // Ganztags-Block
      if (vorrat.ganztagsGesperrt(day, _blockingAllDayCats)) {
        day = day.add(const Duration(days: 1));
        startMinute = 0;
        continue;
      }

      // Zeitfenster bestimmen
      int winStart =
          todo.dueWindowStartHour != null ? todo.dueWindowStartHour! * 60 : 0;
      int winEnd = todo.dueWindowEndHour != null
          ? todo.dueWindowEndHour! * 60
          : 24 * 60;

      if (todo.daylightMode == DaylightMode.gps ||
          todo.daylightMode == DaylightMode.manual) {
        final (rise, set) = DaylightService.getDaylightWindowSync(day);
        winStart = math.max(winStart, rise);
        winEnd = math.min(winEnd, set);
      }

      if (startMinute < winStart) startMinute = winStart;

      // Kontext-Modus
      if (Terminbindung.giltFuer(todo.contextMode)) {
        if (!Terminbindung.gebunden(todo)) {
          day = day.add(const Duration(days: 1));
          startMinute = 0;
          continue;
        }
        final matchEvents =
            Terminbindung.gastgeber(vorrat.amTag(day, mitNurInfo: true), todo);

        for (final ev in matchEvents) {
          final evStart = ev.startTime.hour * 60 + ev.startTime.minute;
          final evEnd = ev.endTime.hour * 60 + ev.endTime.minute;
          final pos =
              math.max(startMinute, math.max(winStart, evStart));
          if (pos + total <= math.min(winEnd, evEnd)) {
            return (day, pos);
          }
        }
        day = day.add(const Duration(days: 1));
        startMinute = 0;
        continue;
      }

      if (todo.contextMode == TodoContextMode.freeTime) {
        final dayEvents = vorrat.amTag(day);
        int pos = startMinute;
        bool found = false;
        for (int tries = 0; tries < 200; tries++) {
          if (pos + total > winEnd) break;
          final blocker = dayEvents.cast<CalendarEvent?>().firstWhere(
            (e) {
              final (es, ee) = _eventBlock(e!);
              return pos < ee && pos + total > es;
            },
            orElse: () => null,
          );
          if (blocker == null) {
            found = true;
            break;
          }
          final (_, newPos) = _eventBlock(blocker);
          pos = newPos > pos ? newPos : pos + 1;
        }
        if (found) return (day, pos);
        day = day.add(const Duration(days: 1));
        startMinute = winStart;
        continue;
      }

      // anyTime: direkt platzieren wenn Fenster passt
      if (startMinute + total <= winEnd) {
        return (day, startMinute);
      }
      day = day.add(const Duration(days: 1));
      startMinute = winStart;
    }
    return null;
  }

  // ── Auto-Shift ─────────────────────────────────────────────────────────────

  /// Die belegten Abschnitte von heute — auch wenn die Ansicht woanders steht.
  ///
  /// `_events` und `_icsEvents` halten nur den **sichtbaren** Zeitraum.
  /// Blaettert man eine Woche weiter, waeren die heutigen Termine weg, und
  /// der Shift legte das naechste To-do mitten in den Dienst. Darum merkt
  /// sich die Ansicht den letzten Stand von heute und nimmt ihn, solange sie
  /// keinen besseren hat.
  List<Zeitblock> _belegteZeitenHeute(DateTime today) {
    final sichtbar =
        !today.isBefore(_visibleStart) && today.isBefore(_visibleEnd);
    if (sichtbar) {
      _belegtHeute = (today, Nachholen.belegteZeiten(_timedEventsOnDay(today)));
    }
    final gemerkt = _belegtHeute;
    return (gemerkt != null && gemerkt.$1 == today) ? gemerkt.$2 : const [];
  }

  /// Holt offene To-dos aus vergangenen Tagen auf heute — und zwar auf
  /// **jetzt**.
  ///
  /// Ohne das bleiben sie liegen, wo sie waren: der Auto-Shift unten sieht nur
  /// den heutigen Tag an, und um Mitternacht ist ein unerledigtes To-do nicht
  /// mehr "heute". Gerade das, was man liegen laesst, verschwaende damit nach
  /// hinten aus dem Blick.
  ///
  /// **Die alte Uhrzeit kommt nicht mit.** Dass etwas gestern um neun dran
  /// war, sagt nichts darueber, was heute um neun los ist — lag da ein Termin,
  /// deckte das nachgeholte To-do ihn zu, und weil es noch in der Zukunft lag,
  /// fasste der Shift es auch nicht mehr an. [Nachholen.plan] reiht sie
  /// stattdessen ab der Jetzt-Linie auf und laesst die echten Termine frei.
  ///
  /// Laeuft einmal beim Oeffnen und danach einmal je Tageswechsel — oefter
  /// waere es eine Abfrage ohne Ergebnis.
  Future<void> _carryOverOpenTodos(
      DateTime today, List<Zeitblock> belegt) async {
    if (_carriedOverFor == today) return;
    _carriedOverFor = today; // vor dem await: der Timer ruft jede Minute
    final stale = await LocalService.getOpenTodosBefore(today);
    if (stale.isEmpty) return;

    final jetzt = DateTime.now();
    final plaetze = Nachholen.plan(
      todos: stale,
      belegt: belegt,
      jetztMinute: jetzt.hour * 60 + jetzt.minute,
    );
    final nachId = {for (final t in stale) t.id: t};
    for (final platz in plaetze) {
      await LocalService.saveTodo(nachId[platz.id]!.copyWith(
        scheduledDate: today,
        scheduledStartHour: platz.stunde,
        scheduledStartMinute: platz.minute,
      ));
    }

    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(stale.length == 1
            ? 'Ein liegengebliebenes To-do auf jetzt geholt.'
            : '${stale.length} liegengebliebene To-dos auf jetzt geholt.'),
      ));
    });
  }

  /// Gibt gebundenen To-dos **ohne Zeit** ihren ersten Platz und meldet,
  /// wie viele es waren.
  ///
  /// Was nur in einem Termin erledigt werden kann, soll nicht in der Leiste
  /// unten liegen bleiben, bis man es von Hand hinzieht: der naechste
  /// passende Termin steht ja fest. To-dos ohne Bindung bleiben liegen —
  /// wann die drankommen, entscheidet man selbst.
  Future<int> _planeGebundeneOhneZeit(
      DateTime today, int nowMinutes, Set<String> ohnePlatz) async {
    final offen = await LocalService.getOpenTodosOhneZeit();
    var gelegt = 0;
    for (final todo in offen) {
      if (!Terminbindung.brauchtErstenPlatz(todo)) continue;
      // Einmal erfolglos gesucht reicht: sonst rechnet jede Minute dieselbe
      // Suche ueber 30 Tage, und die Meldung kaeme im Takt wieder.
      if (_noSlotTodos.contains(todo.id)) continue;
      final slot = await _findNextValidSlot(
          todo, today, Nachholen.fruehestens(nowMinutes), await _holeVorrat());
      if (slot == null) {
        ohnePlatz.add(todo.id);
        continue;
      }
      final (tag, minute) = slot;
      final start = minute + todo.travelMinutesBefore;
      await LocalService.saveTodo(todo.copyWith(
        scheduledDate: tag,
        scheduledStartHour: (start ~/ 60).clamp(0, 23),
        scheduledStartMinute: start % 60,
      ));
      gelegt++;
    }
    return gelegt;
  }

  /// Ein gebundenes To-do folgt seinem Termin.
  ///
  /// Wird der Dienst verschoben — von Hand oder weil das Abonnement einen
  /// neuen Plan liefert —, stand das To-do bisher weiter an der alten Stelle
  /// und wartete darauf, ueberfaellig zu werden. Es gehoert aber in *den
  /// Termin*: hat es keinen Gastgeber mehr, bekommt es sofort den naechsten.
  ///
  /// Gesucht wird ab jetzt, nicht ab dem alten Tag — ruecken die Termine
  /// vor, soll es mit nach vorn, nicht in die Vergangenheit.
  ///
  /// Nicht angefasst wird, was laeuft oder pausiert — daran sitzt gerade
  /// jemand — und was als fest markiert ist; das filtert schon die Abfrage.
  Future<int> _folgeDemTermin(
      DateTime today, int nowMinutes, Set<String> ohnePlatz) async {
    final geplant = (await LocalService.getOpenTodosMitZeitAb(today))
        .where((t) =>
            Terminbindung.brauchtErstenPlatz(t) &&
            t.status == TodoStatus.pending &&
            !_noSlotTodos.contains(t.id))
        .toList();
    if (geplant.isEmpty) return 0;

    final vorrat = await _holeVorrat();
    var gefolgt = 0;
    for (final todo in geplant) {
      final tag = todo.scheduledDate!;
      // Der Vortag muss mit: eine Nachtschicht faengt dort an und steht im
      // Vorrat unter ihrem Anfangstag.
      final infrage = [
        ...vorrat.amTag(addDays(tag, -1), mitNurInfo: true),
        ...vorrat.amTag(tag, mitNurInfo: true),
      ];
      if (Terminbindung.stehtIn(todo, infrage)) continue;

      final slot = await _findNextValidSlot(
          todo, today, Nachholen.fruehestens(nowMinutes), vorrat);
      if (slot == null) {
        ohnePlatz.add(todo.id);
        continue;
      }
      final (slotTag, slotMin) = slot;
      final start = slotMin + todo.travelMinutesBefore;
      await LocalService.saveTodo(todo.copyWith(
        scheduledDate: slotTag,
        scheduledStartHour: (start ~/ 60).clamp(0, 23),
        scheduledStartMinute: start % 60,
      ));
      gefolgt++;
    }
    return gefolgt;
  }

  Future<void> _autoShiftOverdueTodos() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final nowMinutes = now.hour * 60 + now.minute;

    // Einmal gerechnet und von beiden benutzt: holt das Nachholen die To-dos
    // auf andere Zeiten als der Shift gleich darauf, schoebe jeder Durchgang
    // sie aufs Neue hin und her.
    final belegt = _belegteZeitenHeute(today);
    await _carryOverOpenTodos(today, belegt);

    // Termine koennen sich seit dem letzten Durchgang geaendert haben.
    _vorrat = null;
    final newNoSlot = <String>{};
    final neuGelegt = await _planeGebundeneOhneZeit(today, nowMinutes, newNoSlot);
    final gefolgt = await _folgeDemTermin(today, nowMinutes, newNoSlot);

    // Aus der Datenbank, nicht aus _todos: _todos haelt die ANGEZEIGTE Woche.
    // Blaettert man eine Woche weiter, waeren die heutigen To-dos nicht darin
    // und der Shift liefe ins Leere.
    final todayTodos = TravelService.resolveTodos(
            await LocalService.getTodosForDate(today))
        .where((t) =>
            t.scheduledStartHour != null &&
            !t.isFixed &&
            (t.status == TodoStatus.pending ||
                t.status == TodoStatus.started ||
                t.status == TodoStatus.paused))
        .toList()
      ..sort((a, b) {
        final aBlock =
            a.scheduledStartHour! * 60 + (a.scheduledStartMinute ?? 0) - a.travelMinutesBefore;
        final bBlock =
            b.scheduledStartHour! * 60 + (b.scheduledStartMinute ?? 0) - b.travelMinutesBefore;
        return aBlock.compareTo(bBlock);
      });

    int skipEvents(int pos, int totalDuration) =>
        Nachholen.hinterTermine(pos, totalDuration, belegt);

    // Dieselbe Kante wie beim Nachholen: das Nachgerueckte gehoert vor einen,
    // nicht hinter die Jetzt-Linie.
    int runningMin = Nachholen.fruehestens(nowMinutes);
    DateTime runningDate = today;
    bool shifted = false;
    int? prevOriginalBlockEnd;

    for (final todo in todayTodos) {
      final todoMin =
          todo.scheduledStartHour! * 60 + (todo.scheduledStartMinute ?? 0);
      final blockStart = todoMin - todo.travelMinutesBefore;
      final blockEnd =
          todoMin + todo.estimatedMinutes + todo.travelMinutesAfter;

      // Started/paused: Anker, kein Shift
      if (todo.status == TodoStatus.started ||
          todo.status == TodoStatus.paused) {
        int newMin = blockEnd > runningMin ? blockEnd : runningMin;
        while (newMin >= 24 * 60) {
          newMin -= 24 * 60;
          runningDate = runningDate.add(const Duration(days: 1));
        }
        runningMin = newMin;
        shifted = false;
        prevOriginalBlockEnd = blockEnd;
        continue;
      }

      // Pending: shift wenn überfällig oder cascaded
      if (blockStart < nowMinutes ||
          (shifted && blockStart < runningMin)) {
        if (prevOriginalBlockEnd != null && blockStart > prevOriginalBlockEnd) {
          runningMin += blockStart - prevOriginalBlockEnd;
        }

        final hasConstraints = todo.contextMode != TodoContextMode.anyTime ||
            (todo.allowedWeekdays != null && todo.allowedWeekdays!.isNotEmpty) ||
            todo.daylightMode != DaylightMode.none;

        if (hasConstraints) {
          if (_noSlotTodos.contains(todo.id)) {
            prevOriginalBlockEnd = blockEnd;
            continue;
          }
          final slot = await _findNextValidSlot(
              todo, runningDate, runningMin, await _holeVorrat());
          if (slot == null) {
            newNoSlot.add(todo.id);
            prevOriginalBlockEnd = blockEnd;
            continue;
          }
          final (slotDay, slotMin) = slot;
          _noSlotTodos.remove(todo.id);
          final newStart = slotMin + todo.travelMinutesBefore;
          final newHour = (newStart ~/ 60).clamp(0, 23);
          final newMin = newStart % 60;
          final dateChanged = slotDay.year != (todo.scheduledDate?.year ?? 0) ||
              slotDay.month != (todo.scheduledDate?.month ?? 0) ||
              slotDay.day != (todo.scheduledDate?.day ?? 0);
          if (newHour != todo.scheduledStartHour ||
              newMin != (todo.scheduledStartMinute ?? 0) ||
              dateChanged) {
            await LocalService.saveTodo(todo.copyWith(
              scheduledDate: slotDay,
              scheduledStartHour: newHour,
              scheduledStartMinute: newMin,
            ));
            shifted = true;
          }
          runningMin = slotMin +
              todo.travelMinutesBefore +
              todo.estimatedMinutes +
              todo.travelMinutesAfter;
          runningDate = slotDay;
        } else {
          // Standard anyTime-Logik (wie zuvor)
          final totalBlock = todo.travelMinutesBefore +
              todo.estimatedMinutes +
              todo.travelMinutesAfter;
          final winStart = todo.dueWindowStartHour;
          final winEnd = todo.dueWindowEndHour;
          if (winStart != null && runningMin < winStart * 60) {
            runningMin = winStart * 60;
          }
          if (winEnd != null && runningMin + totalBlock > winEnd * 60) {
            runningDate = runningDate.add(const Duration(days: 1));
            runningMin = (winStart ?? 0) * 60;
            shifted = true;
          }
          runningMin = skipEvents(runningMin, totalBlock);
          final newScheduledStart = runningMin + todo.travelMinutesBefore;
          final newHour = (newScheduledStart ~/ 60).clamp(0, 23);
          final newMin = newScheduledStart % 60;
          final dateChanged =
              runningDate.year != (todo.scheduledDate?.year ?? 0) ||
                  runningDate.month != (todo.scheduledDate?.month ?? 0) ||
                  runningDate.day != (todo.scheduledDate?.day ?? 0);
          if (newHour != todo.scheduledStartHour ||
              newMin != (todo.scheduledStartMinute ?? 0) ||
              dateChanged) {
            await LocalService.saveTodo(todo.copyWith(
              scheduledDate: runningDate,
              scheduledStartHour: newHour,
              scheduledStartMinute: newMin,
            ));
            shifted = true;
          }
          runningMin = newScheduledStart +
              todo.estimatedMinutes +
              todo.travelMinutesAfter;
        }
      } else {
        runningMin = blockEnd;
      }
      prevOriginalBlockEnd = blockEnd;
    }

    // Opportunity-Todos: wenn verpasstes Event → nächstes Event suchen
    for (final todo in todayTodos) {
      if (todo.contextMode != TodoContextMode.opportunistic) continue;
      if (todo.status != TodoStatus.pending) continue;
      if (_noSlotTodos.contains(todo.id)) continue;
      final scheduledEnd = todo.scheduledEndTime;
      if (scheduledEnd == null || !scheduledEnd.isBefore(now)) continue;
      // Todo ist überfällig — suche nächstes passendes Event
      final slot = await _findNextValidSlot(
          todo, today, nowMinutes, await _holeVorrat());
      if (slot == null) {
        _noSlotTodos.add(todo.id);
        continue;
      }
      final (slotDay, slotMin) = slot;
      _noSlotTodos.remove(todo.id);
      final newStart = slotMin + todo.travelMinutesBefore;
      await LocalService.saveTodo(todo.copyWith(
        scheduledDate: slotDay,
        scheduledStartHour: newStart ~/ 60,
        scheduledStartMinute: newStart % 60,
      ));
      shifted = true;
    }

    // Verschobene To-dos muessen ihre Abfahrt-Meldung nachziehen, sonst
    // klingelt es zur alten Uhrzeit.
    if (shifted || neuGelegt > 0 || gefolgt > 0) {
      unawaited(DepartureReminderService.scheduleAll());
    }

    if (mounted && (neuGelegt > 0 || gefolgt > 0)) {
      final saetze = <String>[
        if (neuGelegt == 1)
          'Ein To-do in den nächsten passenden Termin gelegt.'
        else if (neuGelegt > 1)
          '$neuGelegt To-dos in den nächsten passenden Termin gelegt.',
        if (gefolgt == 1)
          'Ein To-do ist seinem Termin gefolgt.'
        else if (gefolgt > 1)
          '$gefolgt To-dos sind ihrem Termin gefolgt.',
      ];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(saetze.join(' ')),
        ));
      });
    }

    if (!mounted) return;

    // Warnung für Todos ohne Slot
    if (newNoSlot.isNotEmpty) {
      _noSlotTodos.addAll(newNoSlot);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(
              '${newNoSlot.length} Todo(s) konnten nicht eingeplant werden – kein passender Slot in 30 Tagen.'),
          action: SnackBarAction(
            label: 'OK',
            onPressed: () => _noSlotTodos.clear(),
          ),
        ));
      });
    }
  }
}

// ── Now Line ─────────────────────────────────────────────────────────────────

class _NowLine extends StatelessWidget {
  final int startHour;
  final double hourHeight;
  final double timeAxisWidth;
  final DateTime weekStart;
  final int dayCount;

  const _NowLine({
    required this.startHour,
    required this.hourHeight,
    required this.timeAxisWidth,
    required this.weekStart,
    required this.dayCount,
  });

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    // Only show when today is visible
    bool todayVisible = false;
    int todayIndex = 0;
    for (int i = 0; i < dayCount; i++) {
      final d = weekStart.add(Duration(days: i));
      if (d.year == now.year && d.month == now.month && d.day == now.day) {
        todayVisible = true;
        todayIndex = i;
        break;
      }
    }
    if (!todayVisible) return const SizedBox.shrink();

    final top = (now.hour - startHour) * hourHeight + now.minute * (hourHeight / 60.0);

    return LayoutBuilder(builder: (ctx, constraints) {
      final totalWidth = constraints.maxWidth - timeAxisWidth;
      final colWidth = dayCount > 0 ? totalWidth / dayCount : totalWidth;
      final lineLeft = timeAxisWidth + todayIndex * colWidth;

      return Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            top: top,
            left: lineLeft,
            width: colWidth,
            child: Row(
              children: [
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Colors.redAccent,
                    shape: BoxShape.circle,
                  ),
                ),
                Expanded(
                  child: Container(
                    height: 1.5,
                    color: Colors.redAccent,
                  ),
                ),
              ],
            ),
          ),
        ],
      );
    });
  }
}

// ── Todo-Pool Chip ────────────────────────────────────────────────────────────

/// Steht im Listen-Filter fuer „alle Listen" — eine Kennung, die keine
/// echte Liste tragen kann.
const String _alleListen = '\u0000alle';

class _TodoChip extends StatelessWidget {
  final Todo todo;

  /// Ohne Rueckruf (im Schleppbild) bleibt der Haken ein reines Symbol.
  final VoidCallback? onToggleDone;

  const _TodoChip({required this.todo, this.onToggleDone});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 5, 10, 5),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToggleDone,
            child: const Padding(
              padding: EdgeInsets.fromLTRB(4, 4, 6, 4),
              child: Icon(Icons.radio_button_unchecked,
                  size: 17, color: AppColors.textDisabled),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                todo.title,
                style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Der Punkt nur, wenn es ueberhaupt mehrere Listen gibt:
                  // mit einer einzigen sagt er nichts und nimmt Platz.
                  if (ListenService.alle.length > 1) ...[
                    Icon(Icons.circle,
                        size: 7,
                        color: Color(ListenService.farbeOf(todo.listeId))),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    '${todo.estimatedMinutes} min',
                    style: const TextStyle(
                        color: AppColors.textDisabled, fontSize: 10),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// ── Zeitachse ─────────────────────────────────────────────────────────────────

class _TimeAxis extends StatelessWidget {
  final int startHour;
  final int endHour;
  final double hourHeight;

  const _TimeAxis({
    required this.startHour,
    required this.endHour,
    required this.hourHeight,
  });

  double get _minuteHeight => hourHeight / 60.0;
  int get _totalHours => endHour - startHour;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([SnapState.isDraggingNotifier, SnapState.snapNotifier]),
      builder: (ctx, _) {
        final dragging = SnapState.isDraggingNotifier.value;
        final snapMinutes = SnapState.snapNotifier.value;
        // Sub-Stunden-Intervall: beim Ziehen snap-basiert, sonst zoom-basiert
        final int subInterval;
        if (dragging && snapMinutes < 60) {
          subInterval = snapMinutes;
        } else if (hourHeight >= 360) {
          subInterval = 5;
        } else if (hourHeight >= 180) {
          subInterval = 15;
        } else if (hourHeight >= 90) {
          subInterval = 30;
        } else {
          subInterval = 0;
        }

        final labels = <Widget>[];

        // Stunden-Labels
        for (int i = 0; i < _totalHours; i++) {
          final hour = startHour + i;
          labels.add(Positioned(
            top: i * hourHeight - 7,
            left: 0,
            right: 2,
            child: Text(
              '$hour:00',
              style: const TextStyle(fontSize: 13, color: AppColors.textSecondary),
              textAlign: TextAlign.right,
            ),
          ));
        }

        // Sub-Stunden-Labels
        if (subInterval > 0 && subInterval < 60) {
          for (int i = 0; i < _totalHours; i++) {
            final hour = startHour + i;
            int min = subInterval;
            while (min < 60) {
              final top = i * hourHeight + min * _minuteHeight - 6;
              final isQuarter = min % 15 == 0;
              labels.add(Positioned(
                top: top,
                left: 0,
                right: 2,
                child: Text(
                  '$hour:${min.toString().padLeft(2, '0')}',
                  style: TextStyle(
                    fontSize: isQuarter ? 8 : 7,
                    color: isQuarter
                        ? AppColors.textDisabled
                        : AppColors.textDisabled.withValues(alpha: 0.6),
                  ),
                  textAlign: TextAlign.right,
                ),
              ));
              min += subInterval;
            }
          }
        }

        return SizedBox(
          width: 46,
          height: _totalHours * hourHeight,
          child: Stack(children: labels),
        );
      },
    );
  }
}

class _DayHeaderWidget extends StatelessWidget {
  final DateTime day;
  final bool isToday;
  const _DayHeaderWidget({required this.day, required this.isToday});

  static const _weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: isToday ? AppColors.primary.withValues(alpha: 0.15) : Colors.transparent,
        border: Border(bottom: BorderSide(color: AppColors.divider, width: 0.5)),
      ),
      child: Column(
        children: [
          Text(
            _weekdays[day.weekday - 1],
            style: TextStyle(
              fontSize: 12,
              color: isToday ? AppColors.primary : AppColors.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Container(
            width: 30,
            height: 30,
            decoration: isToday
                ? const BoxDecoration(shape: BoxShape.circle, color: AppColors.primary)
                : null,
            alignment: Alignment.center,
            child: Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isToday ? Colors.white : AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AllDaySpan {
  final CalendarEvent event;
  final int startCol;
  final int endCol;
  const _AllDaySpan({required this.event, required this.startCol, required this.endCol});
}
