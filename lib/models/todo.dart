import 'package:flutter/material.dart';
import 'calendar_event.dart';

enum TodoStatus { pending, started, paused, done }

class RepeatConfig {
  final int? dayOfWeek;   // 1=Mo ... 7=So
  final int? dayOfMonth;  // 1-31

  RepeatConfig({this.dayOfWeek, this.dayOfMonth});

  Map<String, dynamic> toJson() => {
        'dayOfWeek': dayOfWeek,
        'dayOfMonth': dayOfMonth,
      };

  factory RepeatConfig.fromJson(Map<String, dynamic> json) => RepeatConfig(
        dayOfWeek: json['dayOfWeek'] as int?,
        dayOfMonth: json['dayOfMonth'] as int?,
      );
}

enum TodoContextMode {
  anyTime,        // überall planbar (Standard)
  freeTime,       // nur in freien Slots (kein Event überlappend)
  categoryEvent,  // nur während Events einer bestimmten Kategorie
  opportunistic,  // weich an nächstes passendes Event hängen
}

enum DaylightMode {
  none,    // kein Tageslicht-Filter
  gps,     // Sonnenauf/-untergang per GPS
  manual,  // manuelles Zeitfenster (dueWindowStartHour/EndHour)
}

class SubTask {
  final String id;
  final String title;
  final bool isDone;

  SubTask({required this.id, required this.title, this.isDone = false});

  SubTask copyWith({String? id, String? title, bool? isDone}) =>
      SubTask(id: id ?? this.id, title: title ?? this.title, isDone: isDone ?? this.isDone);

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'isDone': isDone};

  factory SubTask.fromJson(Map<String, dynamic> json) => SubTask(
        id: json['id'] as String,
        title: json['title'] as String,
        isDone: json['isDone'] as bool? ?? false,
      );
}

class Todo {
  final String id;
  final String title;
  final String description;
  final int estimatedMinutes;
  final bool isCompleted;
  final DateTime? scheduledDate;
  final int? scheduledStartHour;
  final int? scheduledStartMinute;
  final RepeatType repeatType;
  final RepeatConfig? repeatConfig;
  final bool isFixed;
  final TodoStatus status;
  final DateTime? actualStart;
  final DateTime? actualEnd;
  final int pausedMinutes;
  final DateTime? pauseStart;
  final String category;

  /// Die Liste, in der das To-do steht — wie bei Microsoft To Do gehoert es
  /// in genau eine. `null` heisst Standardliste („Aufgaben"): so steht alles
  /// da, was es vor den Listen schon gab, und nichts verschwindet.
  final String? listeId;

  final DateTime createdAt;
  final String? outlookTaskId;  // Microsoft To Do Task ID
  final String? outlookListId;  // Microsoft To Do List ID
  final String? address;

  /// Was gerade gilt — aufgeloest, nicht gespeichert.
  ///
  /// Hier steht die gerechnete Fahrzeit, wenn es eine gibt, sonst das
  /// Eingestellte. Gespeichert wird nur [travelBeforeOverride]; sonst fror
  /// die erste Rechnung ihre Zahl im To-do ein.
  final int travelMinutesBefore;
  final int travelMinutesAfter;

  /// Was der Mensch eingestellt hat: `null` heisst **automatisch** (nimm,
  /// was gerechnet wurde), `0` heisst ausdruecklich **keine** Fahrt, sonst
  /// die Minuten. Genau dieser Unterschied fehlte bisher — ein To-do konnte
  /// „keine Angabe" nicht von „keine Zeit" unterscheiden.
  final int? travelBeforeOverride;
  final int? travelAfterOverride;
  final int? dueWindowStartHour; // früheste Startzeit (z.B. 8)
  final int? dueWindowEndHour;   // späteste Endzeit (z.B. 22)
  final TodoContextMode contextMode;
  final String? requiredCategory;   // für categoryEvent + opportunistic

  /// Der Kalender, in dessen Terminen dieses To-do erledigt werden darf.
  ///
  /// Die Id ist die eines Abonnements, oder `'app'` fuer die eigenen Termine
  /// ([TravelService.ownCalendarId]) — dieselbe Id, unter der ein Kalender
  /// seine An- und Abfahrtszeiten hat. `null` heisst: der Kalender ist
  /// gleichgueltig, nur die Kategorie zaehlt (so war es immer).
  ///
  /// Gilt wie [requiredCategory] nur bei `categoryEvent` und
  /// `opportunistic`. Beides zusammen verengt: Termin aus **diesem**
  /// Kalender **und** mit dieser Kategorie.
  final String? requiredCalendarId;
  final List<int>? allowedWeekdays;        // null=alle; [1..5]=Mo-Fr (1=Mo,7=So)
  final DaylightMode daylightMode;
  final List<SubTask> subTasks;
  final List<int> durationHistory; // actual minutes per completion, max 10

