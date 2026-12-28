import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../models/reichweite.dart';
import '../app_colors.dart';
import '../widgets/mittel_wahl.dart';
import '../widgets/puffer_wahl.dart';
import '../widgets/stopp_liste.dart';
import 'serien_frage.dart';
import '../services/ics_service.dart';
import '../services/category_service.dart';
import '../widgets/category_picker.dart';
import '../models/calendar_event.dart';
import '../services/departure_reminder_service.dart';
import '../services/local_service.dart';
import '../services/place_reminder_service.dart';
import '../services/place_service.dart';
import '../services/geraete_kalender_service.dart';
import '../services/geraete_schreiber.dart';
import '../services/todo_freigabe_service.dart';
import '../services/travel_service.dart';
import '../models/travel_times.dart';
import '../models/vorlage.dart';
import '../services/vorlagen_service.dart';
import '../widgets/feedback_button.dart';
import '../widgets/save_feedback.dart';
import '../services/fahrtplaner.dart';
import '../widgets/travel_time_picker.dart';
import '../widgets/vorlagen_feld.dart';
import '../widgets/formular_rand.dart';

const _uuid = Uuid();

class EventEditScreen extends StatefulWidget {
  final CalendarEvent? event;

  /// Wann der neue Termin anfangen soll — aus dem langen Druck in der
  /// Wochenansicht. Ohne das faengt er zur naechsten halben Stunde an.
  final DateTime? start;

  /// Den Termin dort aendern, wo er liegt: im Kalender des Handys.
  ///
  /// Ohne das wird ein importierter Termin beim Bearbeiten in die App
  /// uebernommen — eine Kopie, waehrend das Original drueben stehen
  /// bleibt. Genau daher kamen die doppelten Termine.
  final bool drueben;

  /// Ein Vorschlag von aussen: eine andere App hat "zum Kalender
  /// hinzufuegen" geschickt.
  ///
  /// Fuellt das Formular aus, ist aber **kein** gespeicherter Termin: das
  /// Formular bleibt ein neues, und wer nicht speichert, hat nichts
  /// angelegt. Darum nicht [event] - damit wuerde ein Termin geaendert, den
  /// es gar nicht gibt.
  final CalendarEvent? vorlage;

  const EventEditScreen(
      {super.key,
      this.event,
      this.start,
      this.vorlage,
      this.drueben = false});

  @override
  State<EventEditScreen> createState() => _EventEditScreenState();
}

class _EventEditScreenState extends State<EventEditScreen> {
  late TextEditingController _titleCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _addressCtrl;
  late DateTime _startTime;
  late DateTime _endTime;
  late String _category;
  late bool _isFixed;
  late RepeatType _repeatType;
  // null = die Vorgabe des Kalenders gilt. 0 ist etwas anderes: ausdruecklich
  // keine Zeit, auch wenn der Kalender eine vorgibt.
  late int? _travelBefore;
  late int? _travelAfter;
  late TravelTimes _inherited;
  bool _saving = false;

  /// Nur zur Kenntnis — der Dienstplan eines anderen Menschen.
  bool _infoOnly = false;

  /// Duerfen To-dos in die Zeit dieses Termins hinein?
  ///
  /// Bei eigenen Terminen ist das bisher immer erlaubt gewesen: der
  /// Kalender der App sagt ja, und nur importierte Kalender konnten
  /// blockieren. Wer sich aber zwei Stunden Werkstatt eintraegt, will dort
  /// kein To-do hineingeschoben bekommen.
  bool _todoRein = true;

  /// Wohin dieser Termin im Handy-Kalender geht: `null` der Vorgabe folgen,
  /// leer gar nicht, sonst die Kennung eines Kalenders.
  String? _zielWahl;
  List<Geraetekalender> _handyKalender = const [];

  /// Ortsgruppe des Termins, z. B. „Fitnessstudio". Null = keine.
  String? _placeGroup;

  /// Die Gruppen, die es gibt. Leer heisst: der Benutzer hat noch keine
  /// Orte angelegt, dann bleibt die Auswahl aus.
  List<String> _placeGroups = [];

  bool get _isNew => widget.event == null;

