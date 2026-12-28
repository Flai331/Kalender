import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../app_colors.dart';
import '../services/category_service.dart';
import '../widgets/category_picker.dart';
import '../widgets/mittel_wahl.dart';
import '../widgets/puffer_wahl.dart';
import '../widgets/stopp_liste.dart';
import '../models/todo.dart';
import '../models/calendar_event.dart';
import '../services/departure_reminder_service.dart';
import '../services/todo_lauf.dart';
import '../services/fahrtplaner.dart';
import '../services/ics_service.dart';
import '../services/listen_service.dart';
import '../services/local_service.dart';
import '../services/travel_service.dart';
import '../models/ics_source.dart';
import '../models/vorlage.dart';
import '../services/vorlagen_service.dart';
import '../widgets/feedback_button.dart';
import '../widgets/listen_picker.dart';
import '../widgets/save_feedback.dart';
import '../widgets/vorlagen_feld.dart';
import '../widgets/formular_rand.dart';

const _uuid = Uuid();

class TodoEditScreen extends StatefulWidget {
  final Todo? todo;

  /// Die Liste, in der ein **neues** To-do landen soll — die, die im
  /// To-do-Bildschirm offen war. Beim Bearbeiten zaehlt die Liste des
  /// To-dos selbst.
  final String? listeId;

  const TodoEditScreen({super.key, this.todo, this.listeId});

  @override
  State<TodoEditScreen> createState() => _TodoEditScreenState();
}

class _TodoEditScreenState extends State<TodoEditScreen> {
  bool _saving = false;
  late TextEditingController _titleCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _addressCtrl;
  late int _estimatedMinutes;
  late RepeatType _repeatType;
  late bool _isFixed;
  late String _category;
  /// `null` heisst automatisch — dann gilt, was gerechnet wurde.
  int? _travelBefore;
  int? _travelAfter;
  int? _windowStartHour;
  int? _windowEndHour;
  late TodoContextMode _contextMode;
  String? _requiredCategory;
  String? _requiredCalendarId;
  List<IcsSource> _kalender = const [];
  late List<int> _allowedWeekdays;
  late DaylightMode _daylightMode;
  late List<SubTask> _subTasks;
  late String _liste;

  bool get _isNew => widget.todo == null;

  /// Haengt das To-do an einem Kalender, der ausgeblendet ist? Von dort
  /// kommen keine Termine, und dann findet die Planung nie einen Platz.
  bool get _ausgeblendeteWahl =>
      _kalender.any((s) => s.id == _requiredCalendarId && !s.visible);

  /// Die Abos fuer die Kalender-Auswahl. Solange die Liste fehlt, stehen
  /// dort nur „Alle Kalender" und „Eigene Termine"; ausgewaehlt bleibt, was
  /// am To-do steht.
  Future<void> _kalenderLaden() async {
    final quellen = await IcsService.getSources();
    if (!mounted) return;
    setState(() => _kalender = quellen);
  }

  @override
  void initState() {
    super.initState();
    final t = widget.todo;
    _titleCtrl = TextEditingController(text: t?.title ?? '');
    _descCtrl = TextEditingController(text: t?.description ?? '');
    _addressCtrl = TextEditingController(text: t?.address ?? '');
    _estimatedMinutes = t?.estimatedMinutes ?? 30;
    _repeatType = t?.repeatType ?? RepeatType.none;
    _isFixed = t?.isFixed ?? false;
    _category = t?.category ?? CategoryService.fallbackKey;
    // Das Eingestellte, nicht das Aufgeloeste: sonst stuende nach dem
    // ersten Rechnen die gerechnete Zahl als feste Wahl im Formular.
    _travelBefore = t?.travelBeforeOverride;
    _travelAfter = t?.travelAfterOverride;
    _windowStartHour = t?.dueWindowStartHour;
    _windowEndHour = t?.dueWindowEndHour;
    _contextMode = t?.contextMode ?? TodoContextMode.anyTime;
    _requiredCategory = t?.requiredCategory;
    _requiredCalendarId = t?.requiredCalendarId;
    _kalenderLaden();
    _allowedWeekdays = List.from(t?.allowedWeekdays ?? []);
    _daylightMode = t?.daylightMode ?? DaylightMode.none;
    _subTasks = List.from(t?.subTasks ?? []);
    _liste = ListenService.echteListe(t?.listeId ?? widget.listeId);
  }

