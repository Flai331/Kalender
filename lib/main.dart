import 'dart:async';
import 'dart:isolate';
import 'dart:io';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:home_widget/home_widget.dart';
import 'app_colors.dart';
import 'db/app_database.dart';
import 'models/todo.dart';
import 'services/backup_service.dart';
import 'services/departure_reminder_service.dart';
import 'services/fahrtplaner.dart';
import 'services/einladung.dart';
import 'services/feedback_service.dart';
import 'services/listen_service.dart';
import 'services/local_service.dart';
import 'models/calendar_event.dart';
import 'places/place_suggest_screen.dart';
import 'services/place_reminder_service.dart';
import 'services/reminder_service.dart';
import 'services/sperrbildschirm_service.dart';
import 'services/category_service.dart';
import 'services/geraete_schreiber.dart';
import 'services/ics_service.dart';
import 'services/todo_freigabe_service.dart';
import 'services/travel_service.dart';
import 'services/widget_service.dart';
import 'week/week_screen.dart' show WeekScreen, WeekScreenState;
import 'todos/todo_edit_screen.dart';
import 'todos/todo_list_screen.dart';
import 'notes/notes_screen.dart';
import 'reminders/reminders_screen.dart';
import 'settings/settings_screen.dart';
import 'yearly/yearly_planner_screen.dart';
import 'services/stopp_service.dart';

final GlobalKey<NavigatorState> navigatorKey = GlobalKey<NavigatorState>();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Feedback-Service einrichten
  FeedbackService.setNavigatorKey(navigatorKey);

  // Flutter-Fehler abfangen – nur loggen, kein Auto-Dialog (verhindert Loop)
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    FeedbackService.log('FlutterError: ${details.exceptionAsString()}');
  };

  // Dart-Fehler abfangen (Netzwerkfehler ignorieren)
  PlatformDispatcher.instance.onError = (error, stack) {
    final msg = error.toString();
    FeedbackService.log('PlatformError: $msg');
    return true;
  };

  await ReminderService.initialize();
  await ReminderService.requestPermissions();
  ReminderService.onTap = _benachrichtigungAngetippt;
  // Knoepfe der Meldungen (Start, Pause, Fertig) landen zwar fast immer in
  // der Hintergrund-Maschine, aber falls die App doch gefragt wird, soll
  // dasselbe passieren.
  ReminderService.onAktion = SperrbildschirmService.behandeln;

  final db = AppDatabase();
  await LocalService.init(db);
  // An-/Abfahrtszeiten in den Speicher holen, damit TravelService.resolve
  // ohne await auskommt und in build aufgerufen werden kann. Die
  // gerechneten Fahrzeiten gehoeren mit dazu: resolve zieht sie dort heraus.
  await TravelService.load();
  await StoppService.load();
  await TodoFreigabe.load();
  // Der letzte Stand der Abonnements von der Platte: ohne ihn steht die
  // Woche nach jedem Start leer da, bis sie geantwortet haben.
  await IcsService.pufferLaden();
  // In welchen Kalender des Handys geschrieben wird, und was schon
  // drueben steht.
  await GeraeteSchreiber.load();
  await Fahrtplaner.load();

  // Namen und Farben der Kategorien; ohne sie zeigen Termine und Todos nur
  // ihren Schluessel.
  await CategoryService.load();

  // Die Listen der To-dos; ohne sie weiss keine Karte, in welcher Liste sie
  // steht, und die Schublade waere leer.
  await ListenService.laden();

  // Serien-Erinnerungen einplanen. Muss nach LocalService.init laufen.
  // Bewusst nicht awaited: die Fallback-Regel fragt Outlook ab, und
  // outlook_service setzt keinen Timeout — ein hängender Request würde sonst
  // den App-Start blockieren. evaluateAll wirft nicht.
  unawaited(ReminderService.evaluateAll());

  // Vor jedem Termin mit Ortsgruppe melden, damit die App sagen kann,
  // welches Studio offen hat. Wirft nicht.
  unawaited(PlaceReminderService.scheduleAll());

  // Ans Losfahren erinnern. Holt dabei die Abo-Kalender, darum ebenfalls
  // nicht awaited — und ebenfalls ohne zu werfen.
  unawaited(DepartureReminderService.scheduleAll());

  await WidgetService.init();

  // Einmal am Tag einen Stand wegschreiben, bevor etwas passiert. Bewusst
  // nicht awaited: der Start soll nicht darauf warten, und autoSichern
  // meldet Fehler nach innen statt nach oben.
  unawaited(BackupService.autoSichern());

  // Wurde die App ueber eine Benachrichtigung gestartet, kommt der
  // Rueckruf oben nicht — die Nutzlast liegt dann nur in den Startdaten.
  final start = await ReminderService.startPayload();

  runApp(const KalenderApp());

  if (start != null) {
    WidgetsBinding.instance.addPostFrameCallback(
        (_) => _benachrichtigungAngetippt(start));
  }
}

/// Oeffnet den Ortsvorschlag, wenn die angetippte Meldung dazu gehoert.
///
/// Laeuft ueber den NavigatorKey: hier gibt es keinen BuildContext, und die
/// App kann beim Antippen auch gerade erst starten.
Future<void> _benachrichtigungAngetippt(String? payload) async {
  final eventId = PlaceReminderService.eventIdFromPayload(payload);
  if (eventId == null) return;
  try {
    final events = await LocalService.getAllEvents();
    CalendarEvent? termin;
    for (final e in events) {
      if (e.id == eventId) {
        termin = e;
        break;
      }
    }
    // Termin geloescht oder Gruppe entfernt: dann gibt es nichts zu zeigen.
    if (termin == null || (termin.placeGroup ?? '').isEmpty) return;
    final nav = navigatorKey.currentState;
    if (nav == null) return;
    await nav.push(MaterialPageRoute(
        builder: (_) => PlaceSuggestScreen(event: termin!)));
  } catch (e) {
    FeedbackService.log('Ortsvorschlag nicht zu oeffnen: $e');
  }
}