  @override
  void initState() {
    super.initState();
    // Zum Ausfuellen zaehlt auch ein Vorschlag von aussen; fuer alles,
    // was an einem gespeicherten Termin haengt (Fahrzeiten, Ziel-Kalender,
    // Freigabe), zaehlt nur der echte.
    final e = widget.event ?? widget.vorlage;
    final echt = widget.event;
    _titleCtrl = TextEditingController(text: e?.title ?? '');
    _descCtrl = TextEditingController(text: e?.description ?? '');
    _addressCtrl = TextEditingController(text: e?.address ?? '');
    _startTime = e?.startTime ?? widget.start ?? _roundToNext30();
    _endTime = e?.endTime ?? _startTime.add(const Duration(hours: 1));
    _category = e?.category ?? CategoryService.fallbackKey;
    _isFixed = e?.isFixed ?? false;
    _repeatType = e?.repeatType ?? RepeatType.none;
    _travelBefore = echt?.travelBeforeOverride;
    _travelAfter = echt?.travelAfterOverride;
    // Was ohne eigene Angabe gelten wuerde — fuer die Beschriftung der
    // Vorgabe-Schaltflaeche. Ein neuer Termin landet im eigenen Kalender.
    _inherited = echt != null
        ? TravelService.inheritedFor(echt)
        : TravelService.calendarTimes(TravelService.ownCalendarId);
    _placeGroup = e?.placeGroup;
    _infoOnly = e?.infoOnly ?? false;
    // Nichts Eigenes gespeichert heisst: wie bisher, naemlich erlaubt.
    _todoRein =
        echt == null ? true : (TodoFreigabe.fuerTermin(echt.id) ?? true);
    _zielWahl = echt == null || GeraeteSchreiber.folgtVorgabe(echt.id)
        ? null
        : (GeraeteSchreiber.zielFuer(echt.id) ?? '');
    unawaited(_ladeHandyKalender());
    if (widget.drueben) unawaited(_ladeDrueben());
    _ladeGruppen();
  }

  Future<void> _ladeGruppen() async {
    final gruppen = await PlaceService.groups();
    if (!mounted) return;
    setState(() {
      _placeGroups = gruppen;
      // Eine Gruppe, die es nicht mehr gibt, soll nicht stumm am Termin
      // haengen bleiben.
      if (_placeGroup != null && !gruppen.contains(_placeGroup)) {
        _placeGroup = null;
      }
    });
  }