  Todo({
    required this.id,
    required this.title,
    this.description = '',
    this.estimatedMinutes = 30,
    this.isCompleted = false,
    this.scheduledDate,
    this.scheduledStartHour,
    this.scheduledStartMinute,
    this.repeatType = RepeatType.none,
    this.repeatConfig,
    this.isFixed = false,
    this.status = TodoStatus.pending,
    this.actualStart,
    this.actualEnd,
    this.pausedMinutes = 0,
    this.pauseStart,
    this.category = 'personal',
    this.listeId,
    required this.createdAt,
    this.outlookTaskId,
    this.outlookListId,
    this.address,
    this.travelMinutesBefore = 0,
    this.travelMinutesAfter = 0,
    this.travelBeforeOverride,
    this.travelAfterOverride,
    this.dueWindowStartHour,
    this.dueWindowEndHour,
    this.contextMode = TodoContextMode.anyTime,
    this.requiredCategory,
    this.requiredCalendarId,
    this.allowedWeekdays,
    this.daylightMode = DaylightMode.none,
    this.subTasks = const [],
    this.durationHistory = const [],
  });

  bool get isScheduled => scheduledDate != null;

  TimeOfDay? get scheduledStartTime {
    if (scheduledStartHour == null || scheduledStartMinute == null) return null;
    return TimeOfDay(hour: scheduledStartHour!, minute: scheduledStartMinute!);
  }

  DateTime? get scheduledEndTime {
    if (scheduledDate == null || scheduledStartHour == null) return null;
    final start = DateTime(
      scheduledDate!.year,
      scheduledDate!.month,
      scheduledDate!.day,
      scheduledStartHour!,
      scheduledStartMinute ?? 0,
    );
    return start.add(Duration(minutes: estimatedMinutes));
  }

  int get timeSavedMinutes {
    if (status != TodoStatus.done || actualEnd == null || scheduledEndTime == null) {
      return 0;
    }
    final diff = scheduledEndTime!.difference(actualEnd!).inMinutes - pausedMinutes;
    return diff > 0 ? diff : 0;
  }

  static const Object _unset = Object();

  /// Abgehakt. `isCompleted` muss mitlaufen: danach richtet sich, ob das
  /// To-do noch in der Leiste und im Homescreen-Widget auftaucht.
  Todo markDone(DateTime now) =>
      copyWith(status: TodoStatus.done, actualEnd: now, isCompleted: true);

  /// Wieder offen. Ohne `isCompleted: false` bliebe es aus der Leiste
  /// verschwunden, obwohl es nicht mehr als erledigt gilt.
  Todo reopen() => copyWith(
        status: TodoStatus.pending,
        isCompleted: false,
        actualStart: null,
        actualEnd: null,
      );