  /// Das To-do, wie es gerade im Formular steht — noch ungespeichert.
  ///
  /// Die `widget.todo?.…`-Rueckfaelle sind das Wichtige daran: Stand,
  /// gestoppte Zeiten, Platz im Kalender, Outlook-Kennungen und die
  /// Serien-Einstellung kommen vom bestehenden To-do, weil sie im Formular
  /// nicht vorkommen.
  Todo _bauen() => Todo(
        id: widget.todo?.id ?? _uuid.v4(),
        title: _titleCtrl.text.trim(),
        description: _descCtrl.text.trim(),
        estimatedMinutes: _estimatedMinutes,
        repeatType: _repeatType,
        isFixed: _isFixed,
        category: _category,
        createdAt: widget.todo?.createdAt ?? DateTime.now(),
        scheduledDate: widget.todo?.scheduledDate,
        scheduledStartHour: widget.todo?.scheduledStartHour,
        scheduledStartMinute: widget.todo?.scheduledStartMinute,
        status: widget.todo?.status ?? TodoStatus.pending,
        isCompleted: widget.todo?.isCompleted ?? false,
        actualStart: widget.todo?.actualStart,
        actualEnd: widget.todo?.actualEnd,
        pausedMinutes: widget.todo?.pausedMinutes ?? 0,
        pauseStart: widget.todo?.pauseStart,
        outlookTaskId: widget.todo?.outlookTaskId,
        outlookListId: widget.todo?.outlookListId,
        address:
            _addressCtrl.text.trim().isEmpty ? null : _addressCtrl.text.trim(),
        travelBeforeOverride: _travelBefore,
        travelAfterOverride: _travelAfter,
        dueWindowStartHour: _windowStartHour,
        dueWindowEndHour: _windowEndHour,
        contextMode: _contextMode,
        requiredCategory: _requiredCategory,
        requiredCalendarId: _requiredCalendarId,
        allowedWeekdays: _allowedWeekdays.isEmpty ? null : _allowedWeekdays,
        daylightMode: _daylightMode,
        repeatConfig: widget.todo?.repeatConfig,
        subTasks: _subTasks,
        listeId: _liste,
      );

  /// Merkt sich das To-do als Vorlage — ohne es auf die Liste zu setzen.
  Future<void> _alsVorlage() async {
    final name = _titleCtrl.text.trim();
    if (name.isEmpty) {
      showInfoSnack(context, 'Bitte einen Titel eingeben.');
      return;
    }
    await VorlagenService.ausTodo(_bauen());
    if (!mounted) return;
    showInfoSnack(context, 'Vorlage „$name" gespeichert.');
  }