  DateTime _roundToNext30() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, now.hour,
        now.minute < 30 ? 30 : 0)
        .add(Duration(minutes: now.minute >= 30 ? 60 : 0));
  }

  Future<void> _pickDateTime({required bool isStart}) async {
    final initial = isStart ? _startTime : _endTime;
    final date = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: DateTime(2100),
      builder: (ctx, child) => _darkDatePicker(ctx, child),
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initial),
      builder: (ctx, child) => _darkTimePicker(ctx, child),
    );
    if (time == null || !mounted) return;

    final dt = DateTime(
        date.year, date.month, date.day, time.hour, time.minute);
    setState(() {
      if (isStart) {
        _startTime = dt;
        if (_endTime.isBefore(_startTime)) {
          _endTime = _startTime.add(const Duration(hours: 1));
        }
      } else {
        // Ende vor dem Anfang heisst "ueber Mitternacht": wer um 18:00
        // anfaengt und 02:00 als Ende waehlt, meint die Nacht darauf.
        // Sonst stand im Kalender ein Termin mit negativer Dauer - ein
        // Streifen von 20 Pixeln statt acht Stunden.
        _endTime =
            dt.isBefore(_startTime) ? dt.add(const Duration(days: 1)) : dt;
      }
    });
    if (!isStart && _endTime != dt && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Endet am nächsten Tag'),
        duration: Duration(seconds: 2),
      ));
    }
  }

  /// Der Termin, wie er gerade im Formular steht — noch ungespeichert.
  ///
  /// Beim Bearbeiten muss es `copyWith` sein und nicht ein neuer Termin:
  /// nur so bleiben Stand, gestoppte Zeiten, Outlook-Kennung,
  /// Kalenderfarbe, Abo-Herkunft und die Serien-Notiz erhalten — alles
  /// Dinge, die im Formular gar nicht vorkommen.
  /// Die beschreibbaren Kalender des Handys, fuer die Auswahl.
  ///
  /// Nur wenn ueberhaupt ins Handy geschrieben wird: sonst hat die App das
  /// Leserecht vielleicht gar nicht, und die Zeile waere ohne Sinn.
  /// Im Aendern-an-Ort-und-Stelle-Modus: der Kalender, in dem er liegt.
  String? _druebenName;

  /// Null heisst: noch nicht nachgesehen.
  bool? _druebenSchreibbar;

  /// Sucht den Kalender heraus, in dem dieser Termin liegt — fuer den
  /// Namen oben und fuer die Frage, ob er sich ueberhaupt aendern laesst.
  Future<void> _ladeDrueben() async {
    final quelle = widget.event?.icsSourceId;
    if (quelle == null) return;
    String? kalenderId;
    try {
      final quellen = await IcsService.getSources();
      final passend = quellen.where((q) => q.id == quelle);
      if (passend.isNotEmpty) {
        kalenderId = GeraeteKalenderService.kalenderIdAus(passend.first.url);
      }
    } catch (_) {
      return;
    }
    if (kalenderId == null) return;
    final alle = await GeraeteKalenderService.kalender();
    final treffer = alle.where((k) => k.id == kalenderId);
    if (!mounted || treffer.isEmpty) return;
    setState(() {
      _druebenName = treffer.first.name;
      _druebenSchreibbar = !treffer.first.nurLesen;
    });
  }

  Future<void> _ladeHandyKalender() async {
    // Auch ohne eingestellte Vorgabe: wer hier einen Kalender waehlt, hat
    // damit einen gewaehlt. Eine Vorgabe ist eine Bequemlichkeit, keine
    // Bedingung.
    if (widget.drueben) return;
    List<Geraetekalender> offen;
    try {
      offen = (await GeraeteKalenderService.kalender())
          .where((k) => !k.nurLesen)
          .toList();
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _handyKalender = offen;
      // Den Kalender gibt es nicht mehr: dann wieder der Vorgabe folgen,
      // sonst stuende in der Auswahl ein Wert, den sie nicht kennt.
      final wahl = _zielWahl;
      if (wahl != null &&
          wahl.isNotEmpty &&
          !offen.any((k) => k.id == wahl)) {
        _zielWahl = null;
      }
    });
  }

  /// Die Zeile „Im Handy-Kalender" — ein Ziel je Termin.
  ///
  /// Dasselbe in mehrere Kalender zu schreiben hiesse, es mehrfach zu
  /// haben. Hier geht es darum, **welcher** es ist: Privates ins Private,
  /// Arbeit ins Arbeitskonto.
  Widget _handyZielZeile() {
    if (_handyKalender.isEmpty) return const SizedBox.shrink();
    final vorgabe = GeraeteSchreiber.zielName;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ListTile(
        tileColor: AppColors.card,
        shape:
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        leading: const Icon(Icons.drive_file_move_outline,
            color: AppColors.primary, size: 22),
        title: const Text('Im Handy-Kalender',
            style: TextStyle(color: AppColors.textPrimary, fontSize: 14)),
        trailing: DropdownButton<String>(
          value: _zielWahl ?? '*',
          dropdownColor: AppColors.card,
          underline: const SizedBox.shrink(),
          items: [
            DropdownMenuItem(
              value: '*',
              child: Text(
                vorgabe == null
                    ? 'Keiner (keine Vorgabe)'
                    : 'Vorgabe ($vorgabe)',
                style: const TextStyle(color: AppColors.textPrimary),
              ),
            ),
            for (final k in _handyKalender)
              DropdownMenuItem(
                value: k.id,
                child: Text(k.name,
                    style: const TextStyle(color: AppColors.textPrimary)),
              ),
            const DropdownMenuItem(
              value: '',
              child: Text('Gar nicht',
                  style: TextStyle(color: Colors.redAccent)),
            ),
          ],
          onChanged: (wert) =>
              setState(() => _zielWahl = wert == '*' ? null : wert),
        ),
      ),
    );
  }

  CalendarEvent _bauen() {
    final address =
        _addressCtrl.text.trim().isEmpty ? null : _addressCtrl.text.trim();
    final base = widget.event;
    if (base != null) {
      return base.copyWith(
        title: _titleCtrl.text.trim(),
        description: _descCtrl.text.trim(),
        startTime: _startTime,
        endTime: _endTime,
        category: _category,
        isFixed: _isFixed,
        repeatType: _repeatType,
        source: 'app',
        address: address,
        placeGroup: _placeGroup,
        infoOnly: _infoOnly,
        travelBeforeOverride: _travelBefore,
        travelAfterOverride: _travelAfter,
      );
    }
    return CalendarEvent(
      id: _uuid.v4(),
      title: _titleCtrl.text.trim(),
      description: _descCtrl.text.trim(),
      startTime: _startTime,
      endTime: _endTime,
      category: _category,
      isFixed: _isFixed,
      repeatType: _repeatType,
      source: 'app',
      address: address,
      placeGroup: _placeGroup,
      infoOnly: _infoOnly,
      travelBeforeOverride: _travelBefore,
      travelAfterOverride: _travelAfter,
    );
  }

  /// Merkt sich den Termin als Vorlage — ohne ihn in den Kalender zu
  /// legen. Der Titel ist zugleich der Name, unter dem sie wieder
  /// auftaucht.
  Future<void> _alsVorlage() async {
    final name = _titleCtrl.text.trim();
    if (name.isEmpty) {
      showInfoSnack(context, 'Bitte einen Titel eingeben.');
      return;
    }
    await VorlagenService.ausTermin(_bauen());
    if (!mounted) return;
    showInfoSnack(context, 'Vorlage „$name" gespeichert.');
  }

  /// Eine Vorlage aus der Vorschlagsliste legt sich ueber das Formular.
  ///
  /// Der Beginn bleibt stehen, wo er steht — nur das Ende rueckt auf die
  /// Dauer der Vorlage. Wer den Termin schon auf 14 Uhr gelegt hat und
  /// dann „Dienst Spaet" waehlt, will 14 bis 22 Uhr.
  void _vorlageUebernehmen(Vorlage v) {
    final neu = v.aufTermin(_bauen());
    setState(() {
      _descCtrl.text = neu.description;
      _addressCtrl.text = neu.address ?? '';
      _startTime = neu.startTime;
      _endTime = neu.endTime;
      _category = neu.category;
      _isFixed = neu.isFixed;
      _repeatType = neu.repeatType;
      _travelBefore = neu.travelBeforeOverride;
      _travelAfter = neu.travelAfterOverride;
      _infoOnly = neu.infoOnly;
      // Eine Gruppe, die es nicht mehr gibt, soll nicht stumm am Termin
      // haengen bleiben.
      _placeGroup =
          _placeGroups.contains(neu.placeGroup) ? neu.placeGroup : null;
      _inherited = TravelService.inheritedFor(neu);
    });
  }

  /// Der Termin, wie er drueben stehen soll — mit seiner Herkunft.
  ///
  /// Nicht [_bauen]: das macht aus allem einen Termin der App
  /// (`source: 'app'`), und genau das soll hier nicht passieren.
  CalendarEvent _bauenDrueben() {
    final adresse = _addressCtrl.text.trim();
    return widget.event!.copyWith(
      title: _titleCtrl.text.trim(),
      description: _descCtrl.text.trim(),
      startTime: _startTime,
      endTime: _endTime,
      address: adresse.isEmpty ? null : adresse,
    );
  }

  /// Speichern im Kalender des Handys, an Ort und Stelle.
  ///
  /// Gehoert der Termin zu einer Serie, wird vorher gefragt, wie weit die
  /// Aenderung reicht - dieselbe Frage wie beim Loeschen.
  Future<void> _speichernDrueben() async {
    final serie = GeraeteKalenderService.istWiederholung(widget.event!.id);
    Reichweite weite = Reichweite.nurDieser;
    if (serie) {
      final gewaehlt = await serienFrage(context,
          titel: widget.event!.title, loeschen: false);
      if (gewaehlt == null || !mounted) return;
      weite = gewaehlt;
    }
    setState(() => _saving = true);
    final ok = await GeraeteSchreiber.druebenAendern(_bauenDrueben(),
        reichweite: weite);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      showInfoSnack(
          context,
          weite.trifftSerie
              ? 'Das hat der Kalender nicht angenommen. Ein anderer '
                  'Wochentag lässt sich für eine ganze Serie nicht '
                  'setzen — dafür geht nur „Nur dieser Termin“.'
              : 'Das hat der Kalender nicht angenommen. Vielleicht ist er '
                  'nur zum Lesen — dann hilft nur „In die App '
                  'übernehmen“.');
      return;
    }
    // Wahr heisst: die Wochenansicht muss den Kalender neu lesen. Die
    // Kennung einer Wiederholung gilt nach einer Verschiebung nicht mehr,
    // der alte Stand waere also falsch.
    Navigator.pop(context, true);
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_titleCtrl.text.trim().isEmpty) {
      showInfoSnack(context, 'Bitte einen Titel eingeben.');
      return;
    }
    if (widget.drueben) {
      await _speichernDrueben();
      return;
    }
    setState(() => _saving = true);
    final event = _bauen();
    // Erst das Ziel, dann speichern: das Speichern schreibt den Termin
    // gleich in den Kalender des Handys — und zwar in den, der hier
    // steht. Andersherum ginge er noch einmal in den alten.
    await GeraeteSchreiber.setZielFuer(event.id, _zielWahl);
    if (!mounted) return;
    // Speichert in die lokale Datenbank, aus der die Ansichten lesen.
    bool ok = false;
    try {
      ok = await guardedAction(
        context,
        () => LocalService.saveEvent(event),
        errorPrefix: 'Termin speichern fehlgeschlagen',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    // Die Meldung vor dem Termin haengt an Zeit und Gruppe — beides kann
    // sich gerade geaendert haben.
    // Nur was vom Ueblichen abweicht, wird gemerkt: sonst stuende zu jedem
    // Termin ein Eintrag in der Tabelle, der nichts aussagt. Und erst nach
    // dem Speichern: zu einem Termin, den es nicht gibt, braucht es auch
    // keine Schranke.
    if (ok) await TodoFreigabe.setTermin(event.id, _todoRein ? null : false);
    if (ok) await PlaceReminderService.scheduleAll();
    // Und die Erinnerung ans Losfahren: Beginn und Anfahrt koennen beide
    // gerade andere geworden sein.
    if (ok) unawaited(DepartureReminderService.scheduleAll());
    if (ok && mounted) Navigator.pop(context);
  }

  /// Sagt, was die App wirklich gerechnet hat — und ob das hier gilt.
  ///
  /// Ohne diese Zeile stuende oben „20min" und der Wecker klingelte nach 23:
  /// der Benutzer saehe eine Zahl, die nicht die ist, nach der er geweckt
  /// wird.
  /// Womit zu diesem Termin gerechnet wird. Erst, wenn es ihn gibt: ohne
  /// Kennung ist nichts zu merken.
  Widget _mittelZeile() {
    final id = widget.event?.id;
    if (id == null || (_addressCtrl.text.trim().isEmpty)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 10, left: 24),
      child: MittelWahl(
        id: id,
        gewaehlt: Fahrtplaner.mittelAm(id),
        onWahl: (m) async {
          await Fahrtplaner.setMittelAm(id, m);
          if (!mounted) return;
          setState(() {});
          unawaited(DepartureReminderService.scheduleAll());
        },
      ),
    );
  }

  /// Die Zwischenstopps auf dem Weg zu diesem Termin.
  Widget _stoppZeile() {
    final id = widget.event?.id;
    if (id == null || _addressCtrl.text.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 14, left: 24),
      child: StoppListe(
        id: id,
        onAenderung: () {
          setState(() {});
          unawaited(DepartureReminderService.scheduleAll());
        },
      ),
    );
  }

  /// Der Puffer fuer diesen einen Termin. Erst, wenn es ihn gibt: ohne
  /// Kennung ist nichts zu merken.
  Widget _pufferZeile() {
    final id = widget.event?.id;
    if (id == null || _addressCtrl.text.trim().isEmpty) {
      return const SizedBox.shrink();
    }
    final kalender = TravelService.calendarIdOf(widget.event!);
    return Padding(
      padding: const EdgeInsets.only(top: 10, left: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Puffer auf die gerechnete Fahrt',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
          const SizedBox(height: 6),
          PufferWahl(
            wert: Fahrtplaner.pufferAm(id),
            erbt: Fahrtplaner.pufferAnKalender(kalender) ?? Fahrtplaner.puffer,
            erbtVon: Fahrtplaner.pufferAnKalender(kalender) == null
                ? 'Vorgabe'
                : 'Kalender',
            onWahl: (m) async {
              await Fahrtplaner.setPufferAm(id, m);
              if (!mounted) return;
              setState(() {});
              unawaited(DepartureReminderService.scheduleAll());
            },
          ),
        ],
      ),
    );
  }

  /// Der Puffer, der zu diesem Termin gilt.
  int get _puffer => widget.event == null
      ? Fahrtplaner.puffer
      : TravelService.pufferFuer(widget.event!);

  Widget _gerechneteZeile() {
    final id = widget.event?.id;
    final g = id == null ? null : Fahrtplaner.fuer(id);
    if (g == null) return const SizedBox.shrink();
    final uhr = '${g.stand.hour.toString().padLeft(2, '0')}:'
        '${g.stand.minute.toString().padLeft(2, '0')}';
    // Ein ausdrueckliches „Keine" sticht die gerechnete Zahl — dann darf
    // hier nicht stehen, sie gelte.
    final gilt = _travelBefore != 0;
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 24),
      child: Text(
        gilt
            ? 'Gerechnet: ${g.minuten + _puffer} Min. '
                '${g.quelle.kurz} (${g.minuten} + $_puffer '
                'Puffer, Stand $uhr) — gilt statt der Zahl oben.'
            : 'Gerechnet wären ${g.minuten + _puffer} Min. '
                '${g.quelle.kurz}, aber hier steht ausdrücklich „Keine".',
        style: TextStyle(
          color: gilt ? AppColors.accent : AppColors.textSecondary,
          fontSize: 12,
        ),
      ),
    );
  }

  /// Nimmt den Termin aus dem Kalender des Handys — richtig, nicht nur
  /// aus dieser Ansicht.
  ///
  /// Bei einem Termin aus einem Abonnement im Netz gibt es das nicht: dort
  /// darf die App nur lesen, und „Ausblenden" versteckt ihn bloss hier.
  /// Der Unterschied muss im Text stehen, sonst wundert man sich.
  Future<void> _druebenLoeschen() async {
    final serie = GeraeteKalenderService.istWiederholung(widget.event!.id);
    if (serie) {
      final weite = await serienFrage(context,
          titel: widget.event!.title, loeschen: true);
      if (weite == null || !mounted) return;
      await _wirklichLoeschen(weite);
      return;
    }
    final wo = _druebenName == null ? 'dem Kalender' : '„$_druebenName“';
    final ja = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Im Kalender löschen?',
            style: TextStyle(color: AppColors.textPrimary)),
        content: Text(
          serie
              ? 'Dieser eine Termin wird aus $wo entfernt. Die übrigen '
                  'der Serie bleiben stehen. Auf allen Geräten, die '
                  'diesen Kalender haben.'
              : 'Der Termin wird aus $wo entfernt — auf allen Geräten, '
                  'die diesen Kalender haben. Einen ganzen Kalender nur '
                  'verstecken geht in den Einstellungen.',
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
    if (ja != true || !mounted) return;
    await _wirklichLoeschen(Reichweite.nurDieser);
  }

  /// Der Teil nach der Rueckfrage - fuer beide Wege derselbe.
  Future<void> _wirklichLoeschen(Reichweite weite) async {
    setState(() => _saving = true);
    final ok = await GeraeteSchreiber.druebenEntfernen(widget.event!.id,
        reichweite: weite);
    if (!mounted) return;
    setState(() => _saving = false);
    if (!ok) {
      showInfoSnack(context,
          'Das hat der Kalender nicht angenommen. Vielleicht ist er nur '
          'zum Lesen.');
      return;
    }
    // Die Reichweite geht mit zurueck: die Wochenansicht nimmt genau die
    // Termine sofort heraus, die wirklich weg sind, und muss nicht erst
    // alle Kalender neu lesen.
    Navigator.pop(context, weite);
  }

  /// Die Zeile ueber dem Formular: wo der Termin liegt, und was das
  /// Aendern hier bedeutet.
  Widget _druebenHinweis() {
    final serie = GeraeteKalenderService.istWiederholung(widget.event!.id);
    final nurLesen = _druebenSchreibbar == false;
    final wo = _druebenName == null
        ? 'Dieser Termin liegt im Kalender des Handys.'
        : 'Dieser Termin liegt im Kalender „$_druebenName“.';
    final text = nurLesen
        ? 'Der Kalender „${_druebenName ?? ''}“ lässt sich nur lesen. '
            'Änderungen kommen dort nicht an — dafür gibt es '
            '„In die App übernehmen“.'
        : serie
            ? '$wo Er gehört zu einer Serie: beim Speichern wird gefragt, ob '
                'nur dieser Termin, alle folgenden oder die ganze Serie '
                'sich ändern soll.'
            : '$wo Änderungen stehen gleich dort — und damit überall, '
                'wo dieser Kalender hinsynchronisiert.';
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
        border: Border(
          left: BorderSide(
            color: nurLesen ? Colors.redAccent : AppColors.primary,
            width: 3,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            nurLesen ? Icons.lock_outline : Icons.phone_iphone,
            size: 18,
            color: nurLesen ? Colors.redAccent : AppColors.primary,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text,
                style: const TextStyle(
                    color: AppColors.textSecondary, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  /// Alles, was nur ein Termin der App hat.
  ///
  /// Ein Termin aus dem Kalender des Handys kennt weder unsere Kategorien
  /// noch unsere Wiederholung, und eine Vorlage ist er auch nicht.
  /// Geaendert wird dort, was drueben wirklich steht: Titel, Zeit, Ort,
  /// Beschreibung.
  List<Widget> _nurApp() {
    return [
        const SizedBox(height: 16),
        _SectionLabel('Kategorie'),
        CategoryPicker(
          selected: _category,
          onChanged: (c) => setState(
              () => _category = c ?? CategoryService.fallbackKey),
        ),
        const SizedBox(height: 16),
        _SectionLabel('Wiederholung'),
        _RepeatSelector(
          selected: _repeatType,
          onChanged: (r) => setState(() => _repeatType = r),
        ),
        const SizedBox(height: 16),
        SwitchListTile(
          value: _infoOnly,
          onChanged: (v) => setState(() => _infoOnly = v),
          title: const Text('Nur zur Info',
              style: TextStyle(color: AppColors.textPrimary, fontSize: 14)),
          subtitle: const Text(
              'Zum Beispiel der Dienstplan eines anderen Menschen. Steht '
              'im Kalender, belegt aber keine Zeit und verhindert nichts',
              style:
                  TextStyle(color: AppColors.textSecondary, fontSize: 12)),
          activeThumbColor: AppColors.primary,
          tileColor: AppColors.card,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10)),
        ),
        // Ein Termin nur zur Kenntnis verhindert ohnehin nichts.
        if (!_infoOnly) ...[
          const SizedBox(height: 8),
          SwitchListTile(
            value: _todoRein,
            onChanged: (v) => setState(() => _todoRein = v),
            title: const Text('To-dos dürfen hier hinein',
                style:
                    TextStyle(color: AppColors.textPrimary, fontSize: 14)),
            subtitle: const Text(
                'Aus heisst: die Zeit ist belegt, ein To-do lässt sich '
                'hier nicht ablegen',
                style:
                    TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            activeThumbColor: AppColors.primary,
            tileColor: AppColors.card,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
        ],
        _handyZielZeile(),
        const SizedBox(height: 8),
        SwitchListTile(
          value: _isFixed,
          onChanged: (v) => setState(() => _isFixed = v),
          title: const Text('Fester Termin (nicht verschiebbar)',
              style: TextStyle(color: AppColors.textPrimary, fontSize: 14)),
          subtitle: const Text(
              'Beim automatischen Zeitplan-Shift wird dieser Termin ignoriert',
              style:
                  TextStyle(color: AppColors.textSecondary, fontSize: 12)),
          activeThumbColor: AppColors.fixedTag,
          tileColor: AppColors.card,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10)),
        ),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: _alsVorlage,
          icon: const Icon(Icons.bookmark_add_outlined, size: 18),
          label: const Text('Als Vorlage speichern'),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppColors.textPrimary,
            side: const BorderSide(color: AppColors.card),
            padding: const EdgeInsets.symmetric(vertical: 14),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            'Alles Eingestellte wird unter dem Titel gemerkt. Beim '
            'nächsten Mal genügt es, den Titel zu tippen.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        title: Text(
            widget.drueben
                ? 'Im Handy-Kalender ändern'
                : (_isNew ? 'Neuer Termin' : 'Termin bearbeiten'),
            style: const TextStyle(color: AppColors.textPrimary)),
        leading: IconButton(
          icon: const Icon(Icons.close, color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (widget.drueben && _druebenSchreibbar != false)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              tooltip: 'Im Kalender löschen',
              onPressed: _saving ? null : _druebenLoeschen,
            ),
          const FeedbackIconButton(),
          if (_saving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20, vertical: 18),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.primary),
              ),
            )
          else
            TextButton(
              onPressed: _druebenSchreibbar == false ? null : _save,
              child: const Text('Speichern',
                  style: TextStyle(
                      color: AppColors.primary, fontWeight: FontWeight.bold)),
            ),
        ],
      ),
      body: ListView(
        padding: formularRand(context),
        children: [
          if (widget.drueben) _druebenHinweis(),
          VorlagenFeld(
            controller: _titleCtrl,
            art: Vorlagenart.termin,
            label: 'Titel',
            hint: 'Termintitel...',
            gewaehlt: _vorlageUebernehmen,
          ),
          const SizedBox(height: 12),
          _Field(
            controller: _descCtrl,
            label: 'Beschreibung',
            hint: 'Optional...',
            maxLines: 3,
          ),
          const SizedBox(height: 12),
          _Field(
            controller: _addressCtrl,
            label: 'Adresse',
            hint: 'Adresse oder Karten-Link (optional)...',
            prefixIcon: Icons.location_on_outlined,
          ),
          if (!widget.drueben && _placeGroups.isNotEmpty) ...[
            const SizedBox(height: 12),
            _ortsgruppe(),
          ],
          // An- und Abfahrt eines fremden Termins liegen nicht am Termin,
          // sondern im TravelService — dafuer gibt es den Knopf
          // „An-/Abfahrt" im Tipp-Dialog.
          if (!widget.drueben) ...[
            const SizedBox(height: 12),
            TravelTimePicker(
              label: 'Anfahrt',
              minutes: _travelBefore,
              inherited: _inherited.before,
              onChanged: (v) => setState(() => _travelBefore = v),
            ),
            _mittelZeile(),
            _pufferZeile(),
            _stoppZeile(),
            _gerechneteZeile(),
            const SizedBox(height: 8),
            TravelTimePicker(
              label: 'Abfahrt',
              minutes: _travelAfter,
              inherited: _inherited.after,
              onChanged: (v) => setState(() => _travelAfter = v),
            ),
          ],
          const SizedBox(height: 16),
          _SectionLabel('Zeitraum'),
          _TimeRow(
            label: 'Start',
            time: _startTime,
            onTap: () => _pickDateTime(isStart: true),
          ),
          _TimeRow(
            label: 'Ende',
            time: _endTime,
            onTap: () => _pickDateTime(isStart: false),
          ),
          if (!widget.drueben) ..._nurApp(),
        ],
      ),
    );
  }

  Widget _darkDatePicker(BuildContext ctx, Widget? child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(primary: AppColors.primary),
        ),
        child: child!,
      );

  Widget _darkTimePicker(BuildContext ctx, Widget? child) => Theme(
        data: ThemeData.dark().copyWith(
          colorScheme: const ColorScheme.dark(primary: AppColors.primary),
        ),
        child: child!,
      );

  /// Welche Ortsgruppe gilt — welcher Ort daraus, entscheidet die App
  /// erst, wenn der Termin naeher rueckt.
  Widget _ortsgruppe() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String?>(
          initialValue: _placeGroup,
          isExpanded: true,
          dropdownColor: AppColors.card,
          decoration: const InputDecoration(
            labelText: 'Ort aus Gruppe',
            prefixIcon:
                Icon(Icons.storefront_outlined, color: AppColors.textSecondary),
            labelStyle: TextStyle(color: AppColors.textSecondary),
            filled: true,
            fillColor: AppColors.card,
            border: OutlineInputBorder(),
          ),
          items: [
            const DropdownMenuItem(
              value: null,
              child: Text('Keine',
                  style: TextStyle(color: AppColors.textSecondary)),
            ),
            for (final g in _placeGroups)
              DropdownMenuItem(
                value: g,
                child: Text(g,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.textPrimary)),
              ),
          ],
          onChanged: (wert) => setState(() => _placeGroup = wert),
        ),
        if (_placeGroup != null)
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 6, 4, 0),
            child: Text(
              'Bevor der Termin ansteht, meldet sich die App und sagt, '
              'welcher offen hat.',
              style: TextStyle(color: AppColors.textSecondary, fontSize: 12),
            ),
          ),
      ],
    );
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final int maxLines;
  final IconData? prefixIcon;

  const _Field({
    required this.controller,
    required this.label,
    required this.hint,
    this.maxLines = 1,
    this.prefixIcon,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      maxLines: maxLines,
      style: const TextStyle(color: AppColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: AppColors.textSecondary),
        hintStyle: const TextStyle(color: AppColors.textDisabled),
        prefixIcon: prefixIcon != null
            ? Icon(prefixIcon, color: AppColors.textSecondary, size: 18)
            : null,
        filled: true,
        fillColor: AppColors.card,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
            color: AppColors.textSecondary,
            fontSize: 12,
            fontWeight: FontWeight.w600),
      ),
    );
  }
}