  Todo copyWith({
    String? id,
    String? title,
    String? description,
    int? estimatedMinutes,
    bool? isCompleted,
    Object? scheduledDate = _unset,
    Object? scheduledStartHour = _unset,
    Object? scheduledStartMinute = _unset,
    RepeatType? repeatType,
    Object? repeatConfig = _unset,
    bool? isFixed,
    TodoStatus? status,
    Object? actualStart = _unset,
    Object? actualEnd = _unset,
    int? pausedMinutes,
    Object? pauseStart = _unset,
    String? category,
    Object? listeId = _unset,
    DateTime? createdAt,
    Object? outlookTaskId = _unset,
    Object? outlookListId = _unset,
    Object? address = _unset,
    int? travelMinutesBefore,
    int? travelMinutesAfter,
    Object? travelBeforeOverride = _unset,
    Object? travelAfterOverride = _unset,
    Object? dueWindowStartHour = _unset,
    Object? dueWindowEndHour = _unset,
    TodoContextMode? contextMode,
    Object? requiredCategory = _unset,
    Object? requiredCalendarId = _unset,
    Object? allowedWeekdays = _unset,
    DaylightMode? daylightMode,
    List<SubTask>? subTasks,
    List<int>? durationHistory,
  }) {
    return Todo(
      id: id ?? this.id,
      title: title ?? this.title,
      description: description ?? this.description,
      estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
      isCompleted: isCompleted ?? this.isCompleted,
      scheduledDate: scheduledDate == _unset ? this.scheduledDate : scheduledDate as DateTime?,
      scheduledStartHour: scheduledStartHour == _unset ? this.scheduledStartHour : scheduledStartHour as int?,
      scheduledStartMinute: scheduledStartMinute == _unset ? this.scheduledStartMinute : scheduledStartMinute as int?,
      repeatType: repeatType ?? this.repeatType,
      repeatConfig: repeatConfig == _unset ? this.repeatConfig : repeatConfig as RepeatConfig?,
      isFixed: isFixed ?? this.isFixed,
      status: status ?? this.status,
      actualStart: actualStart == _unset ? this.actualStart : actualStart as DateTime?,
      actualEnd: actualEnd == _unset ? this.actualEnd : actualEnd as DateTime?,
      pausedMinutes: pausedMinutes ?? this.pausedMinutes,
      pauseStart: pauseStart == _unset ? this.pauseStart : pauseStart as DateTime?,
      category: category ?? this.category,
      listeId: listeId == _unset ? this.listeId : listeId as String?,
      createdAt: createdAt ?? this.createdAt,
      outlookTaskId: outlookTaskId == _unset ? this.outlookTaskId : outlookTaskId as String?,
      outlookListId: outlookListId == _unset ? this.outlookListId : outlookListId as String?,
      address: address == _unset ? this.address : address as String?,
      travelMinutesBefore: travelMinutesBefore ?? this.travelMinutesBefore,
      travelMinutesAfter: travelMinutesAfter ?? this.travelMinutesAfter,
      travelBeforeOverride: travelBeforeOverride == _unset
          ? this.travelBeforeOverride
          : travelBeforeOverride as int?,
      travelAfterOverride: travelAfterOverride == _unset
          ? this.travelAfterOverride
          : travelAfterOverride as int?,
      dueWindowStartHour: dueWindowStartHour == _unset ? this.dueWindowStartHour : dueWindowStartHour as int?,
      dueWindowEndHour: dueWindowEndHour == _unset ? this.dueWindowEndHour : dueWindowEndHour as int?,
      contextMode: contextMode ?? this.contextMode,
      requiredCategory: requiredCategory == _unset ? this.requiredCategory : requiredCategory as String?,
      requiredCalendarId: requiredCalendarId == _unset ? this.requiredCalendarId : requiredCalendarId as String?,
      allowedWeekdays: allowedWeekdays == _unset ? this.allowedWeekdays : allowedWeekdays as List<int>?,
      daylightMode: daylightMode ?? this.daylightMode,
      subTasks: subTasks ?? this.subTasks,
      durationHistory: durationHistory ?? this.durationHistory,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'description': description,
        'estimatedMinutes': estimatedMinutes,
        'isCompleted': isCompleted,
        'scheduledDate': scheduledDate?.toUtc().toIso8601String(),
        'scheduledStartHour': scheduledStartHour,
        'scheduledStartMinute': scheduledStartMinute,
        'repeatType': repeatType.name,
        'repeatConfig': repeatConfig?.toJson(),
        'isFixed': isFixed,
        'status': status.name,
        'actualStart': actualStart?.toUtc().toIso8601String(),
        'actualEnd': actualEnd?.toUtc().toIso8601String(),
        'pausedMinutes': pausedMinutes,
        'pauseStart': pauseStart?.toUtc().toIso8601String(),
        'category': category,
        'listeId': listeId,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'outlookTaskId': outlookTaskId,
        'outlookListId': outlookListId,
        'address': address,
        'travelBeforeOverride': travelBeforeOverride,
        'travelAfterOverride': travelAfterOverride,
        'dueWindowStartHour': dueWindowStartHour,
        'dueWindowEndHour': dueWindowEndHour,
        'contextMode': contextMode.name,
        'requiredCategory': requiredCategory,
        'requiredCalendarId': requiredCalendarId,
        'allowedWeekdays': allowedWeekdays,
        'daylightMode': daylightMode.name,
        'subTasks': subTasks.map((s) => s.toJson()).toList(),
        'durationHistory': durationHistory,
      };

  /// Das Eingestellte, aus neuem oder altem Feld.
  ///
  /// Frueher stand die Zahl selbst unter `travelMinutesBefore`, und `0` war
  /// die unberuehrte Vorgabe — kein ausdrueckliches „Keine". Wuerde sie als
  /// solches gelesen, bekaeme kein einziges altes To-do je eine gerechnete
  /// Fahrzeit. Darum wird die alte 0 zu `null` (automatisch); wer wirklich
  /// keine Fahrt will, stellt sie im Formular neu ein.
  static int? _eingestellt(
      Map<String, dynamic> json, String neu, String alt) {
    if (json.containsKey(neu)) return json[neu] as int?;
    final wert = json[alt] as int?;
    return (wert == null || wert == 0) ? null : wert;
  }

  factory Todo.fromJson(Map<String, dynamic> json) => Todo(
        id: json['id'] as String,
        title: json['title'] as String,
        description: json['description'] as String? ?? '',
        estimatedMinutes: json['estimatedMinutes'] as int? ?? 30,
        isCompleted: json['isCompleted'] as bool? ?? false,
        scheduledDate: json['scheduledDate'] != null
            ? DateTime.parse(json['scheduledDate'] as String).toLocal()
            : null,
        scheduledStartHour: json['scheduledStartHour'] as int?,
        scheduledStartMinute: json['scheduledStartMinute'] as int?,
        repeatType: RepeatType.values.firstWhere(
          (e) => e.name == json['repeatType'],
          orElse: () => RepeatType.none,
        ),
        repeatConfig: json['repeatConfig'] != null
            ? RepeatConfig.fromJson(json['repeatConfig'] as Map<String, dynamic>)
            : null,
        isFixed: json['isFixed'] as bool? ?? false,
        status: TodoStatus.values.firstWhere(
          (e) => e.name == json['status'],
          orElse: () => TodoStatus.pending,
        ),
        actualStart: json['actualStart'] != null
            ? DateTime.parse(json['actualStart'] as String).toLocal()
            : null,
        actualEnd: json['actualEnd'] != null
            ? DateTime.parse(json['actualEnd'] as String).toLocal()
            : null,
        pausedMinutes: json['pausedMinutes'] as int? ?? 0,
        pauseStart: json['pauseStart'] != null
            ? DateTime.parse(json['pauseStart'] as String).toLocal()
            : null,
        category: json['category'] as String? ?? 'personal',
        listeId: json['listeId'] as String?,
        createdAt: json['createdAt'] != null
            ? DateTime.parse(json['createdAt'] as String).toLocal()
            : DateTime.now(),
        outlookTaskId: json['outlookTaskId'] as String?,
        outlookListId: json['outlookListId'] as String?,
        address: json['address'] as String?,
        travelBeforeOverride:
            _eingestellt(json, 'travelBeforeOverride', 'travelMinutesBefore'),
        travelAfterOverride:
            _eingestellt(json, 'travelAfterOverride', 'travelMinutesAfter'),
        // Ohne Aufloesung gilt das Eingestellte. So zeigt ein To-do, das
        // irgendwo ohne TravelService.resolveTodo durchrutscht, weiter die
        // Zahl des Menschen statt einer 0.
        travelMinutesBefore:
            _eingestellt(json, 'travelBeforeOverride', 'travelMinutesBefore') ??
                0,
        travelMinutesAfter:
            _eingestellt(json, 'travelAfterOverride', 'travelMinutesAfter') ??
                0,
        dueWindowStartHour: json['dueWindowStartHour'] as int?,
        dueWindowEndHour: json['dueWindowEndHour'] as int?,
        contextMode: TodoContextMode.values.firstWhere(
          (e) => e.name == json['contextMode'],
          orElse: () => TodoContextMode.anyTime,
        ),
        requiredCategory: json['requiredCategory'] as String?,
        requiredCalendarId: json['requiredCalendarId'] as String?,
        allowedWeekdays: (json['allowedWeekdays'] as List<dynamic>?)
            ?.map((e) => (e as num).toInt())
            .toList(),
        daylightMode: DaylightMode.values.firstWhere(
          (e) => e.name == json['daylightMode'],
          orElse: () => DaylightMode.none,
        ),
        subTasks: (json['subTasks'] as List<dynamic>?)
            ?.map((e) => SubTask.fromJson(e as Map<String, dynamic>))
            .toList() ?? [],
        durationHistory: (json['durationHistory'] as List<dynamic>?)
            ?.map((e) => (e as num).toInt())
            .toList() ?? [],
      );
}