  /// Eine Vorlage aus der Vorschlagsliste legt sich ueber das Formular.
  /// Ein etwaiger Platz im Kalender bleibt, wo er ist.
  void _vorlageUebernehmen(Vorlage v) {
    final neu = v.aufTodo(_bauen());
    setState(() {
      _descCtrl.text = neu.description;
      _addressCtrl.text = neu.address ?? '';
      _estimatedMinutes = neu.estimatedMinutes;
      _repeatType = neu.repeatType;
      _isFixed = neu.isFixed;
      _category = neu.category;
      _travelBefore = neu.travelBeforeOverride;
      _travelAfter = neu.travelAfterOverride;
      _windowStartHour = neu.dueWindowStartHour;
      _windowEndHour = neu.dueWindowEndHour;
      _contextMode = neu.contextMode;
      _requiredCategory = neu.requiredCategory;
      _requiredCalendarId = neu.requiredCalendarId;
      _allowedWeekdays = List.of(neu.allowedWeekdays ?? const []);
      _daylightMode = neu.daylightMode;
      _subTasks = List.of(neu.subTasks);
      // Eine Vorlage aus der Zeit vor den Listen nennt keine. Dann bleibt
      // die offene Liste stehen, statt in die Standardliste zu rutschen.
      if (v.felder.containsKey('listeId')) {
        _liste = ListenService.echteListe(neu.listeId);
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    if (_titleCtrl.text.trim().isEmpty) {
      showInfoSnack(context, 'Bitte einen Titel eingeben.');
      return;
    }
    setState(() => _saving = true);
    final todo = _bauen();
    // Speichert in die lokale Datenbank, aus der die Ansichten lesen.
    bool ok = false;
    try {
      ok = await guardedAction(
        context,
        () => LocalService.saveTodo(todo),
        errorPrefix: 'Todo speichern fehlgeschlagen',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    // Zeit und Anfahrt koennen sich geaendert haben — dann stimmt auch die
    // Erinnerung ans Losfahren nicht mehr.
    if (ok) unawaited(DepartureReminderService.scheduleAll());
    if (ok && mounted) Navigator.pop(context);
  }

  Future<void> _delete() async {
    if (widget.todo == null || _saving) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Todo löschen?',
            style: TextStyle(color: AppColors.textPrimary)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen',
                  style: TextStyle(color: AppColors.textSecondary))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Löschen',
                  style: TextStyle(color: Colors.redAccent))),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    setState(() => _saving = true);
    bool ok = false;
    try {
      ok = await guardedAction(
        context,
        () async {
          await TodoLauf.loeschen(widget.todo!.id);
        },
        offlineMessage: 'Kein Internet – konnte nicht gelöscht werden. '
            'Bitte später erneut versuchen.',
        errorPrefix: 'Todo löschen fehlgeschlagen',
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    if (ok && mounted) Navigator.pop(context);
  }

  /// Was die App wirklich gerechnet hat.
  ///
  /// Die Zahl gilt auf **beiden** Seiten — Block, Einplanung und Wecker
  /// rechnen mit ihr, solange im Picker „Auto" steht. Der Hinweis nennt
  /// genau diese Bedingung, sonst waere nicht zu sehen, warum eine feste
  /// Minutenzahl im Block trotzdem anders aussieht.
  /// Womit zu diesem To-do gerechnet wird. Erst, wenn es es gibt: ohne
  /// Kennung ist nichts zu merken.
  Widget _mittelZeile() {
    final id = widget.todo?.id;
    if (id == null || _addressCtrl.text.trim().isEmpty) {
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

  /// Die Zwischenstopps auf dem Weg zu diesem To-do.
  Widget _stoppZeile() {
    final id = widget.todo?.id;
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

  /// Der Puffer fuer dieses eine To-do.
  Widget _pufferZeile() {
    final id = widget.todo?.id;
    if (id == null || _addressCtrl.text.trim().isEmpty) {
      return const SizedBox.shrink();
    }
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
            erbt: Fahrtplaner.puffer,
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

  Widget _gerechneteZeile() {
    final id = widget.todo?.id;
    final g = id == null ? null : Fahrtplaner.fuer(id);
    if (g == null) return const SizedBox.shrink();
    final uhr = '${g.stand.hour.toString().padLeft(2, '0')}:'
        '${g.stand.minute.toString().padLeft(2, '0')}';
    return Padding(
      padding: const EdgeInsets.only(top: 6, left: 24),
      child: Text(
        'Gerechnet: ${Fahrtplaner.mitPuffer(g.minuten, id: widget.todo?.id)} '
        'Min. ${g.quelle.kurz} (${g.minuten} + '
        '${Fahrtplaner.pufferFuer(widget.todo?.id ?? "")} Puffer, '
        'Stand $uhr) — gilt für An- und Abfahrt, solange dort '
        '„Auto" steht.',
        style: const TextStyle(color: AppColors.accent, fontSize: 12),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        title: Text(_isNew ? 'Neues Todo' : 'Todo bearbeiten',
            style: const TextStyle(color: AppColors.textPrimary)),
        leading: IconButton(
          icon: const Icon(Icons.close, color: AppColors.textPrimary),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (!_isNew)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
              onPressed: _saving ? null : _delete,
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
              onPressed: _save,
              child: const Text('Speichern',
                  style: TextStyle(
                      color: AppColors.primary, fontWeight: FontWeight.bold)),
            ),
        ],
      ),
      body: ListView(
        padding: formularRand(context),
        children: [
          // Titel
          VorlagenFeld(
            controller: _titleCtrl,
            art: Vorlagenart.todo,
            label: 'Titel',
            hint: 'Was ist zu tun?',
            gewaehlt: _vorlageUebernehmen,
          ),
          const SizedBox(height: 12),
          _Field(
              controller: _descCtrl,
              label: 'Notizen',
              hint: 'Freitext, Telefonnummer, Links...',
              maxLines: 6),
          const SizedBox(height: 12),
          _SectionLabel('Checkliste'),
          _SubTaskEditor(
            subTasks: _subTasks,
            onChanged: (updated) => setState(() => _subTasks = updated),
          ),
          const SizedBox(height: 12),
          _Field(
            controller: _addressCtrl,
            label: 'Adresse',
            hint: 'Adresse oder Karten-Link (optional)...',
            prefixIcon: Icons.location_on_outlined,
          ),
          const SizedBox(height: 12),
          _TravelTimePicker(
            label: 'Anfahrt',
            minutes: _travelBefore,
            onChanged: (v) => setState(() => _travelBefore = v),
          ),
          _mittelZeile(),
          _pufferZeile(),
          _stoppZeile(),
          _gerechneteZeile(),
          const SizedBox(height: 8),
          _TravelTimePicker(
            label: 'Abfahrt',
            minutes: _travelAfter,
            onChanged: (v) => setState(() => _travelAfter = v),
          ),
          const SizedBox(height: 16),

          // Erledigungszeitraum
          _SectionLabel('Erledigungszeitraum (optional)'),
          _WindowPicker(
            startHour: _windowStartHour,
            endHour: _windowEndHour,
            onChanged: (s, e) => setState(() {
              _windowStartHour = s;
              _windowEndHour = e;
            }),
          ),
          const SizedBox(height: 16),

          // Zeitansatz
          _SectionLabel('Zeitansatz'),
          _DurationPicker(
            minutes: _estimatedMinutes,
            onChanged: (v) => setState(() => _estimatedMinutes = v),
          ),
          const SizedBox(height: 16),

          // Kategorie
          _SectionLabel('Liste'),
          ListenPicker(
            gewaehlt: _liste,
            onChanged: (id) => setState(() => _liste = id),
          ),
          const SizedBox(height: 16),

          // Kategorie
          _SectionLabel('Kategorie'),
          CategoryPicker(
            selected: _category,
            onChanged: (c) => setState(
                () => _category = c ?? CategoryService.fallbackKey),
          ),
          const SizedBox(height: 16),

          // Wiederholung
          _SectionLabel('Wiederholung'),
          _RepeatSelector(
            selected: _repeatType,
            onChanged: (r) => setState(() => _repeatType = r),
          ),
          const SizedBox(height: 16),

          // Fest/Flexibel
          SwitchListTile(
            value: _isFixed,
            onChanged: (v) => setState(() => _isFixed = v),
            title: const Text('Festes Todo (nicht verschiebbar)',
                style: TextStyle(color: AppColors.textPrimary, fontSize: 14)),
            subtitle: const Text(
                'Beim automatischen Zeitplan-Shift wird dieses Todo ignoriert',
                style:
                    TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            activeThumbColor: AppColors.fixedTag,
            tileColor: AppColors.card,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10)),
          ),
          const SizedBox(height: 16),

          // Planungskontext
          _SectionLabel('Planungskontext'),
          _ContextModePicker(
            selected: _contextMode,
            onChanged: (m) => setState(() {
              _contextMode = m;
              if (m != TodoContextMode.categoryEvent &&
                  m != TodoContextMode.opportunistic) {
                _requiredCategory = null;
                _requiredCalendarId = null;
              }
            }),
          ),
          if (_contextMode == TodoContextMode.categoryEvent ||
              _contextMode == TodoContextMode.opportunistic) ...[
            const SizedBox(height: 10),
            // Ohne Beschriftung stand hier eine Reihe Kategorien ohne Frage
            // dazu — und seit der Kalender darunter steht, erst recht.
            const Text('Nur in Terminen dieser Kategorie',
                style:
                    TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            const SizedBox(height: 6),
            CategoryPicker(
              selected: _requiredCategory,
              allowNone: true,
              onChanged: (c) => setState(() => _requiredCategory = c),
            ),
            const SizedBox(height: 10),
            const Text('Nur in Terminen aus diesem Kalender',
                style:
                    TextStyle(color: AppColors.textSecondary, fontSize: 12)),
            const SizedBox(height: 6),
            _KalenderPicker(
              selected: _requiredCalendarId,
              kalender: _kalender,
              onChanged: (id) => setState(() => _requiredCalendarId = id),
            ),
            if (_ausgeblendeteWahl) ...[
              const SizedBox(height: 6),
              const Text(
                  'Dieser Kalender ist ausgeblendet und liefert keine '
                  'Termine — damit findet das To-do keinen Platz.',
                  style: TextStyle(color: AppColors.warning, fontSize: 11)),
            ],
          ],
          const SizedBox(height: 12),
          _SectionLabel('Erlaubte Wochentage'),
          _WeekdayPicker(
            selected: _allowedWeekdays,
            onChanged: (days) => setState(() => _allowedWeekdays = days),
          ),
          const SizedBox(height: 12),
          SwitchListTile(
            value: _daylightMode != DaylightMode.none,
            onChanged: (on) => setState(() =>
                _daylightMode = on ? DaylightMode.gps : DaylightMode.none),
            title: const Text('Nur bei Tageslicht',
                style: TextStyle(color: AppColors.textPrimary, fontSize: 14)),
            subtitle: Text(
              _daylightMode == DaylightMode.gps
                  ? 'GPS-basiert (Sonnenauf-/untergang)'
                  : _daylightMode == DaylightMode.manual
                      ? 'Manuelles Fenster (aus Einstellungen)'
                      : 'Aus',
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 12),
            ),
            activeThumbColor: AppColors.primary,
            tileColor: AppColors.card,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          if (_daylightMode != DaylightMode.none) ...[
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => setState(() => _daylightMode = DaylightMode.gps),
                  child: Text(
                    'GPS',
                    style: TextStyle(
                      color: AppColors.primary,
                      fontWeight: _daylightMode == DaylightMode.gps
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () =>
                      setState(() => _daylightMode = DaylightMode.manual),
                  child: Text(
                    'Manuell',
                    style: TextStyle(
                      color: AppColors.primary,
                      fontWeight: _daylightMode == DaylightMode.manual
                          ? FontWeight.bold
                          : FontWeight.normal,
                    ),
                  ),
                ),
              ],
            ),
          ],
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
        ],
      ),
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

// ── Subwidgets ──────────────────────────────────────────────────────────────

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
  Widget build(BuildContext context) => TextField(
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

class _TravelTimePicker extends StatelessWidget {
  final String label;
  final int? minutes;
  final ValueChanged<int?> onChanged;

  const _TravelTimePicker({
    required this.label,
    required this.minutes,
    required this.onChanged,
  });

  /// `null` ganz vorn: automatisch, also die gerechnete Fahrzeit. `0` heisst
  /// ausdruecklich keine Fahrt und sticht auch eine gerechnete Zahl.
  static const _options = <int?>[null, 0, 5, 10, 15, 20, 30, 45, 60];

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(
          label == 'Anfahrt' ? Icons.directions_car_outlined : Icons.directions_car,
          size: 16,
          color: AppColors.textSecondary,
        ),
        const SizedBox(width: 8),
        Text(label,
            style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
        const SizedBox(width: 12),
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: _options.map((m) {
                final isSelected = minutes == m;
                final lbl = switch (m) {
                  null => 'Auto',
                  0 => 'Keine',
                  _ => '${m}min',
                };
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: GestureDetector(
                    onTap: () => onChanged(m),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primary.withValues(alpha: 0.2)
                            : AppColors.card,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected ? AppColors.primary : AppColors.divider,
                          width: 1,
                        ),
                      ),
                      child: Text(
                        lbl,
                        style: TextStyle(
                          fontSize: 12,
                          color: isSelected ? AppColors.primary : AppColors.textSecondary,
                          fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
      );
}

class _DurationPicker extends StatefulWidget {
  final int minutes;
  final ValueChanged<int> onChanged;

  const _DurationPicker({required this.minutes, required this.onChanged});

  static const _options = [15, 30, 45, 60, 90, 120, 180, 240];

  @override
  State<_DurationPicker> createState() => _DurationPickerState();
}

class _DurationPickerState extends State<_DurationPicker> {
  late TextEditingController _ctrl;

  bool get _isCustom => !_DurationPicker._options.contains(widget.minutes);

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: _isCustom ? '${widget.minutes}' : '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _onCustomSubmit(String val) {
    final parsed = int.tryParse(val.trim());
    if (parsed != null && parsed > 0) widget.onChanged(parsed);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: _DurationPicker._options.map((m) {
            final isSelected = widget.minutes == m;
            final label = m < 60
                ? '${m}min'
                : '${m ~/ 60}h${m % 60 > 0 ? '${m % 60}m' : ''}';
            return ChoiceChip(
              label: Text(label),
              selected: isSelected,
              onSelected: (_) {
                _ctrl.clear();
                widget.onChanged(m);
              },
              selectedColor: AppColors.primary.withValues(alpha: 0.3),
              backgroundColor: AppColors.card,
              labelStyle: TextStyle(
                  color: isSelected ? AppColors.primary : AppColors.textSecondary,
                  fontSize: 13),
              side: BorderSide(
                  color: isSelected ? AppColors.primary : AppColors.divider),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: 140,
          child: TextField(
            controller: _ctrl,
            keyboardType: TextInputType.number,
            style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
            decoration: InputDecoration(
              hintText: 'Eigene Minuten',
              hintStyle: const TextStyle(color: AppColors.textDisabled, fontSize: 13),
              suffixText: 'min',
              suffixStyle: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
              filled: true,
              fillColor: _isCustom
                  ? AppColors.primary.withValues(alpha: 0.12)
                  : AppColors.card,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(
                    color: _isCustom ? AppColors.primary : AppColors.divider),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(
                    color: _isCustom ? AppColors.primary : AppColors.divider),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide:
                    const BorderSide(color: AppColors.primary, width: 1.5),
              ),
            ),
            onSubmitted: _onCustomSubmit,
            onChanged: (v) {
              final parsed = int.tryParse(v.trim());
              if (parsed != null && parsed > 0) widget.onChanged(parsed);
            },
          ),
        ),
      ],
    );
  }
}


class _WindowPicker extends StatelessWidget {
  final int? startHour;
  final int? endHour;
  final void Function(int? start, int? end) onChanged;

  const _WindowPicker({
    required this.startHour,
    required this.endHour,
    required this.onChanged,
  });

  static const _hours = [6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23];

  @override
  Widget build(BuildContext context) {
    final active = startHour != null && endHour != null;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.schedule_outlined, size: 16, color: AppColors.textSecondary),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Nur in bestimmtem Zeitfenster verschieben',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              ),
              Switch(
                value: active,
                onChanged: (v) => onChanged(v ? 8 : null, v ? 22 : null),
                activeThumbColor: AppColors.primary,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
          if (active) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                const Text('Von', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                const SizedBox(width: 8),
                _HourDrop(
                  value: startHour!,
                  options: _hours.where((h) => h < (endHour ?? 24)).toList(),
                  onChanged: (v) => onChanged(v, endHour),
                ),
                const SizedBox(width: 12),
                const Text('Bis', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                const SizedBox(width: 8),
                _HourDrop(
                  value: endHour!,
                  options: _hours.where((h) => h > (startHour ?? 0)).toList(),
                  onChanged: (v) => onChanged(startHour, v),
                ),
                const Text(' Uhr', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _HourDrop extends StatelessWidget {
  final int value;
  final List<int> options;
  final ValueChanged<int> onChanged;

  const _HourDrop({required this.value, required this.options, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.5)),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: options.contains(value) ? value : options.first,
          items: options.map((h) => DropdownMenuItem(
            value: h,
            child: Text('$h:00',
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 13)),
          )).toList(),
          onChanged: (v) { if (v != null) onChanged(v); },
          dropdownColor: AppColors.surface,
          isDense: true,
          style: const TextStyle(color: AppColors.textPrimary),
          iconEnabledColor: AppColors.primary,
        ),
      ),
    );
  }
}

class _RepeatSelector extends StatelessWidget {
  final RepeatType selected;
  final ValueChanged<RepeatType> onChanged;

  const _RepeatSelector({required this.selected, required this.onChanged});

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
              color: isSelected ? AppColors.primary : AppColors.divider),
        );
      }).toList(),
    );
  }
}

// ── Constraint-Widgets ────────────────────────────────────────────────────────

class _ContextModePicker extends StatelessWidget {
  final TodoContextMode selected;
  final ValueChanged<TodoContextMode> onChanged;

  const _ContextModePicker({required this.selected, required this.onChanged});

  static const _labels = {
    TodoContextMode.anyTime: 'Überall',
    TodoContextMode.freeTime: 'Nur frei',
    TodoContextMode.categoryEvent: 'Im Termin',
    TodoContextMode.opportunistic: 'Gelegenheit',
  };

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      children: TodoContextMode.values.map((m) {
        final isSelected = selected == m;
        return ChoiceChip(
          label: Text(_labels[m] ?? m.name),
          selected: isSelected,
          onSelected: (_) => onChanged(m),
          selectedColor: AppColors.primary.withValues(alpha: 0.3),
          backgroundColor: AppColors.card,
          labelStyle: TextStyle(
            color: isSelected ? AppColors.primary : AppColors.textSecondary,
            fontSize: 13,
          ),
          side: BorderSide(
              color: isSelected ? AppColors.primary : AppColors.divider),
        );
      }).toList(),
    );
  }
}


/// Welcher Kalender die Termine stellen darf, in denen das To-do erledigt
/// wird. „Alle Kalender" ist keine Bindung — dann zaehlt nur die Kategorie.
class _KalenderPicker extends StatelessWidget {
  final String? selected;
  final List<IcsSource> kalender;
  final ValueChanged<String?> onChanged;

  const _KalenderPicker({
    required this.selected,
    required this.kalender,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final eintraege = <(String?, String)>[
      (null, 'Alle Kalender'),
      (TravelService.ownCalendarId, 'Eigene Termine'),
      for (final s in kalender) (s.id, s.name),
    ];
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: eintraege.map((e) {
        final (id, label) = e;
        final isSelected = selected == id;
        return ChoiceChip(
          label: Text(label),
          selected: isSelected,
          onSelected: (_) => onChanged(id),
          selectedColor: AppColors.primary.withValues(alpha: 0.3),
          backgroundColor: AppColors.card,
          labelStyle: TextStyle(
            color: isSelected ? AppColors.primary : AppColors.textSecondary,
            fontSize: 13,
          ),
          side: BorderSide(
              color: isSelected ? AppColors.primary : AppColors.divider),
        );
      }).toList(),
    );
  }
}

class _WeekdayPicker extends StatelessWidget {
  final List<int> selected;
  final ValueChanged<List<int>> onChanged;

  const _WeekdayPicker({required this.selected, required this.onChanged});

  static const _labels = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 6,
      children: List.generate(7, (i) {
        final day = i + 1;
        final isOn = selected.isEmpty || selected.contains(day);
        return FilterChip(
          label: Text(_labels[i]),
          selected: isOn,
          onSelected: (on) {
            final next = selected.isEmpty
                ? List.generate(7, (j) => j + 1)
                : List<int>.from(selected);
            if (on) {
              next.add(day);
            } else {
              next.remove(day);
            }
            onChanged(next.length == 7 ? [] : next);
          },
          selectedColor: AppColors.primary.withValues(alpha: 0.3),
          backgroundColor: AppColors.card,
          labelStyle: TextStyle(
            color: isOn ? AppColors.primary : AppColors.textSecondary,
            fontSize: 13,
          ),
          side:
              BorderSide(color: isOn ? AppColors.primary : AppColors.divider),
        );
      }),
    );
  }
}

class _SubTaskEditor extends StatefulWidget {
  final List<SubTask> subTasks;
  final ValueChanged<List<SubTask>> onChanged;