class _TimeRow extends StatelessWidget {
  final String label;
  final DateTime time;
  final VoidCallback onTap;

  const _TimeRow(
      {required this.label, required this.time, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(label,
          style:
              const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
      trailing: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '${time.day.toString().padLeft(2, '0')}.${time.month.toString().padLeft(2, '0')}.${time.year}  '
            '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}',
            style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 13,
                fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}


class _RepeatSelector extends StatelessWidget {
  final RepeatType selected;
  final ValueChanged<RepeatType> onChanged;

  const _RepeatSelector(
      {required this.selected, required this.onChanged});

  static const _labels = {
    RepeatType.none: 'Keine',
    RepeatType.daily: 'Täglich',
    RepeatType.weekly: 'Wöchentlich',
    RepeatType.monthly: 'Monatlich',
    RepeatType.yearly: 'Jährlich',
  };

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: RepeatType.values.map((r) {
        final isSelected = selected == r;
        return ChoiceChip(
          label: Text(_labels[r] ?? r.name),
          selected: isSelected,
          onSelected: (_) => onChanged(r),
          selectedColor: AppColors.primary.withValues(alpha: 0.3),
          backgroundColor: AppColors.card,
          labelStyle: TextStyle(
              color: isSelected ? AppColors.primary : AppColors.textSecondary,
              fontSize: 13),
          side: BorderSide(
              color: isSelected ? AppColors.primary : AppColors.divider,
              width: 1),
        );
      }).toList(),
    );
  }
}