class KalenderApp extends StatelessWidget {
  const KalenderApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Kalender',
      debugShowCheckedModeBanner: false,
      theme: _buildDarkTheme(),
      // Ohne das sind die Datums- und Uhrzeit-Dialoge englisch und die
      // Woche faengt dort am Sonntag an - Flutter nimmt sonst en_US, egal
      // was am Handy eingestellt ist.
      locale: const Locale('de'),
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      supportedLocales: const [Locale('de'), Locale('en')],
      navigatorKey: navigatorKey,
      navigatorObservers: [FeedbackService.screenObserver],
      home: const MainScreen(),
    );
  }

  ThemeData _buildDarkTheme() {
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: AppColors.primary,
        brightness: Brightness.dark,
      ).copyWith(
        surface: AppColors.surface,
        onSurface: AppColors.textPrimary,
      ),
      scaffoldBackgroundColor: AppColors.background,
      cardColor: AppColors.card,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      bottomNavigationBarTheme: const BottomNavigationBarThemeData(
        backgroundColor: AppColors.surface,
        selectedItemColor: AppColors.primary,
        unselectedItemColor: AppColors.textDisabled,
        type: BottomNavigationBarType.fixed,
        elevation: 0,
      ),
      dividerColor: AppColors.divider,
    );
  }
}

// ── Haupt-Navigation ─────────────────────────────────────────────────────────

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<MainScreen> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  int _currentIndex = 0;
  final _weekKey = GlobalKey<WeekScreenState>();

  late final List<Widget> _screens = [
    WeekScreen(key: _weekKey),
    const TodoListScreen(),
    const NotesScreen(),
    const RemindersScreen(),
    const YearlyPlannerScreen(),
    const SettingsScreen(),
  ];

  /// Briefkasten fuer die Knoepfe auf dem Sperrbildschirm.
  ///
  /// Die druecken in einer eigenen Flutter-Maschine; deren Schreibvorgaenge
  /// sieht die Datenbank-Verbindung dieser App nicht. Kommt hier etwas an,
  /// wird alles neu gelesen — sonst faerbt sich der Block im Kalender erst
  /// beim naechsten Oeffnen.
  final ReceivePort _sperrPost = ReceivePort();

  @override
  void initState() {
    super.initState();
    _setupWidgetListener();
    // "Zum Kalender hinzufuegen" aus einer anderen App.
    Einladung.start(navigatorKey);
    IsolateNameServer.removePortNameMapping(
        SperrbildschirmService.portName);
    IsolateNameServer.registerPortWithName(
        _sperrPost.sendPort, SperrbildschirmService.portName);
    _sperrPost.listen((_) {
      if (!mounted) return;
      _weekKey.currentState?.reload();
      unawaited(WidgetService.aktualisieren());
    });
  }

  @override
  void dispose() {
    IsolateNameServer.removePortNameMapping(
        SperrbildschirmService.portName);
    _sperrPost.close();
    super.dispose();
  }

  void _setupWidgetListener() {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    HomeWidget.widgetClicked.listen(_handleWidgetUri);
    // Also handle if app was launched from widget
    HomeWidget.initiallyLaunchedFromHomeWidget().then((uri) {
      if (uri != null) _handleWidgetUri(uri);
    });
  }

  void _handleWidgetUri(Uri? uri) {
    if (uri == null) return;
    if (uri.host == 'toggle-todo') {
      final todoId = uri.queryParameters['todoId'];
      if (todoId != null) _handleWidgetToggle(todoId);
    } else if (uri.host == 'new-todo') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const TodoEditScreen()),
      );
    }
  }

  Future<void> _handleWidgetToggle(String todoId) async {
    final todo = await LocalService.getTodoById(todoId);
    if (todo == null) return;
    final updated = todo.copyWith(
      status: todo.status == TodoStatus.done ? TodoStatus.pending : TodoStatus.done,
      isCompleted: todo.status != TodoStatus.done,
    );
    await LocalService.saveTodo(updated);
    final todayTodos = await LocalService.getTodosForDate(DateTime.now());
    await WidgetService.update(todayTodos: todayTodos);
  }

  void _onTabTap(int i) {
    if (i == 0) _weekKey.currentState?.reload();
    setState(() => _currentIndex = i);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: _screens,
      ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          border: Border(
            top: BorderSide(color: AppColors.divider, width: 0.5),
          ),
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: _onTabTap,
          items: const [
            BottomNavigationBarItem(
              icon: Icon(Icons.calendar_view_week_outlined),
              activeIcon: Icon(Icons.calendar_view_week),
              label: 'Woche',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.checklist_outlined),
              activeIcon: Icon(Icons.checklist),
              label: 'Todos',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.sticky_note_2_outlined),
              activeIcon: Icon(Icons.sticky_note_2),
              label: 'Notizen',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.notifications_outlined),
              activeIcon: Icon(Icons.notifications),
              label: 'Erinnerungen',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.event_repeat_outlined),
              activeIcon: Icon(Icons.event_repeat),
              label: 'Jahresplan',
            ),
            BottomNavigationBarItem(
              icon: Icon(Icons.settings_outlined),
              activeIcon: Icon(Icons.settings),
              label: 'Einstellungen',
            ),
          ],
        ),
      ),
    );
  }
}