  const _SubTaskEditor({required this.subTasks, required this.onChanged});

  @override
  State<_SubTaskEditor> createState() => _SubTaskEditorState();
}

class _SubTaskEditorState extends State<_SubTaskEditor> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _add() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) return;
    final updated = [
      ...widget.subTasks,
      SubTask(id: _uuid.v4(), title: text),
    ];
    widget.onChanged(updated);
    _ctrl.clear();
  }

  void _remove(String id) {
    widget.onChanged(widget.subTasks.where((s) => s.id != id).toList());
  }

  void _toggleDone(String id) {
    widget.onChanged(widget.subTasks
        .map((s) => s.id == id ? s.copyWith(isDone: !s.isDone) : s)
        .toList());
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...widget.subTasks.map((s) => ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              onTap: () => _toggleDone(s.id),
              leading: Icon(
                s.isDone ? Icons.check_box : Icons.check_box_outline_blank,
                size: 18,
                color: AppColors.textSecondary,
              ),
              title: Text(s.title,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    decoration: s.isDone ? TextDecoration.lineThrough : null,
                  )),
              trailing: IconButton(
                icon: const Icon(Icons.close, size: 16, color: AppColors.textSecondary),
                onPressed: () => _remove(s.id),
              ),
            )),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _ctrl,
                style: const TextStyle(color: AppColors.textPrimary, fontSize: 14),
                decoration: const InputDecoration(
                  hintText: 'Punkt hinzufügen...',
                  hintStyle: TextStyle(color: AppColors.textSecondary),
                  border: InputBorder.none,
                ),
                onSubmitted: (_) => _add(),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add, color: AppColors.primary),
              onPressed: _add,
            ),
          ],
        ),
      ],
    );
  }
}
