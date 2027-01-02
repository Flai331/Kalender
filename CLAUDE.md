# Kalender-App – Entwicklungsnotizen

## Fehleranalyse & Code-Überprüfung

1. Kritische Fehler (Sicherheit, Crashes) immer zuerst
2. Jeden Fehler mit Zeile, Erklärung und Fix ausgeben
3. Optimierungen mit Aufwand/Nutzen-Bewertung versehen
4. Abschluss: Gesamtbewertung 1–10 + Top-3-Maßnahmen
5. Vorher/Nachher-Beispiele für alle Vorschläge


## Architektur

Flutter-App, rein lokal: alle Daten liegen in einer SQLite-Datei auf dem
Gerät (drift). Kein Server, kein Konto. Hauptbereiche:
- `lib/week/` – Kalender (week_screen.dart, week_day_column.dart, event_block.dart, month_grid.dart)
- `lib/todos/` – Todo-Verwaltung (todo_list_screen, todo_edit_screen, todo_status_dialog)
- `lib/models/` – Datenmodelle (todo.dart, calendar_event.dart, ics_source.dart)
- `lib/settings/` – Einstellungsscreen

## Features

### Wochenansicht (week_screen.dart)
- Drei Ansichten in einem Screen: `CalendarView.tag | woche | monat`.
  Umgeschaltet wird über das Menü in der Titelzeile, geblättert über die
  Pfeile **oder durch Wischen** (`_onSwipe`, Schwelle 120 px/s). Ein Schritt
  ist je nach Ansicht ein Tag, eine Woche oder ein Monat (`_navigate`)
- **Welcher Tag beim Umschalten gilt** (`_anchorDay`): aus dem Monat der
  gewählte Tag, aus der Woche `_tagDerWoche` — **heute**, wenn heute in der
  gezeigten Woche liegt, sonst der **Montag** dieser Woche. Wer in dieser
  Woche steht, meint meistens heute; wer geblättert hat, meint den Anfang
  der Woche, die er sieht, und nicht einen Tag, der dort nicht vorkommt
- `_visibleStart` / `_visibleEnd` sind der Zeitraum der aktuellen Ansicht.
  Streams (`_initStreams`) und ICS-Laden (`_loadIcsEvents`) hängen daran —
  die Monatsansicht braucht mehr als eine Woche
- **Aktualisieren von Hand** (`_aktualisieren`, Kreispfeil in der Titelzeile):
  wirft den Abo-Puffer weg (`IcsService.pufferLeeren()` — ohne das gälte ein
  Abruf 15 Minuten weiter), holt die Abos neu, setzt die Streams neu auf und
  stößt `DepartureReminderService.scheduleAll()` an; daran hängen die
  Fahrzeiten. Während des Abrufs steht ein Kringel im Knopf, ein zweites
  Tippen prallt ab (`_aktualisiertGerade`).
  **Und er sagt, was herauskam.** `IcsService.abrufen()` gibt neben den
  Terminen die Kalender zurück, die nicht geantwortet haben (`Abruf.fehler`).
  Beim normalen Zeichnen verschluckt `fetchEvents()` das weiterhin — der alte
  Stand bleibt besser stehen, als dass die Woche leer wirkt. Wer aber selbst
  getippt hat, bekommt „Keine Antwort von: Dienstplan". In der Meldung steht
  nur der **Name** oder der Host, nie der Pfad: in einer Abo-Adresse steckt
  oft ein Geheimnis.
  Was ein stummer Kalender zuletzt hergab, bleibt dabei stehen
  (`_loadIcsEvents` nimmt die alten Termine dieser Quelle mit) — sonst leerte
  ein Netz-Aussetzer den Dienstplan, und das sieht genauso aus wie „heute
  nichts vor".
- Tage **nie** mit `Duration(days: n)` rechnen, sondern mit `addDays` aus
  `month_grid.dart` (`DateTime(y, m, d + n)`). In der Nacht der Zeitumstellung
  hat ein Tag 23 oder 25 Stunden, `.add(Duration(days: 1))` landet dann wieder
  im selben Tag
- `_getWeekStart` normalisiert auf Mitternacht, sonst fehlen beim Öffnen am
  Nachmittag die Termine von heute morgen
- Monatsraster (`month_grid.dart`): immer ganze Wochen Mo–So, je Termin ein
  farbiger Balken (`monthEntryColor`: Kalenderfarbe sticht Kategorie),
  Tippen auf einen Tag öffnet die Tagesansicht
- `_endHour = 24` — 23:00-Zeile sichtbar (nicht 23!)
- `_baseHourHeight` — veränderlich (nicht const), für Zoom
- Ctrl+Scroll = Zoom (Faktor 0.88/1.12, clamp 30–300 px/h)
  - `HardwareKeyboard.instance.addHandler(_onKey)` in initState, removeHandler in dispose
  - `_isCtrlPressed` → `NeverScrollableScrollPhysics()` blockiert Scrollen während Zoom
  - **Wichtig:** Listener muss INNEN in SingleChildScrollView (nicht außen!), sonst gewinnt ScrollView beim PointerSignalResolver
- Zeitachse (`_TimeAxis`): Unterteilungen abhängig von hourHeight (≥90→30min, ≥180→15min, ≥360→5min)
- Jetzt-Linie (`_NowLine`): LayoutBuilder muss Stack zurückgeben (nicht direkt Positioned — Positioned braucht Stack-Parent)
- Mehrtägige Events/Todos: overlap-basiertes Filtern (`startTime.isBefore(dayEnd) && endTime.isAfter(dayStart)`) + Clipping in Spalte
- Auto-Shift (`_autoShiftOverdueTodos`): nach Shift `setState(() => _initStreams())` für sofortiges UI-Update

### To-do abhaken (event_block.dart)
- Der Haken im Block hakt mit einem Tipp ab, ein zweiter macht wieder auf.
  `Todo.markDone()` / `Todo.reopen()` — `reopen()` setzt **auch**
  `isCompleted: false`, sonst bleibt das To-do aus der Todo-Leiste und dem
  Homescreen-Widget verschwunden (beide filtern darauf)
- Der Platz entscheidet, wo der Haken sitzt: eine Tagesspalte der
  Wochenansicht ist am Handy nur ~52 px breit. In der Titelzeile blieben dort
  17 px Titel übrig. Also: breit (≥64 px) → Haken in der Titelzeile; schmal
  und ≥44 px hoch → eigene Zeile darunter, Uhrzeit weicht; schmal und kurz →
  gar kein Haken, es bleibt beim Status-Dialog
- Ohne Verschiebung des Zeitplans zeigt das Abhaken ein "Rückgängig"; mit
  Verschiebung nicht — die Folgetermine sind mitgewandert, ein halbes Zurück
  wäre schlimmer als keins
- `height: 1.15` an Titel und Uhrzeit: das Theme gibt 1.43 vor, womit die
  Titelzeile 17 px hoch war und im 20-Minuten-Block (15 px) unten abgeschnitten
  wurde — unsichtbar, weil `clipBehavior: Clip.hardEdge` sauber abschneidet

### Kalender-Abos (settings_screen.dart)
- Der Schalter je Zeile blendet den Kalender **ein und aus**
  (`IcsSource.visible`). Ausgeblendet wird er gar nicht erst geholt
  (`IcsService.fetchEvents`), bleibt aber mit Farbe und Einstellungen stehen.
  Bis 11/2026 hing an dieser Stelle `allowTodoDrop` — eine Einstellung, die
  nur ein Tooltip erklärte, den man am Handy nie sieht
- Farbe und "Todos hineinziehen" sitzen im Dialog hinter dem Namen
  (`_openCalendarOptions`). „Todos hineinziehen" ist seit 12/2026 nur noch
  die **Vorgabe**: einzelne Termine können abweichen, siehe „Wer darf in
  einen Termin hinein"
- Neue Felder in `IcsSource` brauchen in `fromJson` einen Vorgabewert, der
  den Altbestand richtig stellt (`visible: … ?? true`)
- Der dritte Knopf „Handy" nimmt die **Kalender des Geräts** auf. Sie sind
  danach ganz normale Zeilen in derselben Liste — siehe „Die Kalender des
  Handys"

### Wochennotizen (notes_screen.dart)
- Wochenziele sind **abhakbar** (`WeekGoal{text, done}`). Vorher stand dort
  ein totes "○"-Zeichen, das wie ein Kästchen aussah
- Der Haken speichert **sofort und still** (`_save(still: true)`) — und nimmt
  den gerade getippten Text mit, damit nichts verloren geht
- `WeekGoal.fromJson` nimmt auch eine blanke Zeichenkette: so lagen die Ziele
  bis 11/2026 in der Datenbank

### Auto-Shift-Logik
Verschiebt überfällige pending Todos automatisch nach vorne:
- **Fahrtzeiten**: `blockStart = scheduledStart - travelBefore`, `blockEnd = scheduledStart + estimatedMinutes + travelAfter`
- **Trigger**: `blockStart < nowMinutes`
- **Cascade-Stop**: gestartete/pausierte Todos werden nicht verschoben, setzen aber `runningMin = max(runningMin, blockEnd)` und resetten `shifted = false` → nachfolgende Todos werden nicht mehr gecascadet
- **Lücken erhalten**: Originalabstand zwischen pending Todos bleibt erhalten
- **Kalendereinträge überspringen**: `Nachholen.hinterTermine()` findet freie Zeitfenster
- **Jetzt-Kante**: der Shift legt nichts vor `Nachholen.fruehestens(jetzt)` —
  fünf Minuten vor der aktuellen Uhrzeit, siehe *Liegengebliebenes nachholen*

### Drag & Drop
- `LongPressDraggable` + `DragTarget`
- Während Drag: blaue Pill über Block zeigt "HH:MM – HH:MM" (via `currentTimeNotifier` + `ValueListenableBuilder`)
- `SnapState`: globale Klasse mit `snapNotifier`, `currentTimeNotifier`, `isDraggingNotifier`
- Im Raster liegt dabei ein gestrichelter Platzhalter an der Stelle, an der losgelassen wird → **Einfüge-Vorschau** (eigener Abschnitt unten)

### EventBlock (event_block.dart)
- `clipBehavior: Clip.hardEdge` — kein Overflow-Banner
- Zeitanzeige wenn `height >= 36`: "HH:MM – HH:MM" unter dem Titel
- Todos über Mitternacht: `(eh % 24)` für korrekte Endzeit (nicht 24:05 sondern 00:05)

### Todo-Modell (models/todo.dart)
- `dueWindowStartHour: int?`, `dueWindowEndHour: int?` — Erledigungszeitraum
- `requiredCategory: String?`, `requiredCalendarId: String?` — die Bindung an
  einen Termin (siehe „Nur im Termin")
- `listeId: String?` — die Liste, in der es steht (siehe „Listen und Ordner
  für To-dos"); `null` heisst Standardliste
- In copyWith (_unset-Pattern), toJson, fromJson

### Todo bearbeiten
- Status-Dialog: Chip "Bearbeiten" → `Navigator.pop(context, 'edit')`
- week_screen.dart + todo_list_screen.dart: `case 'edit' → Navigator.push(TodoEditScreen(todo: todo))`
- Todo-Edit-Screen: `_WindowPicker` + `_HourDrop` für Erledigungszeitraum (Von/Bis Dropdowns)

### Todo-Status-Dialog (todo_status_dialog.dart)
- `_timeInfo()`: zeigt "HH:MM – HH:MM · N Min" wenn scheduledStartHour gesetzt, sonst "N Min geplant"

## Ausgeblendete Termine zurückholen

„Ausblenden" an einem Abo- oder Handy-Termin **löscht drüben nichts**: es
merkt sich nur die Kennung in `IcsService.overriddenKey`
(`overridden_ics_ids`). Sie wieder zu vergessen reicht, damit der Termin
beim nächsten Lesen wieder dasteht.

- Direkt nach dem Ausblenden: **„Rückgängig"** in der Schnellmeldung
  (5 Sekunden)
- Später: **Einstellungen → „Ausgeblendete Termine"** mit Anzahl, Liste,
  „Wieder zeigen" je Termin und „Alle wieder zeigen"
- Den **Titel** gibt es dort nur, solange der Termin noch im
  Viertelstunden-Puffer liegt; ein längst vergangener steht nur mit seiner
  Kennung da. Zurückholen geht trotzdem
- `WeekScreenState._loadOverrides()` **ersetzt** die Liste, statt sie zu
  ergänzen, und `reload()` ruft es auf — sonst bliebe ein in den
  Einstellungen zurückgeholter Termin weg, bis die App neu startet. Der
  Wechsel auf die Wochenansicht ruft `reload()` schon immer
- `IcsService.wiederZeigen(id)` / `alleWiederZeigen()` schreiben die Liste;
  der Schlüssel liegt im `IcsService`, weil auch die Abfahrt-Erinnerung ihn
  braucht

Tests: `test/ausgeblendet_test.dart` (4).

## „Zum Kalender hinzufügen" aus einer anderen App (`services/einladung.dart`)

Die Bahn-App, eine Mail mit `.ics`, ein Veranstaltungsplan: alle schicken
dieselbe Absicht los, und Android fragt, welche App sie bekommt. Damit die
eigene dort überhaupt in der Auswahl steht (neben Outlook und dem
Google-Kalender), meldet das Manifest an:

- `ACTION_INSERT` **und** `ACTION_INSERT_OR_EDIT` mit dem Typ
  `vnd.android.cursor.dir/event` — ohne den Typ fragt Android gar nicht
  erst. Zeiten kommen in `CalendarContract.EXTRA_EVENT_BEGIN_TIME` /
  `EXTRA_EVENT_END_TIME`, der Rest in `Events.TITLE`, `EVENT_LOCATION`,
  `DESCRIPTION`
- `ACTION_VIEW` und `ACTION_SEND` mit `text/calendar` für `.ics`-Dateien.
  `MainActivity.icsText()` liest den Strom, `IcsService.ausText()` macht
  Termine daraus — dieselbe Rechnung wie bei den Abos

**Der kalte Start ist der Fallstrick.** Beim ersten Öffnen läuft
`configureFlutterEngine`, **bevor** Dart seinen Empfänger gesetzt hat.
Darum merkt sich `MainActivity` die Einladung *und* schickt sie sofort los;
gelöscht wird sie erst, wenn Dart den Empfang bestätigt
(`MethodChannel.Result.success`). Dart fragt beim Start zusätzlich einmal
mit `offene` nach. `onNewIntent` deckt den Fall ab, dass die App schon
läuft.

**Gespeichert wird nichts von selbst.** Das Formular geht ausgefüllt auf
(`EventEditScreen(vorlage: ...)`); wer nicht speichert, hat nichts angelegt.
`vorlage` ist bewusst nicht `event`: mit `event` würde ein Termin
geändert, den es gar nicht gibt. Alles, was an einem *gespeicherten* Termin
hängt (Fahrzeiten, Ziel-Kalender, To-do-Freigabe), liest `initState`
weiter aus `widget.event`, nicht aus der Vorlage.

Tests: `test/einladung_test.dart` (7).

**Eine .ics-Datei von Hand öffnen.** Damit „Kalender" in der Auswahl steht
und sich als **Immer**-App einstellen lässt, reicht `text/calendar` nicht:

- Dazu `text/x-vcalendar`, `application/ics`, `application/x-ics` — kaum
  ein Dienst schickt denselben Typ
- Und ein zweiter Filter **nach der Endung** (`pathPattern` `.*\\.ics` in
  mehreren Punkt-Stufen, Schemata `content` und `file`, Typ `*/*`): ein
  Browser-Download gibt oft gar keinen Typ mit. Ohne Auswahl gibt es auch
  kein „Immer"
- Ein `content://`-Verweis ohne Dateinamen im Pfad bleibt übrig: da zählt
  nur der Typ, den der Anbieter meldet
- Das „Immer" selbst gibt Android, nicht die App — und nur, wenn die
  andere App die Auswahl dem System überlässt (nicht mit
  `Intent.createChooser`)

**Mehrere Termine in einer Datei** (Export statt Einladung): `termineAus`
liest alle, und `_oeffne` fragt dann „Alle übernehmen" oder „Nur den
ersten". Übernommen wird mit `adoptedAsOwn` (neue Kennung, Quelle `app`),
sonst wären die übrigen stillschweigend weg.

## An- und Abfahrt im Blatt zum Termin (`week/fahrzeit_zeile.dart`)

Im Blatt stand bisher nur, wann der Termin anfängt. Dass davor zwanzig
Minuten Fahrt eingeplant sind, sah man erst beim Drücken von
„An-/Abfahrt" — oder gar nicht. `FahrzeitZeile` steht jetzt in **beiden**
Blättern (eigener Termin und importierter).

- Sie zeigt die **geltenden** Minuten, also die schon aufgelösten
  (`TravelService.resolveAll` läuft in `_eventsForDay`, bevor der Termin
  irgendwo landet)
- Dazu die **Herkunft**, denn eine Zahl aus der Vorgabe eines Kalenders
  ändert man woanders als eine, die an diesem einen Termin hängt:
  `gerechnet` › `fuer diesen Termin` › `fuer die ganze Serie` ›
  `Vorgabe: <Kalender>` — dieselbe Reihenfolge, in der `resolve()` wählt
- Beide Seiten 0 → „Keine An-/Abfahrt". Bei `infoOnly` gar nichts: dorthin
  fährt man nicht hin
- **Fallstrick:** der Serien-Schlüssel heißt `ics:<uid>`, nicht `<uid>` —
  `seriesKeyOf()` setzt das Präfix selbst

Dieselbe Datei rechnet auch die **Beschriftung** mit Losfahren und
Rückkunft (`FahrzeitZeile.zeitLabel`, mit `mitDatum:` für das Blatt zum
importierten Termin, wo auch der Tag dabeisteht). Beide Blätter nehmen
sie; das Blatt zum eigenen Termin rechnete vorher auf Minuten seit
Mitternacht und schrieb vor einem Termin um 00:10 mit zwanzig Minuten
Anfahrt „00:10" statt „23:50".

### Dasselbe im Blatt zum To-do (`FahrzeitZeileTodo`)

Gerechnet wurde für ein geplantes To-do mit Adresse schon immer: es steht
in `Fahrtplaner.kandidaten`, der Wecker zum Losfahren kennt es, und in der
Woche bekommt es denselben grauen Fahrtbalken. Nur das **Blatt** schwieg
dazu — dort stand allein „12:45 – 13:00 · 15 Min", und wann man dafür
losmuss, war die eine Zahl, die niemand sah.

`FahrzeitZeileTodo` in derselben Datei macht daraus dasselbe Bild wie beim
Termin: `zeitLabel` (Losfahren über, Rückkunft unter dem Zeitraum, die
Dauer bleibt in der mittleren Zeile) und `text` darunter. Unterschiede:

- Die **Herkunft** kennt nur zwei Stufen, `gerechnet` › `für dieses
  To-do` › `Vorgabe`: ein To-do hängt an keiner Serie und an keinem
  fremden Kalender
- Beide Helfer lösen **selbst** auf (`TravelService.resolveTodo`), denn
  nicht jede Liste reicht ein aufgelöstes To-do ins Blatt
- Ohne Adresse und ohne Platz im Tag bleibt der alte Satz stehen
  („15 Min geplant")

Dasselbe steht jetzt auch **auf dem Sperrbildschirm und in der Meldung**:
`Zeile.fahrt` („losfahren 17:31, zurück 18:41") hängt in der Meldung
hinter dem Titel und steht im Widget als kleine zweite Zeile darunter.

- `aktualisieren()` löst die Fahrzeiten erst auf
  (`TravelService.resolveTodos`/`resolveAll`, bei Bedarf mit `load()`) —
  am Datensatz stehen sie nicht, ohne das stünde dort nie eine
- Bei einem ganztägigen Termin bleibt sie leer: dorthin fährt man nicht
  um 00:00 los
- Das Widget liest `fahrt` aus demselben JSON; der Balken links wird
  höher (30 dp), wenn zwei Zeilen dastehen

Tests: `test/fahrzeit_zeile_test.dart` (10), `test/sperr_uebersicht_test.dart`
(Gruppe „Fahrzeit").

## Über Mitternacht, und die Sprache der Dialoge

- **Ein Ende vor dem Anfang heißt „in die Nacht".** Der Konstruktor von
  `CalendarEvent` legt einen Tag drauf: 18:00 bis 02:00 sind acht Stunden,
  keine minus sechzehn. Ohne das kam aus `endTime - startTime` eine negative
  Dauer und der Block war im Kalender ein Streifen von 20 Pixeln (die untere
  Schranke in `week_day_column`). Das Formular rechnet beim Auswählen
  genauso und sagt „Endet am nächsten Tag"
- Weil es im Konstruktor sitzt, kommen auch **alte, schon gespeicherte**
  Termine beim Laden heil zurück — es braucht keine Wanderung der Daten
- Gezeichnet war das immer schon richtig: `week_day_column` schneidet am
  Tagesende ab und setzt am nächsten Tag als Fortsetzung fort
- **Die App stellt die Sprache fest auf Deutsch** (`locale: Locale('de')` +
  `GlobalMaterialLocalizations.delegates` in `main.dart`, Paket
  `flutter_localizations`). Ohne das nimmt Flutter `en_US`, egal was am
  Handy eingestellt ist: der Datums-Dialog hieß „Select date", und seine
  Woche fing am **Sonntag** an

Tests: `test/ueber_mitternacht_test.dart` (5).

## Bekannte Fallstricke

| Problem | Ursache | Fix |
|---------|---------|-----|
| Strg+Scroll scrollt trotzdem | Listener außen → ScrollView gewinnt PointerSignalResolver | Listener als Kind des ScrollView-Contents |
| Jetzt-Linie unsichtbar | Positioned direkt aus LayoutBuilder | LayoutBuilder gibt Stack zurück |
| 24:05 statt 00:05 | Fehlender Modulo bei Endzeit | `(eh % 24)` |
| Auto-Shift ohne Reload | Kein Stream-Refresh nach saveTodo | `setState(() => _initStreams())` |
| BOTTOM OVERFLOWED | EventBlock Column overflows | `clipBehavior: Clip.hardEdge` |
| IcsSource not found | Fehlender Import | `import '../models/ics_source.dart'` |
| Speichern-Knopf reagiert nicht mehr | `_saving = true` vor dem `await`, Exception (z.B. offline) → Flag wird nie zurückgesetzt | `try/finally` + `guardedAction()` aus `widgets/save_feedback.dart` |
| Speichern schlägt still fehl | `await …save…()` ohne try/catch — Nutzer sieht keine Meldung | `guardedAction()` zeigt SnackBar + schreibt ins Protokoll |
| Sofortige Meldung kommt, geplante nicht | `show()` braucht keinen Wecker, `zonedSchedule` den ganzen Weg über AlarmManager, Empfänger und Kanal | *Wecker-Diagnose* in den Einstellungen — sie unterscheidet „nichts geplant" von „nichts gestellt" von „Kanal stumm" von „nur verschoben" |
| Probe nach 15 Sekunden bleibt aus, kommt aber später | Weckgenau nicht erlaubt → `inexactAllowWhileIdle`, Android bündelt und verschiebt | Weckweise des Test-Knopfs lesen; Recht unter Android → Apps → Kalender → „Weckerzeiten und Erinnerungen" |
| Im Tipp-Fenster steht `<html><head><meta http-equiv=…` | Exchange schickt die Beschreibung als ganze HTML-Seite | `Beschreibung.lesbar` — läuft beim Import (`IcsService._build`, `GeraeteKalenderService.ausEvent`) **und** vor der Anzeige, weil alte Termine im Puffer den Quelltext noch tragen |
| „Schließen" liegt mitten im Text | `content:` des AlertDialog war eine nackte `Column` — eine lange Beschreibung schob sie über die Knöpfe | `SingleChildScrollView` um den Inhalt |
| Als Kalender steht „Importierter Kalender" | `_icsSources` wird einmal beim Öffnen der Woche geholt; wer danach in den Einstellungen etwas ändert, sah den alten Stand | `_loadTodoDropSettings()` direkt vor `showDialog` |
| Zwei Kalender sind nicht auseinanderzuhalten | Fläche 20 %, Rahmen 1,5 px — bei „nur zur Kenntnis" 10 % und 45 % | Streifen links im Block, volle Farbe (`event_block.dart`); Polster links von 6 auf 3, dann kostet er keine Breite |
| Ein ganzer Block Code rutscht beim Patchen eine Ebene tiefer | `dart format` auf eine bestehende Datei formatiert **alles** um (166 Zeilen in `event_block.dart`) und frisst das BOM | Nie `dart format` auf eine ganze bestehende Datei — von Hand einrücken, Zeilenlängen mit Python prüfen |
| Die Woche steht beim Blättern leer da | jeder Wechsel holte alle Abonnements neu aus dem Netz | Puffer in `IcsService.abrufen` (15 min), `letzterStand` sofort zeichnen |
| Nach dem Start erst nichts, dann plötzlich alles | der Puffer lag nur im Speicher | `ics_puffer.json`, `pufferLaden()` in `main.dart` |
| Abo-Termine stehen nach einem Start grau da | `CalendarEvent.toJson` speichert `calendarColor` nicht | beim Sichern eigens dazuschreiben (`IcsService._alsJson`) |
| Ein ausgeblendeter Kalender ist noch eine Viertelstunde zu sehen | der Puffer wusste nichts von der Änderung | `saveSources` ruft `pufferVeralten()` |
| Ein ausgeblendeter Kalender steht weiter in der Woche | der Puffer wird gezeigt, während neu geholt wird, und hielt seine Termine noch | `saveSources` wirft sie mit `nurSichtbare` **sofort** aus `_letzter`; `pufferLaden` nimmt nur **sichtbare** Quellen |
| Eine Geste bricht ab, sobald sich die Ansicht ändert | im `Stack` kamen Kinder dazu, Flutter vergleicht nach Position und baut das Element neu | dem Element einen `ValueKey` geben, dann vergleicht Flutter danach |
| Die To-do-Leiste unten ist fast weg | sie sitzt als `bottomNavigationBar`, und Scaffold spart die Navigationsleiste dort **nicht** aus | `SafeArea(top: false)` drin, Farbe außen — sonst scheint der Kalender durch |
| Ein Tipp auf eine Zeile in den Einstellungen fühlt sich tot an | ein eingefärbter `Container` zwischen `Material` und `ListTile` verschluckt das Kringel | `_Section` benutzt `Material(color:, borderRadius:, clipBehavior:)` |
| Die unteren Knöpfe eines Blatts sind halb verdeckt | die Navigationsleiste des Handys liegt darüber | `SafeArea(top: false)` im Blatt — `showModalBottomSheet` spart sie **nicht** von selbst aus |
| Eigene Termine stehen doppelt in der Woche | derselbe Kalender wird beschrieben **und** abonniert | `GeraeteSchreiber.istEigen` — beim Lesen überspringen |
| Eigene Termine stehen in **Outlook** doppelt | ein übernommener Abo-Termin wird als eigener zurückgeschrieben | bekannt: das Original im fremden Kalender bleibt, die App kann es nicht ändern |
| Nach einer Sicherung auf einem **anderen** Handy wird nichts mehr geschrieben | die Kennung des Zielkalenders gilt dort nicht | Zielkalender in den Einstellungen neu wählen |
| Ein kaputter Termin, und kein Wecker steht mehr | `_einmalPlanen` hatte **ein** try um die ganze Schleife | je Meldung ein eigenes try/catch |
| Kanal lauter stellen wirkt nicht | Wichtigkeit eines Kanals steht ab Anlage fest | je Stufe ein eigener `channelId` (`abfahrt_<id>`) |
| Diagnose stürzt ab, statt zu berichten | `getNotificationChannels()` wirft bei unbekannter Wichtigkeit; ohne Plattform wirft jeder Plugin-Aufruf | jede Nachfrage in `ReminderService` fängt selbst und gibt `null`/leer |
| Keine einzige geplante Meldung, `show()` geht | `tz.local` ist ein `late`-Feld ohne Vorgabe → `LateInitializationError` beim Rechnen des Zeitpunkts, falls `initializeTimeZones()` nicht lief (eigener Isolate, geänderte Startreihenfolge) | `ReminderService.zeitpunkt()` rechnet in `tz.UTC` — gleicher Moment, kein `late` |
| „Das Stellen schlägt fehl", aber wo? | Der Fehler von `zonedSchedule` landete nur im Protokoll | `diagnose()` macht einen echten Stellversuch und zeigt `PlatformException [code] Text` im Bericht |
| „Nicht erlaubt: … blockiert diesen Zeitraum" und kein Ausweg | bis 12/2026 entschied das allein `IcsSource.allowTodoDrop` — ganzer Kalender oder gar nicht | `TodoFreigabe` entscheidet je Termin; der Knopf „Erlauben" an der Meldung gibt den einen Termin frei |
| Der Schalter an der Serie wirkt nicht | am einzelnen Vorkommen stand noch ein älterer Wert, und der sticht die Serie | `TodoFreigabeZeile._setzen` löscht beim Schreiben auf Serien-Ebene den Wert am Vorkommen |
| Kalender des Handys bleibt leer, obwohl Termine drin sind | nur `READ_CALENDAR` im Manifest — das Plugin verlangt für `listCalendars`/`listEvents` die volle Stufe, und Android vergibt sie nur mit beiden Einträgen | `READ_CALENDAR` **und** `WRITE_CALENDAR` ins Manifest, obwohl nur gelesen wird |
| Nach einer Sicherung auf einem anderen Handy antwortet ein Kalender nicht | `device:<id>` zeigt auf eine Kennung, die nur auf dem alten Gerät galt | die Zeile entfernen und den Kalender über „Handy" neu aufnehmen |
| Termin/Todo landet nicht in der Ansicht | Screen schreibt nicht über `LocalService` | `LocalService.saveEvent/saveTodo` (wie in `week_screen.dart`) |
| To-do verschwindet nach dem Löschen einer Liste | `listeId` zeigt auf eine Liste, die es nicht mehr gibt | `ListenService.echteListe` fällt auf die Standardliste zurück; `loeschen` hängt zusätzlich wirklich um |
| „Neuer Ordner" legt nichts an | Ein Ordner ist nur der Name an seinen Listen — ohne Liste gibt es ihn nicht | Ordner im Menü einer Liste anlegen (`inOrdner`), nicht für sich |
| Schublade zeigt überall dieselbe Zahl | Gezählt wurde nach dem Filtern | Zahlen aus der **ungefilterten** Liste (`_anzahl(alle)`) |
| „A Timer is still pending" im Widget-Test | Beim Abmelden von einem drift-Stream läuft ein Null-Sekunden-Zeitgeber | Am Testende `pumpWidget(SizedBox.shrink())` + `pump(Duration.zero)` (siehe `test/todo_listen_screen_test.dart`) |
| `pumpAndSettle` läuft ewig | Der `StreamBuilder` zeigt noch den Kreisel, und der dreht sich endlos | Statt `pumpAndSettle` ein paar `pump(Duration(milliseconds: 20))` |
| ListTile-Farbe verschluckt den Tipp-Schatten | `ListTile` in einem gefärbten `Container` | `tileColor` am `ListTile` selbst |
| Plus-Knopf deckt das letzte To-do zu | Todo-Leiste als letztes Element der Body-Spalte; `endFloat` setzt den FAB an den Scaffold-Boden | Leiste in `bottomNavigationBar:` — dann hebt Flutter den FAB von selbst darüber, in der tatsächlichen Höhe |
| Ranzoomen beim Ziehen bleibt aus | `_onDragMove` setzte den Ruhe-Zähler bei **jeder** Regung zurück; ein Daumen zittert um 1–2 px | Erst ab `_zittergrenze` (8 px) als Bewegung zählen |
| Ranzoomen klappt gar nicht mehr, bis zum App-Neustart | Abgebrochener Zug ließ `SnapState` auf 1 Minute stehen; der nächste stand schon am Ende der Leiter | `SnapState.begin()` beim Start **jedes** Zuges, `stop()` an **jedem** Ende (auch `onDragEnd` der Todo-Leiste) |
| PointerScrollEvent not found | Fehlende Imports | `flutter/gestures.dart` + `flutter/services.dart` |
| Platzhalter beim Ziehen springt nicht mit, wenn die Leiter feiner rastet | Die Vorschau wurde nur in `onMove` gerechnet — die Leiter rastet aber auch, wenn der Finger stillsteht | Letzten Punkt merken (`_letzterPunkt`) und am `snapNotifier` hängen; dieselbe Rechnung füttert Vorschau, Zeit-Pille und Ablegen |
| Am Rand gezogen passiert nichts, obwohl der Sog eingebaut ist | `isDraggingNotifier` als Bedingung genommen — die geht erst an, wenn der Finger 600 ms ruht | `SnapState.zugLaeuft`, gesetzt in `begin()`/`stop()` |
| Die Ansicht läuft am Rand, die Zeit-Blase bleibt stehen | Ohne Fingerbewegung kommt kein `onMove`, die Vorschau rechnet also nicht neu | `nachziehen()` nach jedem Stück Lauf; die Spalte horcht auf `nachzugNotifier` |
| Beim Ranzoomen rutscht das Gezogene aus dem Bild | Der Zoom hielt die Viewport-Mitte fest; wer unten hält, verliert sein To-do nach unten | `Zoomanker.anker` nimmt während eines Zuges den Finger |
| Meldung kommt im alten Ton, obwohl die Stufe umgestellt wurde | Android übernimmt Wichtigkeit und Ton nur beim **Anlegen** des Kanals | Je Stufe ein eigener `channelId` (`abfahrt_dringend`, `abfahrt_alarm`, …) |
| Abfahrt-Meldung kommt zweimal, einmal zur alten Uhrzeit | Ein übernommener Abo-Termin liegt lokal **und** kommt weiter aus dem Abo | `IcsService.fetchEventsOhneUebernommene()` statt `fetchEvents()` |
| `exact_alarms_not_permitted` bricht die ganze Planung ab | Ab Android 14 ist `SCHEDULE_EXACT_ALARM` standardmäßig verweigert | `USE_EXACT_ALARM` im Manifest (gilt sofort) **und** Rückfall auf `inexactAllowWhileIdle` in `_stellen` |
| Geplante Meldungen kommen nie, der Test-Knopf geht | Die beiden Empfänger des Plugins fehlten im Manifest — AlarmManager stellt den Wecker, aber niemand nimmt ab; `show()` braucht keinen und ging deshalb | `ScheduledNotificationReceiver` + `ScheduledNotificationBootReceiver` ins Manifest, bewacht von `test/manifest_test.dart` |
| „Kein passender Slot in 30 Tagen", obwohl nächste Woche ein Termin ist | Die Suche las `_events`/`_icsEvents` — die halten nur die **angezeigte** Woche | `Planungsvorrat` aus Datenbank + Abo-Puffer, unabhängig von der Ansicht |
| To-do „nur im Termin" landet im Dienstplan eines anderen Menschen | Importierte Termine tragen alle `category: 'work'`, und „nur zur Info" wurde bei der Gastgeber-Suche nicht geprüft | `Terminbindung.passt` lässt Info-Termine nur bei ausdrücklich gewähltem Kalender zu |
| To-do findet nie einen Platz, Kalender sieht normal aus | Das gebundene Abo ist ausgeblendet oder entfernt — ausgeblendete Abos werden nicht geholt | Hinweis im To-do-Bildschirm; beim Entfernen löst `LocalService.loeseKalenderBindung` die Bindung |
| Nachgeholtes To-do liegt über dem Termin von heute | Der Carry-over nahm die Uhrzeit von gestern mit; lag sie heute noch in der Zukunft, fasste der Shift sie nicht mehr an (`blockStart < nowMinutes` war falsch) | `Nachholen.plan()` vergibt die Uhrzeit neu, ab der Jetzt-Kante und um die echten Termine herum |
| Gebundenes To-do bleibt stehen, wenn der Dienst verschoben wird, und klebt dann an der Jetzt-Linie | Es wurde erst beim Überfälligwerden neu geplant; auf einem Tag ohne Termin schob der Auto-Shift es stattdessen Minute für Minute mit | `_folgeDemTermin` prüft je Durchgang `Terminbindung.stehtIn` und sucht sofort den nächsten Gastgeber |
| Umbenannte Vorlage setzt weiter den alten Titel | `title` stand in `felder` **und** in `name` | `_gesiebt` wirft `title` weg, `aufTermin`/`aufTodo` setzen ihn aus `name` |
| Vorlage schleppt den Stand eines fremden Termins mit (gestartet, 7 Minuten Pause) | `felder` ist das ganze `toJson()` des Modells | Alles Einmalige gehört in `Vorlage._nurEinmalig` — bei jedem neuen Modell-Feld mitdenken |
| Vorschlagsliste erscheint beim ersten Antippen des leeren Feldes nicht | `RawAutocomplete` rechnet die Vorschläge erst, wenn der Text sich **ändert** | Gewollt: Vorschläge beim Tippen. Soll es anders sein, braucht es einen eigenen `OverlayPortal` |
| Vorlagen fehlen nach dem Einspielen einer Sicherung | `VorlagenService` hält die Liste im Speicher | `VorlagenService.neuLaden()` am Ende von `BackupService.restore`, wie `TravelService.load()` |
| Nachgeschobenes To-do hängt 5 Minuten hinter der Jetzt-Linie statt davor | `Nachholen.fruehestens` zog `vorlauf` **ab**, damit die Linie durch den Block schneidet | `jetzt + vorlauf`; ein Block, der schon läuft, sieht aus wie etwas Verpasstes |
| Jede **geplante** Meldung fällt im fertigen APK aus, im Debug läuft alles | Flutter schaltet R8 für jeden Release-Build selbst ein; R8 wirft die generischen Signaturen weg, und `flutter_local_notifications` legt seine Liste mit Gson ab → `TypeToken must be created with a type argument` | `android/app/proguard-rules.pro` (`-keepattributes Signature`, `TypeToken` behalten); Flutter hängt die Datei von allein an |
| Die erste Benachrichtigung kommt, die zweite nicht | `show()` braucht kein Gson, `zonedSchedule` schon. Der Unterschied ist nicht „sofort gegen später", sondern „ohne gegen mit Ablage" | Immer beides prüfen: eine sofortige **und** eine geplante Meldung. Nur die geplante sagt etwas aus |
| „Wecker insgesamt gestellt: 0", ohne dass je ein Fehler kam | `pendingNotificationRequests()` liest dieselbe Gson-Ablage, in die das Stellen schreibt. Der Lesefehler sah aus wie eine leere Liste | `geplanteKennungen()` gibt `Set<int>?`; `null` heißt **nicht feststellbar** und wird im Bericht so genannt |
| Gebundenes To-do springt zurück, nachdem man es von Hand danebengezogen hat | Es hat keinen Gastgeber mehr — genau das ist das Zeichen zum Neusuchen | Gewollt. Soll es stehen bleiben, muss es **fest** sein; feste To-dos fasst die App nie an |
| Der Name aus einem `geo:`-Link kommt nie an | Beim Abschneiden der Satzzeichen am Linkende fiel die **schließende Klammer** mit weg — genau dort steht bei `geo:…?q=…(Brandenburger Tor)` der Name | Eine Klammer nur abschneiden, wenn sie keine offene schließt |
| Der Link zeigt auf den Kartenausschnitt statt auf den Ort | `@lat,lon` ist die Mitte des Bildes; bei gedrehtem Blick steht sie woanders als die Nadel | Die Nadel `!8m2!3d..!4d..` schlägt `@`; von mehreren `!3d..!4d..`-Paaren zählt das letzte |
| Der Google-Schlüssel steht in der Sicherungsdatei | `BackupService._settings()` schreibt **jeden** Pref-Schlüssel außer `_internal` hinein | Geheimnisse gehören in `flutter_secure_storage`, nie in SharedPreferences |
| Die Wohnadresse steht im Fehlerbericht | Ein `catch`, das die ganze Anfrage mitprotokolliert, schreibt die Koordinaten mit | `FahrtService` protokolliert nur Statuscode und Fehlertyp |
| Google antwortet mit einem Fehler statt mit einer Route | `departureTime` **muss** in der Zukunft liegen | `abfahrtFuerGoogle()` lässt eine vergangene Abfahrt weg; Google rechnet dann mit „jetzt" |
| Ein ausdrückliches „Keine" bekommt plötzlich doch einen Wecker | Die gerechnete Fahrzeit stand über **allem** Eingestellten, auch über der 0 | `_firstOrNull` trennt „keine Zeit" von „keine Angabe"; `plan()` setzt bei aufgelösten Terminen nichts mehr ein |
| Das Standort-Symbol leuchtet bei jeder Kleinigkeit auf | `aktualisieren()` holte den Standort, bevor es wusste, ob es etwas zu rechnen gibt | Erst `kandidaten()`, dann der Standort |
| Ein Netz-Aussetzer leert den Dienstplan, und das sieht aus wie „nichts vor" | `_fetchSource` gibt bei jedem Fehler `[]` zurück — stumm und leer sind dasselbe | `abrufen()` meldet die stummen Kalender; `_loadIcsEvents` lässt deren letzten Stand stehen, der Knopf sagt es |
| Der Build scheitert, obwohl Analyse und Tests im CI grün sind | Maven Central antwortet unter Last mit `429 Too Many Requests`; Gradle bricht beim Laden der Abhängigkeiten ab, bevor überhaupt etwas übersetzt wird | Der Schritt „APK bauen“ wiederholt sich bis zu dreimal (60 s, dann 120 s Pause), aber **nur**, wenn im Build-Log ein Netz-Aussetzer steht — ein Übersetzungsfehler wird nie wiederholt |
| Im Kalender steht nie eine Anfahrt, obwohl Schlüssel und Schalter stimmen | `IcsService._build` las `LOCATION` gar nicht ein — jeder Abo-Termin kam ohne Adresse, und ohne Adresse ist er für `Fahrtplaner.kandidaten` kein Kandidat. Die Rechnung fing nie an, also gab es auch nichts zu melden | `LOCATION` wird zur `address`; `_decode` macht aus dem maskierten `\,` wieder ein Komma. `test/abo_ort_test.dart` hält beides fest |
| Fahrzeit bleibt aus, obwohl „Fahrzeit automatisch“ an ist | Der Aufruf von `Fahrtplaner.aktualisieren` lag **innerhalb** von `if (weckerAn)` — wer den Wecker zum Losfahren abschaltete, verlor damit auch die Anfahrt im Kalender | Gerechnet wird, sobald **einer** der beiden Schalter an ist; gestellt wird nur, wenn der Wecker an ist |
| Der Wecker klingelt früher, als der To-do-Block breit ist | Die gerechnete Fahrzeit galt beim To-do nur für den Wecker; Block und Einplanung rechneten mit den eingetragenen Minuten weiter | `TravelService.resolveTodo` setzt sie überall ein — in `LocalService` an allen vier Stellen, an denen ein To-do aus der Datenbank entsteht |
| Ein To-do auf „Keine" bekommt trotzdem eine Anfahrt | `travelMinutesBefore` war ein `int` mit Vorgabe 0 — „nichts eingetragen" und „ausdrücklich keine Fahrt" sahen gleich aus | `travelBeforeOverride` (`int?`): `null` = Auto, `0` = Keine. Nur das Eingestellte wird gespeichert |


## Was im Terminblock steht (`event_block.dart`)

Zuerst der Titel, darunter die **Dauer**, darunter die Uhrzeit — soweit der
Block hoch und breit genug ist. **Keine An- und Abfahrt im Text**: die stand
früher als "🚗07:40  08:00 – 09:00  🏠09:20" in einer Zeile und wurde in der
52 px schmalen Wochenspalte zu "🚗07:40 08…" — man las die Abfahrt statt des
Termins. Die Fahrzeiten stehen ohnehin als eigene Streifen über und unter dem
Block.

`EventBlock.dauerText` schreibt Viertelstunden als Bruch (`1½ Std`), weil
"1 Std 30 min" 50 px braucht und nur 37 px Platz sind. Krumme Reste gehen
ganz in Minuten (`80 min`) — lieber das als eine gerundete, also falsche
Stundenzahl. Nichts wird länger als acht Zeichen, dafür gibt es einen Test.

**Das Höhenbudget ist eng und muss stimmen.** Vom Block gehen ab: 1 px Rand
oben und unten, 1,5 px Rahmen oben und unten, dazu das Polster. Bei einem
24-px-Block bleiben 13 px — da passt nicht einmal die 13,8 px hohe
Titelzeile hinein, sie wurde unten angeschnitten. Darum:

- Polster 1 px statt 3 px, solange der Block unter 36 px ist
- Dauerzeile mit Zeilenhöhe 1.0 und in engen Blöcken 8 statt 9 px — diese
  1,4 px entscheiden darüber, ob der sehr häufige 30-Minuten-Termin seine
  Dauer zeigt
- Dauer ab 30 px, Uhrzeit ab 44 px und nur in breiten Spalten

Wer hier etwas ändert: **rendern und hinsehen.** Jede dieser Zahlen kommt aus
einem Bild, nicht aus Kopfrechnen, und ein Überlauf fällt sonst nicht auf —
der Block schneidet sauber ab (`Clip.hardEdge`).

## Datenhaltung (drift/SQLite)

Alle Daten liegen in `kalender.sqlite` im Dokumentenverzeichnis der App. Es
gibt **keinen Server**: schreibende Screens gehen über `LocalService`, lesende
über dessen Streams (`.watch()`), damit Gespeichertes sofort sichtbar ist.

Früher lag hinter der App ein Supabase-Projekt, mit `sync_queue`,
`SyncService`, `AuthService` und einem Konto-Bildschirm. Das ist alles raus
(Schema v6 wirft die Tabelle weg). Die App wird auf einem Gerät benutzt; was
gesichert werden soll, geht über `BackupService` in eine Datei.

Schema v7 bringt `places_cache`: eine Zeile je Benutzer mit der ganzen
Orts-Liste als JSON, wie bei den Kategorien — die Rangliste gehört zur Liste,
nicht zum einzelnen Ort. `CalendarEvent.placeGroup` brauchte **keine**
Migration, Termine liegen als JSON-Blob in `events_cache.data`.

Schema v8 bringt `vorlagen_cache`, genauso gebaut: eine Zeile je Benutzer mit
allen Vorlagen als JSON-Liste.

Schema v9 bringt `todo_listen_cache`, ebenso — die Reihenfolge der Listen
gehört zur Liste. `Todo.listeId` brauchte **keine** Migration, To-dos liegen
als JSON-Blob in `todos_cache.data`.

Zeitraum-Abfragen (`eventsForRange`, `todosForRange`) nehmen alles mit, was in
den Zeitraum **hineinreicht**, nicht nur was darin beginnt — sonst fehlt eine
Reise über den Monatswechsel im zweiten Monat.

**Sicherung:** `BackupService.autoSichern()` läuft beim Start (aus `main`,
nicht awaited) und legt höchstens einmal am Tag einen Stand in
`<Dokumente>/sicherungen/` ab; die letzten `behalten = 5` bleiben liegen. Ein
leerer Stand überschreibt nie einen gefüllten — sonst wäre die Sicherung genau
dann wertlos, wenn man sie braucht. Das ersetzt die Datei, die man selbst
weglegt, **nicht**: mit dem Gerät ist auch der App-Ordner weg.

**Neue Entität anlegen:**
1. Tabelle in `db/app_database.dart` anlegen, `schemaVersion` erhöhen und in
   `MigrationStrategy.onUpgrade` per `m.createTable(...)` ergänzen
2. `dart run build_runner build` (regeneriert `app_database.g.dart`)
3. `LocalService`: Stream + save/delete + seed ergänzen
   (`seed*` ist das Einspielen einer Sicherung, kein Serverabgleich)
4. `BackupService`: Feld in `build()` und `restore()` ergänzen, sonst fehlt die
   Entität in der Sicherung
5. Screens auf `LocalService` umstellen

Migrationen sind in `test/annual_events_offline_test.dart` getestet
(alte DB per rohem sqlite3 anlegen, dann `AppDatabase.forTesting(...)` öffnen).
Getestet werden v1→v2, v2→v3, v3→v4, v4→v5, v5→v6 und der Sprung v1→v6.

Aktueller Stand (Schema v9): `events_cache`, `todos_cache`,
`annual_events_cache`, `series_reminders_cache`, `yearly_checklists_cache`,
`week_notes_cache`, `categories_cache`, `places_cache`, `vorlagen_cache`,
`todo_listen_cache`.

Netz braucht die App nur für drei Dinge, alle ohne Konto:
- ICS-Abos (`IcsService`) — auch die Outlook-Kalender kommen so herein,
  eine Anmeldung bei Microsoft gibt es nicht und braucht es nicht
- Update-Prüfung über die GitHub-Releases (`UpdateService`)

## Benutzer-Kennung

Jede Zeile trägt eine `user_id`. Sie ist ein Überrest aus der Supabase-Zeit,
bleibt aber: ohne sie müssten alle sieben Tabellen migriert werden.

- `LocalService.init(db)` ist **async** und muss abgewartet werden: es legt
  eine Geräte-Kennung (`local-<uuid>`) in SharedPreferences an
- `_uid` ist diese Kennung. Ein leerer Wert wäre schlecht: er ließe die Daten
  nach einem Wechsel verwaisen
- Die Kennung steckt in der Sicherung **nicht** mit drin — beim Einspielen
  schreibt `restore()` alles auf die Kennung des Geräts, auf dem es landet

## Orte mit Öffnungszeiten (lib/places/, place_service.dart)

Mehrere Fitnessstudios in einer **Gruppe**, je Gruppe eine **Rangliste**
(`Place.rank`, kleiner = lieber). Am Termin steht nur die Gruppe
(`CalendarEvent.placeGroup`) — **welcher Ort es wird, entscheidet die App
erst, wenn der Termin näher rückt**. Das war die ausdrückliche Vorgabe: beim
Anlegen weiß man noch nicht, wo man dann gerade ist und was offen hat.

- `OpeningHours` ist ein Fenster je Wochentag in Minuten ab Mitternacht.
  `toMinute` darf **über 1440** gehen (bis 1 Uhr nachts = 1500 am Vortag) —
  als zweiter Eintrag am Folgetag ginge die Nacht Sonntag→Montag verloren
- **Keine eingetragenen Zeiten heißt immer offen** (`Place.hasHours`), sonst
  wäre ein frisch angelegtes Studio für immer unsichtbar und die App meldete
  „keiner offen", obwohl drei Orte in der Liste stehen
- `PlaceService.suggest` sortiert: ganz offen → beim Start offen
  (`closesDuring`, „kann hin, muss früher raus") → zu; darunter die
  **Rangliste**. Die Entfernung steht nur daneben, sie sortiert nicht
- Die Entfernung ist **Luftlinie** (Haversine); ohne Koordinaten oder ohne
  eigenen Standort bleibt `distanceKm` null statt geraten zu werden
- Adresse → Koordinaten über `GeoService` (Paket `geocoding`, Geocoder des
  Geräts): **kein Schlüssel, kein Dienst im Netz**. Fehler kommen als
  `GeoFehler` mit einem anzeigbaren Satz
- `PlaceReminderService` plant die Meldung `leadMinutes` vor dem Termin
  (Vorgabe 90, einstellbar). `plan()` ist rein gerechnet und ohne Android
  prüfbar. Die Nutzlast trägt nur die Termin-Kennung — **welcher Ort**
  entscheidet sich erst beim Antippen, mit dem Standort von dann
- Antippen läuft über `ReminderService.onTap` → `main.dart` →
  `PlaceSuggestScreen`; beim **kalten Start** kommt der Rückruf nicht, dann
  liefert `ReminderService.startPayload()` die Nutzlast

## Nur zur Info (`CalendarEvent.infoOnly`, `IcsSource.infoOnly`)

Der Dienstplan eines anderen Menschen. So ein Termin **steht im Kalender und
nimmt an nichts teil**. Setzen kann man ihn an zwei Stellen: am eigenen
Termin im Bearbeiten-Bildschirm, oder für einen ganzen abonnierten Kalender
in den Einstellungen — dann erbt ihn jeder Termin daraus (`_parseIcs` reicht
`source.infoOnly` durch).

Wo er übersprungen wird — **jede Stelle, die rechnet, nicht nur malt**:

- `week_screen._dayBlockedByAllDay` — ein fremder Urlaub sperrt nicht den
  eigenen Tag
- `week_screen._timedEventsOnDay` — zählt nicht als belegte Zeit, also
  findet die Lückensuche sie weiterhin
- `week_screen._todoDropAllowed` — gibt für Info-Termine immer `true`
  zurück, ein To-do darf darauf
- `TravelService.resolve` — erzwingt 0/0, **vor** der Vererbungskette: auch
  ein eigener Wert am Termin und die Vorgabe des Kalenders werden übergangen
- `PlaceReminderService.plan` — meldet sich nicht
- `week_day_column._computeOverlapLayout` — nimmt nicht an der
  Überlappungs-Rechnung teil

Gezeichnet wird er **hinter** den eigenen Terminen, über die **volle
Spaltenbreite**, blasser und mit `Icons.person_outline` statt der Ortsnadel.
Das ist der Punkt: ein fremder 8-Stunden-Dienst würde sonst als Nachbar die
halbe Tagesspalte wegnehmen. Dafür baut `_buildEventBlocks` die Liste zweimal
durch (erst alle `infoOnly`, dann der Rest). Monatsraster und Ganztags-Streifen
blassen ebenso ab.

**Verschieben geht trotzdem** — ein fremder Dienstplan ändert sich. Der
Info-Block hängt an derselben `LongPressDraggable` wie jeder andere (geteilte
Vorschau: `_ziehVorschau`), bekommt aber **kein** `DragTarget<Todo>`: ein
To-do auf einen fremden Dienst zu legen ergibt nichts, es fällt durch auf das
Tagesraster und landet dort auf der Uhrzeit. An-/Abfahrt-Streifen bekommt er
auch keine, und im Dialog für importierte Termine fehlt der Knopf
„An-/Abfahrt" — `resolve()` erzwingt dort 0/0, der Dialog ginge ins Leere.

`CalendarEvent.adoptedAsOwn` macht aus einem importierten Termin einen
eigenen (Verschieben oder Bearbeiten eines Abo-Termins geht darüber).
**Die Feldliste steht im Modell, nicht in der Wochenansicht** — sie war
vorher in `_convertIcsToApp` und driftete: `infoOnly` fehlte, ein
verschobener fremder Dienst sperrte danach wieder den eigenen Tag.

**Kein Migrationsschritt** — die Termine liegen als JSON im Cache, fehlendes
`infoOnly` liest sich als `false`, Altbestand redet also weiter mit.

## Wer darf in einen Termin hinein (`services/todo_freigabe_service.dart`)

Zieht man ein To-do auf einen Zeitraum, in dem ein Termin liegt, kam bis
12/2026 „Nicht erlaubt: … blockiert diesen Zeitraum" — und zwar
entschieden vom **Kalender**. Wer ein To-do neben einen einzelnen fremden
Termin legen wollte, hatte nur die Wahl zwischen „gar nichts verschieben"
und „die Schranke für alle Termine dieses Kalenders aufmachen". Jetzt
entscheidet der Termin.

Drei Ebenen, die genauere gewinnt — dieselbe Kette wie bei den Fahrzeiten:

1. der einzelne Termin (`TodoFreigabe.fuerTermin`)
2. die Serie — alle Vorkommen mit derselben UID (`fuerSerie`)
3. der Kalender (`IcsSource.allowTodoDrop`, beim eigenen immer ja)

- Entschieden wird in `TodoFreigabe.darfHinein(event, kalender: …)`. Was
  der Kalender sagt, reicht die Wochenansicht herein
  (`_kalenderErlaubt`) — der Dienst kennt die Quellen nicht
- Die Werte liegen **neben** dem Termin, in den Einstellungen, aus demselben
  Grund wie die Fahrzeiten: ein importierter Termin wird bei jedem Abruf neu
  gelesen, ein Schreiben daran wäre beim nächsten Abruf weg
- `null` wird nicht gespeichert (`_put` räumt den Eintrag weg), sonst wüchse
  die Einstellung mit jedem Zurücksetzen auf „Vorgabe"
- **Nur zur Info sticht alles**: so ein Termin nimmt an der Planung nicht
  teil, er verbietet also auch nichts — selbst mit einem ausdrücklichen
  „blockiert" daran
- Eingestellt wird am Termin: `TodoFreigabeZeile` (`week/todo_freigabe_zeile.dart`)
  sitzt im Dialog, der beim Antippen eines importierten Termins aufgeht.
  Bei einer Serie steht die **Serie** vorgewählt — das ist fast immer
  gemeint. Wer dort etwas wählt, löscht damit auch einen älteren Wert am
  einzelnen Vorkommen, sonst sähe der Schalter aus, als täte er nichts
- **Am eigenen Termin steht der Schalter im Formular**, nicht im Dialog:
  ein eigener Termin wird beim Antippen bearbeitet, nicht angesehen
  (`EventEditScreen`, Feld `_todoRein`). Vorgabe ist *erlaubt* — der
  Kalender der App sagt ja, und das war schon immer so. Geschrieben wird
  erst beim Speichern und nur, was davon abweicht (`setTermin(id, false)`,
  sonst `null`): zu einem Termin, den es noch gar nicht gibt, braucht es
  keine Schranke. Bei *Nur zur Info* verschwindet der Schalter, weil so ein
  Termin ohnehin nichts verhindert
- Der schnellere Weg ist die Meldung selbst: sie trägt den Knopf
  **„Erlauben"**, der genau diesen einen Termin freigibt und das Ablegen
  gleich zu Ende führt
- Nach jeder Änderung zählt `TodoFreigabe.revision` hoch; die Wochenansicht
  hängt mit `_onTravelChanged` daran und zeichnet neu
- Eigene Termine blockieren nach wie vor **nie** von sich aus. Der Dienst
  könnte es (die Kette kennt sie), es gibt dafür nur noch keine
  Einstellung im Termin-Formular

## Wann die Abonnements wirklich geholt werden (`IcsService.abrufen`)

Vorher lud **jeder** Wochenwechsel saemtliche Abonnements wieder aus dem
Netz und las den Kalenderspeicher des Handys komplett durch. Bei einem
langsamen Server stand die neue Woche solange leer da — und das sieht aus
wie „heute nichts vor".

Jetzt bedient sich `abrufen()` an einem Puffer:

| Lage | Was passiert |
|------|--------------|
| Letzter Abruf juenger als `pufferFrist` (15 min) | kommt unveraendert zurueck, ohne Netz |
| Kein Kalender hat geantwortet | kuerzere `fehlerFrist` (1 min), damit ein Funkloch nicht eine Viertelstunde nachwirkt |
| Einzelne stumm | ihre Termine **vom letzten Mal** bleiben im Ergebnis — im Dienst, nicht erst in der Ansicht, damit Planung und Wecker sie auch haben |
| `saveSources` (hinzufuegen, ausblenden, Farbe, entfernen) | Puffer gilt sofort nicht mehr |
| Aktualisieren-Knopf | `pufferVeralten()` — holt neu, **behaelt** aber den letzten Stand |
| Test | `pufferLeeren()` — wirft auch den letzten Stand weg |

**Der letzte Stand liegt auf der Platte** (`ics_puffer.json`,
`pufferSichern`/`pufferLaden`, beim Start aus `main.dart`). Ohne ihn stand
die Woche nach jedem Start leer da, bis die Abonnements geantwortet hatten.
Zwei Fallen stecken darin, beide abgedeckt: `CalendarEvent.toJson` speichert
die **Kalenderfarbe nicht** (in der Datenbank haengt sie am Kalender), und
ein zwischen zwei Starts **entfernter** Kalender darf nicht wieder
auftauchen — beim Laden fliegt raus, wessen `icsSourceId` es nicht mehr
gibt. Gesichert wird nur, was nicht laenger als `pufferRueckblick` (60 Tage)
vorbei ist.

**`IcsService.revision`** zaehlt bei jedem neuen Abruf hoch. Die Planung
laeuft jede Minute und frischt den Puffer von selbst auf; ohne dieses Signal
saehe die Wochenansicht davon nichts, solange niemand blaettert.

In der Wochenansicht zeichnet `_loadIcsEvents` darum **zweimal**: erst
`IcsService.letzterStand` ohne zu warten, dann das Ergebnis des Abrufs. Ist
der Puffer frisch, ist beides dieselbe Liste.

## In den Kalender des Handys schreiben (`services/geraete_schreiber.dart`)

Eigene Termine stehen auf Wunsch auch in der Kalender-App des Handys — auf
der Uhr, im Auto, neben allem anderen. In **einen** selbst gewaehlten
Kalender (Einstellungen → Kalender → *Eigene Termine ins Handy
schreiben*), und nur in beschreibbare: in ein Abonnement kann niemand
schreiben.

**Nur in eine Richtung.** Was drueben geaendert wird, kommt nicht zurueck.
Sonst muesste die App entscheiden, welche von zwei Fassungen gilt, und das
kann sie nicht wissen. Der Handy-Kalender ist ein Schaufenster, keine
zweite Datenbank.

| Was | Wo | Wie |
|-----|-----|-----|
| Anlegen und Ändern | `LocalService.saveEvent` | `unawaited(GeraeteSchreiber.schreiben(e))` |
| Loeschen | `LocalService.deleteEvent` | `unawaited(GeraeteSchreiber.loeschen(id))` |
| Erstabgleich | beim Waehlen des Ziels | `alleSchreiben(LocalService.getAllEvents())` |

**Warum in `LocalService` und nicht an den Bildschirmen:** ein Termin wird
an einem halben Dutzend Stellen gespeichert (Formular, Ziehen, Status,
Übernehmen eines Abo-Termins). Jede muesste sonst daran denken.

**Die Kennung allein reicht nicht gegen Doppelte.** Wer in seinen
Outlook-Kalender schreibt, bekommt den Termin auf drei Wegen zurück, und nur
auf einem trägt er noch die Kennung von damals:

| Weg | Kennung | Was greift |
|-----|---------|------------|
| Kalenderspeicher des Handys | die von `createEvent` | `istEigen` |
| **Abonnement** desselben Kalenders (webcal) | `ics_<Hash>` | nur Titel + Beginn |
| Kalenderspeicher, nachdem der Server die Zeile ersetzt hat | eine neue | nur Titel + Beginn |

Darum siebt `ohneZurueckgekommene(importiert, eigene)` nach **Titel und
Beginn auf die Minute** aus — und nur bei Terminen, die die App wirklich
hinübergeschrieben hat. Angewandt in `week_screen._zeigeIcs` und beim
Wecker (`_icsTermine`), sonst klingelt es zweimal.

**Ein Ziel je Termin.** In den Einstellungen steht die Vorgabe, im
Termin-Formular die Zeile *Im Handy-Kalender*: `Vorgabe (…)`, ein anderer
Kalender, oder *Gar nicht*. Gespeichert in `geraete_ziel_je_termin`
(Termin → Kalender, leer heißt „dieser nicht"); `zielFuer(appId)` ist die
einzige Stelle, die entscheidet.

- **Mehrere Kalender gleichzeitig gibt es weiterhin nicht**, und das ist
  Absicht: denselben Termin in zwei Kalender zu schreiben hieße, ihn zweimal
  zu haben. Es geht um **welcher**, nicht um **wie viele**
- **Ein anderer Kalender heißt umziehen, nicht kopieren:** `schreiben`
  löscht die Kopie im bisherigen und legt sie im neuen an — die Kennung aus
  dem einen gilt im anderen nicht. Darum merkt sich
  `geraete_geschriebene_kal`, **wo** eine Kopie liegt. Fehlt der Eintrag
  (alter Stand), gilt der Kalender der Vorgabe
- **Von *Gar nicht* wird eine vorhandene Kopie weggenommen**, sonst stünde
  sie dort und würde nicht mehr nachgeführt
- Das Formular setzt das Ziel **vor** dem Speichern: `saveEvent` schreibt
  gleich hinüber, und zwar in den, der dort steht
- Beim Löschen eines Termins räumt `LocalService.deleteEvent` die Wahl mit
  weg, sonst bliebe zu jedem gelöschten Termin ein Eintrag stehen

**Geschrieben wird in drei Schritten, nie blind angelegt** (`schreiben`):

1. die gemerkte Kennung ändern,
2. schlägt das fehl: im Zielkalender nachsehen, ob der Termin dort unter
   **anderer** Kennung schon steht (Titel + Beginn) — dann die ändern und die
   neue Kennung merken,
3. erst dann wirklich anlegen.

Schritt 2 ist der Kern. Exchange ersetzt die Zeile, die `createEvent`
angelegt hat, durch seine eigene; die gemerkte Kennung geht ins Leere, und
der alte Rückfall legte bei **jedem** Speichern eine Kopie mehr an — in der
App *und* in Outlook. Ohne Leserecht fällt Schritt 2 aus und es wird
angelegt: schlimmstenfalls eine Kopie zu viel, aber kein Absturz.

**Aufräumen von Hand:** `doppelteAufraeumen()` sucht im Zielkalender nach
Kopien desselben Termins (Titel + Beginn) und löscht die überzähligen; eine
bleibt stehen, bevorzugt die aus der Tabelle. In den Einstellungen als
*Doppelte dort aufräumen*. Fremde Termine bleiben unberührt — verglichen wird
nur gegen die **eigenen** Termine der App.

**Beim Abschalten und beim Wechsel wird gefragt, ob die Kopien weg sollen**
(`alleLoeschen`). Sonst bleiben sie für immer im alten Kalender stehen,
veralten still und tauchen irgendwann als fremde Termine wieder auf. Beim
Server-Kalender heißt löschen: auch vom Server — darum wird gefragt und
nicht einfach gemacht.

**Die Tabelle `geraete_geschriebene`** (Kennung hier → Kennung drueben) ist
aus zwei Gruenden noetig: zum Ändern und Loeschen braucht es die Kennung
drueben, und wer denselben Kalender **auch abonniert** hat, saehe seine
Termine sonst doppelt — `GeraeteKalenderService.ausEvent` ueberspringt
darum, was `GeraeteSchreiber.istEigen` kennt.

* Steht ein Termin drueben nicht mehr (von Hand geloescht), legt der
  naechste Versuch ihn neu an.
* Ein **Wechsel** des Zielkalenders leert die Tabelle: die Kennungen gelten
  dort nicht. **Abschalten** laesst sie stehen, sonst bekaeme man beim
  Wiedereinschalten lauter zweite Kopien.
* `schreiben` wirft nie. Ein Termin, der nicht hinueberkommt, ist
  aergerlich — aber kein Grund, das Speichern scheitern zu lassen.
* Nur `source == 'app'`: ein importierter Termin steht in seinem Kalender
  schon.

## Platz für die Leiste unten (`widgets/formular_rand.dart`)

Android legt die Navigationsleiste — den Strich zum Wischen oder die drei
Knöpfe — **über** den Inhalt. Ein `padding: EdgeInsets.all(16)` unter
einer Liste, die scrollt, reicht darum nicht: die letzte Zeile stand halb
darunter.

- `formularRand(context, {seiten = 16})` gibt den Rand mit Zuschlag unten.
  Jeder Bildschirm, der scrollt, nimmt den
- **`viewPadding`, nicht `padding`:** mit offener Tastatur fällt
  `padding.bottom` auf null, die Leiste ist aber weiter da
- **Ausnahme:** wer unter der Liste eine feste Leiste hat (ein Knopf über
  die ganze Breite in einer `SafeArea`), braucht nichts — die hält den
  Platz schon frei. Ein zweiter Zuschlag wäre dort zu viel
- `test/formular_rand_test.dart` (5) läuft am Ende über `lib/` und fängt
  die nächste feste Zahl unter einer Liste ab, bevor sie jemand sieht

## Wie weit eine Änderung reicht (`models/reichweite.dart`)

Ein Termin aus einer Wiederholung ist kein Termin, sondern einer von
vielen. Wer ihn löscht oder ändert, meint mal **nur diesen einen** (der
Zahnarzt fällt diese Woche aus), mal **alles ab hier** (ab Januar eine
Stunde später), mal **die ganze Serie** (das Training gibt es nicht
mehr). Raten kann die App das nicht — also fragt sie, mit derselben Frage
fürs Löschen und fürs Ändern (`week/serien_frage.dart`).

- `Reichweite.nurDieser` → `deleteEvent` / `updateEvent` auf die
  Wiederholung; das Plugin löst sie dafür aus der Serie heraus
- `dieserUndFolgende` → `deleteRecurring`/`updateRecurring` mit
  `EventSpan.thisAndFollowing`; die Serie wird an dieser Stelle geteilt
- `ganzeSerie` → dieselben mit `EventSpan.allEvents`
- Steht in der Kennung kein `@`, ist es gar keine Serie: dann wird einzeln
  gelöscht, **egal was gefragt war** — sonst wäre die Antwort auf eine
  Frage gemerkt, die niemand gestellt hat
- **Ein anderer Wochentag geht nur einzeln.** `updateRecurring` weist einen
  `start` zurück, den die Wiederholungsregel nicht hergibt (Dienstag bei
  einer Montagsserie). Das Formular sagt das dann auch so

## Löschen statt ausblenden

Im Blatt zu einem Termin stand früher nur „Ausblenden" — das versteckt
ihn hier und lässt ihn drüben stehen. Jetzt hängt es davon ab, wo der
Termin herkommt:

- **Handy-Kalender** (`dev_…`): der Knopf heißt **Löschen** und löscht
  wirklich — auf allen Geräten, die diesen Kalender haben. Bei einer Serie
  kommt vorher die Reichweiten-Frage, sonst eine schlichte Rückfrage
- **Abonnement aus dem Netz** (ICS-Adresse): weiter **Ausblenden**, denn
  dort darf die App nur lesen. Ein „Löschen", das nichts löscht, wäre
  eine Lüge, die beim nächsten Abruf auffliegt
- Nimmt der Kalender das Löschen nicht an (nur lesbar), steht
  „Ausblenden" als Ausweg in der Meldung — verstecken geht immer
- Einen **ganzen** Kalender versteckt man weiter in den Einstellungen

- **Weg ist sofort weg.** Das Loeschen selbst geht schnell, das Neulesen
  aller Kalender danach nicht (~10 s). Der Termin geht darum erst aus der
  Ansicht und dann drueben weg: `_verschwindend` haelt die Kennungen so
  lange fest, bis neu gelesen ist, sonst brachte ein Abruf, der noch
  unterwegs war, ihn zurueck. Nimmt der Kalender das Loeschen nicht an,
  kommt er zurueck in die Ansicht. `GeraeteKalenderService.betroffene`
  sagt, welche Geschwister mitgehen — bei „alle folgenden" eben nur die
  ab hier. Auch das Formular gibt die Reichweite zurück, damit es von
  dort genauso schnell geht

Tests: `test/reichweite_test.dart` (16), `test/serien_frage_test.dart` (4).

## Die Kalender des Handys (`services/geraete_kalender_service.dart`)

Was im Google-, Samsung- oder SIM-Kalender des Handys steht, liest die App
seit 12/2026 mit — und ändert es dort seit 12/2026 auch (siehe
*Ändern, wo der Termin liegt*).

So ein Kalender ist für den Rest der App eine `IcsSource` wie jedes Abo,
nur mit `device:<kalenderId>` als Adresse statt `https://…`. Das ist der
ganze Trick: Farbe, Ausblenden, „nur zur Info", die An- und Abfahrtszeiten
je Kalender, das Zusammenführen in der Woche, der Aktualisieren-Knopf und
die Meldung „… hat nicht geantwortet" gelten damit ohne eine Zeile neuen
Code auch für ihn.

| Was | Wo |
|-----|-----|
| Adresse erkennen und bauen | `GeraeteKalenderService.istGeraet / urlFuer / kalenderIdAus` |
| Abzweig beim Abruf | `IcsService._fetchSource` — `device:` geht in den Kalenderspeicher statt ins Netz |
| Aufnehmen | `IcsService.addGeraet(kalenderId, name, farbe:)` |
| Auswahl in den Einstellungen | `_addGeraet` (Knopf „Handy" neben „URL" und „Datei") |
| Termin umrechnen | `GeraeteKalenderService.ausEvent` (rein gerechnet, deshalb prüfbar) |

- **Beide Berechtigungen stehen im Manifest**, obwohl nur gelesen wird:
  `listCalendars` und `listEvents` verlangen im Plugin die volle Stufe
  (`CalendarAccessLevel.full`), und die gibt Android nur mit
  `READ_CALENDAR` **und** `WRITE_CALENDAR`
- Das Plugin löst **Serien schon in einzelne Termine auf**. Jede
  Wiederholung bekommt ihre eigene Kennung (`dev_<instanceId>`), alle teilen
  sich `outlookEventId = eventId` — daran hängt die Fahrzeit der ganzen
  Serie (`TravelService.seriesKeyOf`)
- `source: 'ics'` heißt in dieser App schlicht **importiert**. Daran hängt,
  dass die Zeiten im `TravelService` liegen und nicht am Termin
  (`storesOwnTimes`)
- Gelesen wird ein **Fenster**: `rueckblick` 180 Tage, `vorausschau` 400
  Tage. Ein Abo bringt immer alles mit, der Kalenderspeicher muss gefragt
  werden — und „alles" wären bei einer täglichen Serie über zehn Jahre
  ein paar tausend Termine. Wer weiter zurückblättert, sieht von dort
  nichts
- Abgesagte Termine (`EventStatus.canceled`) fallen weg. Auf dem Handy
  ausgeblendete Kalender stehen trotzdem zur Wahl — sonst suchte man sie
  hier vergebens; in der Auswahl steht es dabei
- Der Ort des Termins wird zur `address` und damit zum Kandidaten für die
  gerechnete Fahrzeit — genau das war bei den Abos lange der Fehler (siehe
  „Woher die Adresse kommt")
- Alles, was zum Plugin geht, lässt sich umlenken (`eventsHaken`,
  `kalenderHaken`, `rechtHolenHaken`, `rechtStandHaken`, dazu
  `haekenZurueck()` im `setUp`). Unter dem Plugin liegt ein echtes Android,
  im Test gibt es keins
- Geschrieben wird **nur, was der Mensch im Formular ändert** — kein
  Abgleich, keine zweite Richtung im Hintergrund. Die Frage „welche von
  zwei Fassungen gilt" stellt sich damit nicht

## Ändern, wo der Termin liegt (`GeraeteSchreiber.druebenAendern`)

Ein Termin aus dem Kalenderspeicher des Handys lässt sich in der App
öffnen, ändern und löschen — **in seinem eigenen Kalender**, ohne Kopie und
ohne Zielwahl. Tipp auf den Termin → *Ändern*.

Das ist der andere Weg als `schreiben()`: dort geht ein **eigener** Termin
der App in einen **gewählten** Kalender hinüber (Paartabelle, Ziel je
Termin, drei Schritte gegen Doppelte). Hier bleibt ein **fremder** Termin,
wo er ist.

| | `schreiben` | `druebenAendern` |
|---|---|---|
| Wessen Termin | der App (`source: 'app'`) | des Handys (`dev_…`) |
| Wohin | in den gewählten Kalender | in seinen eigenen |
| Kennung | gemerkt in `geraete_paare` | steckt im Termin: `dev_<instanceId>` |
| Doppelte möglich | ja, darum die drei Schritte | nein, es gibt nur einen |

- **Die Kennung steckt in der Kennung.** `dev_<instanceId>`, und genau die
  will `updateEvent`/`deleteEvent` haben. `instanzAus()` schneidet sie
  heraus, `istGeraeteTermin()` unterscheidet Handy-Kalender vom Abo aus dem
  Netz (in ein webcal schreibt niemand zurück)
- **Eine Wiederholung erkennt man am `@`:** das Plugin hängt an die Kennung
  der Serie den Zeitpunkt (`eventId@timestamp`). Was damit geschieht, sagt
  die [Reichweite](#wie-weit-eine-änderung-reicht-modelsreichweitedart)
- **Die Kennung einer Wiederholung ist unbeständig** (Plugin-Doku: „becomes
  invalid when the occurrence's start date changes"). Darum liest die Woche
  nach einer Änderung neu (`pufferVeralten()` + `_loadIcsEvents()`), und
  darum hängen Dinge wie *Ausblenden* oder *To-dos dürfen hinein* an einer
  Kennung, die ein Verschieben überleben muss — tut sie nicht
- **Das Formular zeigt im `drueben: true`-Modus nur, was drüben wirklich
  steht:** Titel, Zeit, Ort, Beschreibung. Kategorie, Wiederholung,
  Vorlage, An-/Abfahrt und die Zielwahl sind Dinge der App und bleiben weg
  (`_nurApp()`). An- und Abfahrt eines fremden Termins liegen ohnehin im
  `TravelService`, nicht am Termin — dafür gibt es den Knopf im
  Tipp-Dialog
- **Ein nur lesbarer Kalender sperrt das Speichern** und sagt es oben, statt
  den Menschen ins Leere tippen zu lassen
- *Übernehmen* gibt es weiterhin: wer den Termin wirklich der App geben
  will (eigene Kategorie, Wiederholung, Vorlage), bekommt die Kopie. Es ist
  nur nicht mehr der einzige Weg — und war als einziger Weg die Quelle der
  doppelten Termine
- *Ausblenden* ≠ *Löschen*: das eine versteckt ihn hier, das andere nimmt
  ihn drüben weg. Der Unterschied steht in beiden Texten

**Ohne Vorgabe geht es auch.** Die Zeile *Im Handy-Kalender* im Formular
steht jetzt immer, wenn es beschreibbare Kalender gibt — nicht erst, wenn
in den Einstellungen eine Vorgabe eingestellt ist. Sie heißt dann *Keiner
(keine Vorgabe)*. Eine Vorgabe ist eine Bequemlichkeit, keine Bedingung.

Tests: `test/drueben_aendern_test.dart` (Kennungen, Ändern, Löschen, das
Formular mit beschreibbarem und nur lesbarem Kalender),
`test/termin_blockiert_test.dart` (die Wahl ohne Vorgabe).

## Listen und Ordner für To-dos (`models/todo_liste.dart`, `services/listen_service.dart`, `todos/listen_schublade.dart`)

Wie bei Microsoft To Do: **Ordner** enthalten **Listen**, Listen enthalten
To-dos. Ein To-do gehört in genau eine Liste (`Todo.listeId`).

**Die Standardliste** (`ListenService.standardId == 'aufgaben'`, „Aufgaben")
fängt alles auf: `listeId == null` *und* eine Kennung, die es nicht mehr gibt,
zählen beide dazu (`ListenService.echteListe`). Darum kann kein To-do
unsichtbar werden — nicht durch eine gelöschte Liste, nicht durch eine
Sicherung von vor den Listen. Sie lässt sich nicht löschen, und `_mitStandard`
setzt sie beim Laden wieder davor, wenn eine Sicherung sie nicht mitbringt.

**Ein Ordner ist nur ein Name** an seinen Listen (`TodoListe.ordner`), genau
wie `Place.group` bei den Orten — keine zweite Tabelle, keine zweite
Verwaltung. Folgen davon:
- Einen *leeren* Ordner gibt es nicht. „Neuer Ordner" steht darum nicht für
  sich, sondern im Menü einer Liste („In Ordner" → „Neuer Ordner …")
- Umbenennen fasst alle Listen des Ordners an (`ordnerUmbenennen`)
- Die letzte Liste heraus, und der Ordner ist weg
- `ordnerAufloesen` lässt die Listen stehen — in ihnen stecken die To-dos

**Die Reihenfolge** steckt in der Liste selbst, nicht als Zahl am Eintrag
(wie bei den Kategorien): `sortieren(alt, neu)` verschiebt. Die Ordner stehen
in der Reihenfolge ihrer ersten Liste.

**Löschen einer Liste** hängt ihre To-dos in die Standardliste um
(`LocalService.todosUmhaengen`) — gelöscht wird keines. Der Dialog nennt die
Zahl, bevor er fragt.

**Wo das sichtbar wird:**
- `todos/listen_schublade.dart` — die Seitenleiste: „Alle To-dos", die Listen
  ohne Ordner, dann die Ordner als aufklappbare Gruppen. Verwalten
  (umbenennen, Farbe, einordnen, löschen) über das `⋮` an der Zeile. Ein
  Stream für den ganzen Bildschirm, nicht nur für den Rumpf: die Schublade
  braucht dieselben To-dos für ihre Zahlen
- `todos/todo_list_screen.dart` — filtert auf die offene Liste, zeigt sie im
  Titel; in der Gesamtschau steht der Listenname an jeder Karte
  (`TodoCard.zeigeListe`)
- `widgets/listen_picker.dart` — die Auswahl im Formular, gebaut wie der
  `CategoryPicker`. Neue To-dos landen in der offenen Liste
  (`TodoEditScreen.listeId`)
- `week_screen.dart` — `_poolKopf`/`_poolFilter` filtern die Todo-Leiste,
  `_TodoChip` trägt einen Farbpunkt. **Beides erst ab zwei Listen**: wer nie
  eine zweite anlegt, sieht nichts Neues

Eine Vorlage trägt die Liste mit (`listeId` steht nicht in
`Vorlage._nurEinmalig`): „Milch holen" gehört immer in „Einkauf". Eine Vorlage
von *vor* den Listen nennt keine — dann bleibt die offene Liste stehen, statt
in die Standardliste zu rutschen (`felder.containsKey('listeId')`).

## Vorlagen (`models/vorlage.dart`, `services/vorlagen_service.dart`, `vorlagen/`)

„Dienst Spät" ist immer acht Stunden lang, hat 20 Minuten Anfahrt und zehn
zurück, Kategorie Arbeit. Das jedes Mal neu einzustellen ist Arbeit für
nichts — die Vorlage trägt es, der Titel ruft es ab.

**Ein JSON-Beutel, keine Felderliste.** `Vorlage.felder` ist das `toJson()`
des Modells **minus** `_nurEinmalig` (Kennung, Zeiten, Stand, gestoppte
Zeiten, Herkunft, Outlook-/ICS-Kennungen). Damit trägt eine Vorlage alles,
was man einstellen kann, auch das, was es heute noch nicht gibt: ein neues
Einstell-Feld am Modell ist ohne Zutun dabei. Der Preis steht in
`_nurEinmalig`: ein neues Feld, das **nicht** in eine Vorlage gehört, muss
dort eingetragen werden.

**Der Titel steht nur in `name`.** `_gesiebt` wirft `title` aus den Feldern,
`aufTermin`/`aufTodo` setzen ihn aus `name`. Stünde er an beiden Stellen,
setzte eine umbenannte Vorlage weiter den alten Titel.

**Die Dauer ist eine Einstellung, Start und Ende sind es nicht.**
`dauerMinuten` gibt es nur beim Termin (ein To-do hat `estimatedMinutes`).
`aufTermin` lässt den gewählten Beginn stehen und rückt nur das Ende: wer den
Termin auf 14 Uhr gelegt hat und dann „Dienst Spät" wählt, will 14–22 Uhr.
`aufTodo` lässt `scheduledDate`/`-Hour`/`-Minute` und `createdAt` stehen.

**Die Suche verzeiht (`vorlagen/vorlagensuche.dart`).** `bewertung` gibt
Stufen, klein ist besser: 0 genau, 1 Anfang, 2 Wortanfang, 3 enthalten,
`4+d` Tippfehler am Anfang, `7+d` Tippfehler in einem späteren Wort, `null`
passt nicht. Die Nachsicht wächst mit der Eingabe (`nachsicht`: ein Fehler je
vier Zeichen, höchstens drei) — unter vier Zeichen wird nichts verziehen,
sonst passt bei „Di" die halbe Liste. `abstand` ist Damerau-Levenshtein: zwei
vertauschte Nachbarn sind **ein** Fehler, weil genau das beim Tippen
passiert. `schlicht` macht ä→ae, ö→oe, ü→ue, ß→ss und wirft alles weg, was
kein Buchstabe und keine Zahl ist. Reine Rechnung — keine Datenbank, keine
Uhr, kein Bildschirm.

**Wo es im Bildschirm hängt.** `widgets/vorlagen_feld.dart` ist das Titelfeld
(ein `RawAutocomplete`, das den `_titleCtrl` des Bildschirms weiterbenutzt).
Gewählt wird über `gewaehlt:`; der Bildschirm füllt sein Formular dann aus
`v.aufTermin(_bauen())` bzw. `v.aufTodo(_bauen())`. `_bauen()` gibt das
Modell, wie es gerade im Formular steht — **ohne** zu speichern; `_save()`
benutzt dasselbe `_bauen()`, damit beide nie auseinanderlaufen. Angelegt
werden Vorlagen unten im Termin- bzw. To-do-Bildschirm („Als Vorlage
speichern"), verwaltet in den Einstellungen (`vorlagen/vorlagen_screen.dart`:
umbenennen, löschen).

**Gleicher Name derselben Art ersetzt.** Wer „Dienst Spät" zum zweiten Mal
speichert, bessert nach; Kennung und Benutzt-Zähler bleiben. Zwei
gleichnamige Vorschläge wären im Dropdown nicht zu unterscheiden — darum gibt
`umbenennen` `false`, wenn der Name schon belegt ist.

Tests: `test/vorlagen_test.dart` (Modell und Speicher),
`test/vorlagensuche_test.dart` (die Suche),
`test/vorlagen_feld_test.dart` (das Dropdown).

## Der Sog am Rand (`week/randzug.dart`)

Ein Zug endete am Bildschirmrand: wer um 9 Uhr anfasst und auf 18 Uhr will,
musste loslassen, scrollen und neu anfassen — und beim Loslassen liegt das
To-do schon irgendwo. Hält man es jetzt an die obere oder untere Kante,
läuft die Ansicht dorthin weiter.

Drei Dinge daran sind nicht beliebig:

- **Das Tempo steht in Stunden je Sekunde**, nicht in Pixeln (0,5 am inneren
  Rand der Zone bis 4,0 ganz außen). Dieselbe Pixelzahl heißt bei 60 px je
  Stunde einen halben Tag und bei 720 px ein paar Minuten; der Lauf muss sich
  nach der Zeitachse richten. Jenseits der Kante bleibt es beim schnellsten
  Lauf — der Finger darf die Ansicht verlassen.
- **Der Horcher sitzt über dem ganzen Scaffold**, nicht um den Zeitbereich.
  Zeigerereignisse gehen nach dem Aufsetzen immer denselben Weg wie beim
  ersten Druck; säße er enger, bekäme ein Zug aus der Todo-Leiste nie einen
  Sog. Und er nimmt den **Finger**, nicht `details.offset` aus dem
  DragTarget: das meint die obere Kante des Gezogenen und steht bei feinem
  Raster hunderte Pixel darüber.
- **Nach jedem Stück Lauf wird die Vorschau nachgezogen**
  (`SnapState.nachziehen()` → `nachzugNotifier` → `_rasterGeaendert`). Der
  Finger steht still, aber unter ihm ist eine andere Uhrzeit; ohne das
  verspräche der Platzhalter die alte und abgelegt würde die neue.

`SnapState.zugLaeuft` ist dafür eine **eigene** Flagge: `isDraggingNotifier`
geht erst an, wenn der Finger einen Moment ruht (sie steuert Blase und
Zoom-Leiter), und so lange darf der Sog nicht warten.

## Woran der Zoom sich festhaelt (`week/zoomanker.dart`)

Rastet die Leiter während eines Zuges feiner, dehnt sich der Tag unter dem
Finger auseinander. Eine Stelle auf dem Glas muss ihre Uhrzeit behalten —
alle anderen wandern.

Früher war das die **Mitte des Sichtfeldes**. Richtig, solange niemand etwas
hält. Während eines Zuges falsch: das Gezogene rutscht unter dem Finger weg,
und je weiter es von der Mitte entfernt war, desto weiter — der Zoom
vergrößert die Stunde davor statt der, auf die man zielt.

Jetzt hält sich der Zoom am **Finger** fest (`Zoomanker.anker`, der Punkt
kommt aus `Randzug.zeigerPunkt`). Das Gezogene bleibt liegen, wo es liegt,
und das Raster wächst darum herum. Ohne laufenden Zug bleibt es bei der
Mitte.

`Zoomanker.neueStelle` ist die Umrechnung: `((stelle + anker) * faktor -
anker)`, am Ende auf den Scrollbereich begrenzt. Der Anker wird **vor** dem
`setState` abgegriffen — danach steht die Geometrie schon auf der neuen
Stundenhöhe. Ein Finger außerhalb des Feldes (beim Sog am Rand der Normalfall)
wird auf die Kante geholt, sonst katapultiert der Sprung die Ansicht weg.

## Nur im Termin (`week/terminbindung.dart`)

Manches lässt sich nur **während** eines Termins tun: die Abrechnung im
Dienst, der Anruf im Büro. Ein To-do trägt dafür zwei Bedingungen, beide
freiwillig, beide verengend:

| Feld | Heißt |
|---|---|
| `requiredCategory` | nur Termine dieser Kategorie |
| `requiredCalendarId` | nur Termine aus diesem Kalender |

Die Kalender-Id ist die eines Abos oder `TravelService.ownCalendarId`
(`'app'`) — **dieselbe Id, unter der ein Kalender seine An-/Abfahrtszeiten
hat**, also `TravelService.calendarIdOf(event)`. Kein zweites Id-System.

Gilt nur in den Planungsmodi `categoryEvent` und `opportunistic`
(`Terminbindung.giltFuer`). Wer den Modus wegstellt, verliert beide
Bedingungen — sonst stünde am To-do eine Bedingung, die niemand mehr sieht.

`Terminbindung` ist reine Rechnung: kein Bildschirm, keine Datenbank, keine
Uhr. `week_screen._findNextValidSlot` fragt nur noch `gastgeber(...)`.

**Der Sonderfall, der die Regel erklärt:** importierte Termine tragen **alle**
die Kategorie `work` (`_parseIcs` setzt sie hart). Ein To-do „im Termin,
Kategorie Arbeit" würde damit auch im Dienstplan eines anderen Menschen
landen. Darum beherbergt ein Termin **nur zur Kenntnis** nur dann, wenn der
Kalender ausdrücklich gewählt ist — „das mache ich, während sie arbeitet" ist
eine zulässige Ansage, ein Versehen über die Kategorie nicht. Dafür bekommt
`_timedEventsOnDay` das Flag `mitNurInfo`; für freie Zeit bleibt es bei
`false`.

Ein To-do auf einen Termin **ziehen** setzt beides
(`week_screen._onTodoDroppedOnEvent`): Kategorie **und** Kalender des
Termins. Vorher zählte danach jeder gleich kategorisierte Termin aus jedem
Kalender.

Wird ein Abo **entfernt**, löst `LocalService.loeseKalenderBindung(id)` die
Bindung und die Einstellungen sagen, wie viele To-dos betroffen waren — sonst
hängt ein To-do an einer Id, die es nicht mehr gibt, und findet nie wieder
einen Platz. Ein **ausgeblendetes** Abo liefert ebenfalls keine Termine; der
To-do-Bildschirm schreibt das unter die Auswahl, statt es die Planung
ausbaden zu lassen.

## Ein To-do in die Hand nehmen (`week_screen`, `week/todo_blatt.dart`)

Die Leiste unter der Woche war eine Reihe Kacheln zum langen Halten und
Ziehen. Bei zwanzig offenen To-dos hiess Einplanen: seitwaerts durch die
Leiste suchen, dann im Kalender zur Stunde scrollen — und weil ein Zug mit
dem Finger beides nicht gleichzeitig kann, dazwischen hin und her. Vier
Wege fuehren jetzt hinein, und alle enden an derselben Stelle:

| Weg | Wo | Was passiert |
|-----|-----|-----|
| Antippen | Kachel in der Leiste | nimmt das To-do **in die Hand** (`_inDerHand`), nochmal antippen legt es zurueck |
| Tippen | irgendwo in den Kalender | setzt es ab (`_ausDerHand` → `_onTodoDrop`), gerastet wie beim Ziehen |
| Freier Platz | Knopf in der Handleiste | `_findNextValidSlot` sucht bis 30 Tage voraus, die Ansicht springt mit |
| Wisch nach oben / `+N` | Leiste | `TodoBlatt` — alle untereinander, mit Suche; ein Tipp legt es in die Hand |

**Das Ziehen bleibt.** Fuer den kurzen Weg ist es schneller, und es setzt
ein To-do auch direkt auf einen Termin (`_onTodoDroppedOnEvent`) — das kann
der Tipp nicht.

**Warum eine Flaeche ueber der ganzen Spalte.** Liegt etwas in der Hand,
legt `WeekDayColumn` (`tippModus`) ein `Positioned.fill` **ueber** alle
Bloecke. Sonst muesste man zwischen den Terminen zielen, und in einem vollen
Tag ist dort nichts zu treffen. Es faengt nur Tipps ab: Scrollen und
Blaettern gehen weiter, und genau das ist der Sinn der Sache — zwischen
Waehlen und Absetzen darf man sich bewegen.

**Hoechstens acht Kacheln** (`_maxKacheln`), danach eine Kachel `+N` ins
Blatt. Mehr hiesse wieder seitwaerts suchen.

**Der Status-Dialog haengt am Namen in der Handleiste**, nicht mehr an der
Kachel: die Leiste ist zum Einplanen da, und das war bisher nur mit Ziehen
zu haben. Anhalten, abhaken und so weiter sind damit einen Tipp weiter, nicht
verloren.

### Den ersten Platz bekommt die App selbst

Ein gebundenes To-do (`Terminbindung.brauchtErstenPlatz`) bleibt **nicht** in
der Leiste unten liegen: `week_screen._planeGebundeneOhneZeit` legt es in den
nächsten passenden Termin, einmal je Planungsdurchgang. Alles andere bleibt
liegen — wann ein gewöhnliches To-do drankommt, entscheidet der Mensch.

Findet die Suche in 30 Tagen keinen Termin, merkt sich `_noSlotTodos` das
To-do, sonst liefe dieselbe 30-Tage-Suche jede Minute und die Meldung käme im
Takt wieder.

### Das To-do folgt seinem Termin

Ein gebundenes To-do gehört in **den Termin**, nicht an die Stelle, an der
der Termin mal lag. Verschiebt man den Dienst — von Hand oder weil das
Abonnement einen neuen Plan liefert —, blieb es früher dort stehen und
wartete darauf, überfällig zu werden; auf einem Tag ohne Termin hing es dann
an der Jetzt-Linie und wanderte Minute für Minute mit.

`week_screen._folgeDemTermin` prüft darum je Durchgang:
`Terminbindung.stehtIn(todo, …)` — liegt der Block noch ganz in einem
Termin, der ihn beherbergen darf? Wenn nicht, sucht `_findNextValidSlot`
**ab jetzt** den nächsten. Angesehen werden alle offenen To-dos mit Uhrzeit
ab heute (`LocalService.getOpenTodosMitZeitAb`), nicht nur die von heute: der
Dienst, der sich verschiebt, kann nächste Woche sein.

Drei Dinge, die dabei leicht schiefgehen:

- Der Block zählt **An- und Abfahrt mit**, genau wie die Platzsuche. Sonst
  gälte ein To-do als zuhause, dessen Anfahrt längst vor dem Termin beginnt.
- Der Aufrufer reicht auch die Termine des **Vortags** herein. Eine
  Nachtschicht steht im Vorrat unter ihrem Anfangstag; ohne das wäre ein
  To-do um 2 Uhr morgens heimatlos und spränge weg.
- Nicht angefasst wird, was läuft oder pausiert, und was **fest** ist. „Fest"
  ist damit der Weg, ein gebundenes To-do absichtlich außerhalb eines Termins
  stehen zu lassen — sonst holt der nächste Durchgang es zurück.

### Der Planungsvorrat (`week/planungsvorrat.dart`)

`_events`/`_icsEvents` halten nur, was die Ansicht **zeigt** — eine Woche,
im Monatsraster einen Monat. Die Platzsuche geht aber 30 Tage voraus und sah
dahinter nur leere Tage: der Dienst nächsten Montag galt als nicht vorhanden
(„kein Platz"), und „nur frei" hätte ein To-do mitten in einen Termin gelegt,
von dem sie nichts wusste.

Darum holt `_holeVorrat()` die Termine aus der **Datenbank**
(`LocalService.getAllEvents`) und aus dem **Abo-Puffer**
(`IcsService.gepufferteEvents`, 15 Minuten) — einmal je Durchgang, und nur
wenn wirklich etwas zu planen ist (`_vorrat` ist sonst `null` und wird nie
gebaut). Die Planung läuft jede Minute; ohne Puffer wäre das ein Netzabruf je
Minute.

`Planungsvorrat` selbst ist reine Rechnung: nach Tagen sortiert, Ganztägiges
getrennt, `amTag(mitNurInfo:)` für die Gastgebersuche.

**Abgehakt wird trotzdem überall.** Die Bindung steuert, wohin die App das
To-do *plant*, nicht was man selbst darf: Haken und Ziehen von Hand bleiben
frei.

## Serien-Erinnerungen

`ReminderService.evaluateAll()` plant die Notifications. Aufgerufen wird sie
an zwei Stellen — beim App-Start (`main.dart`, nach Seeding) und nach dem
Speichern im `reminder_edit_screen`. Vorher existierte die Methode, wurde aber
nie aufgerufen: es wurde also nie eine Erinnerung eingeplant.

- `evaluateAll()` **wirft nie** — jede Erinnerung ist einzeln abgesichert,
  damit eine fehlschlagende (Kalenderabruf ohne Netz) die übrigen nicht
  verhindert; Fehler landen im Protokoll
- Beide Aufrufe sind `unawaited`, der Kalenderabruf darf weder den App-Start
  noch das Schließen des Bildschirms aufhalten
- Auslöser ist ein Termin aus den **ICS-Abos**, gesucht von
  `ReminderService.findEventOnDay`. Bis 11/2026 fragte das die
  Microsoft-Graph-API über `OutlookService` — die war nie eingerichtet
  (Platzhalter-Client-Id), also stand im Bildschirm immer "Kein Outlook
  verbunden" und keine Fallback-Regel konnte je greifen. `OutlookService` ist
  entfernt; `SeriesReminder.calendarSourceId` hält jetzt die Id der ICS-Quelle
  (alter JSON-Schlüssel `outlookCalendarId` wird noch gelesen)

## Liegengebliebenes nachholen (`week/nachholen.dart`)

Was gestern offen blieb, holt `_carryOverOpenTodos` auf heute — **auf jetzt**,
nicht auf die alte Uhrzeit. Dass etwas gestern um neun dran war, sagt nichts
darüber, was heute um neun los ist.

- **Jetzt-Kante**: `Nachholen.fruehestens(jetzt)` = jetzt **plus**
  `vorlauf` (5 Min.), nach hinten auf 23:59 begrenzt. Nicht davor: ein Block,
  der schon angefangen hat, hängt hinter der Jetzt-Linie und sieht aus wie
  etwas Verpasstes. Gerechnet wird mit dem **ganzen** Block — auch die
  Anfahrt liegt damit in der Zukunft, sonst wäre man schon zu spät los.
  Der Auto-Shift benutzt dieselbe Kante, das To-do steht also immer 0–5
  Minuten **vor** der Jetzt-Linie und springt alle fünf Minuten nach
- **Nacheinander**: `Nachholen.plan()` reiht die liegengebliebenen To-dos ab
  der Kante auf, mit dem ganzen Block (Anfahrt + Dauer + Heimweg), und gibt
  die Uhrzeit des To-dos selbst zurück
- **Um die Termine herum**: `Nachholen.belegteZeiten()` nimmt nur die
  **echten** Termine. Was nur zur Kenntnis dasteht, belegt nichts — darüber
  darf ein To-do liegen; Ganztägiges auch nicht, sonst wäre der Tag weg.
  Der Schalter dafür steht je abonniertem Kalender in den Einstellungen und
  je Termin im Termin-Dialog („Nur zur Info")
- **Eine Rechnung für beide**: Nachholen und Auto-Shift benutzen dieselbe
  Belegung und dieselbe Kante. Täten sie das nicht, schöbe jeder Durchgang
  die To-dos aufs Neue hin und her
- `_belegteZeitenHeute()` merkt sich den letzten Stand von heute. `_events`
  und `_icsEvents` halten nur den **sichtbaren** Zeitraum — blättert man eine
  Woche weiter, wären die heutigen Termine weg und der Shift legte das
  nächste To-do mitten in den Dienst

Tests: `test/nachholen_test.dart` (rein gerechnet, ohne Bildschirm und ohne
Datenbank), `test/carry_over_test.dart` (welche To-dos überhaupt eingesammelt
werden).

## Am Rand ziehen: Anfang und Ende einzeln (`week/zeit_griffe.dart`)

Lange drücken verschiebt den ganzen Block — das bleibt. **Nach dem
Loslassen** stehen für `ZeitGriffe.sichtbar` (6 Sekunden) zwei Griffe
bereit: oben der Anfang, unten das Ende.

- **Warum nicht dauerhaft:** ein Block ist oft nur ein paar Pixel hoch. Ein
  ständiger Griff darauf fräße die Fläche zum Antippen, und beim Rollen
  durch den Tag käme man ihm fortwährend in die Quere
- **Raster: fest 5 Minuten** (`griffRaster`), **nicht** die Leiter vom
  Verschieben (30 → 15 → 5 → 1, je länger man hält). Dort wandert der
  Finger ohnehin; am Griff zieht man kurz und genau
- **Kürzer als 5 Minuten wird nichts** (`griffMindestens`); die Uhrzeit
  unter dem Finger steht währenddessen am Griff
- **Der Block wird schon beim Ziehen so gezeichnet, wie er danach liegt**
  (`_mitGriff`) — sonst zieht man blind
- **Angeschnittene Blöcke bekommen keine Griffe:** läuft ein Termin über
  Mitternacht, wäre der sichtbare Rand nicht sein Anfang oder Ende
- **Eingeplante To-dos auch** (`onTodoZiehen`): dort ändert sich der Anfang
  und `estimatedMinutes`
- **Gespeichert wird wie beim Verschieben** (`_onEventZiehen`): ein Termin
  aus einem Abo wird dabei übernommen, denn in ein webcal schreibt
  niemand zurück
- Die Uhr wird angehalten, solange ein Finger am Griff liegt, und läuft
  danach neu; verschwindet die Spalte, verschwinden auch die Griffe

Tests: `test/zeit_griffe_test.dart` (9).

## Einfüge-Vorschau beim Ziehen (`week/week_day_column.dart`)

Während ein To-do oder ein Termin über dem Raster hängt, steht dort ein
gestrichelter Kasten in der **tatsächlichen Dauer** des Gezogenen — mit der
Uhrzeit darin (`08:30 – 09:00`, in der schmalen Wochenspalte nur `08:30`).
Das ist die Antwort auf „wo landet das, wenn ich jetzt loslasse".

- Zustand ist ein `ValueNotifier<({int minute, int dauer})?>`. `null` heißt
  **hier landet gerade nichts** — kein Platzhalter. Dart-Records vergleichen
  sich von selbst, der Notifier meldet also nur echte Änderungen
- Gestrichelt, nicht gefüllt: ein zweiter satter Block sähe aus wie ein
  zweiter Termin. `_StrichRand` malt den Rand über `Path.computeMetrics()`
- Die Vorschau erscheint **erst nach der Schonzeit** (250 ms, `_acceptTimer`),
  mit der ein fremder Tag einen Zug annimmt. Damit ist die Schonzeit zum
  ersten Mal sichtbar, statt den Benutzer raten zu lassen
- `_gerasteteMinute()` rechnet **einmal** und versorgt Vorschau, Zeit-Pille
  und `_handleDrop`. Vorher rechnete das Ablegen eigenständig, und die Pille
  blieb nach einem Leiter-Schritt auf der alten Uhrzeit stehen
- **`DragTargetDetails.offset` ist die linke obere Ecke des gezogenen Bildes,
  nicht der Finger** (Finger minus Greifpunkt). In Tests muss der Greifpunkt
  deshalb aus der Geometrie kommen (`t.getRect(...)`), nicht geraten werden
- Weil die Leiter (30 → 15 → 5 → 1 Min.) auch rastet, wenn der Finger
  stillsteht, hängt die Spalte am `snapNotifier` und rechnet mit dem
  gemerkten letzten Punkt neu
- **Die Stelle liegt `WeekDayColumn.fingerLuft` (36 px) über dem Finger**,
  sonst deckt die Hand genau das zu, was man lesen will. In Pixeln, nicht in
  Minuten: beim Hineinzoomen wird der Finger nicht kleiner, also sind es bei
  60 px/h eine halbe Stunde und bei 150 px/h gut 14 Minuten. Beim **Tippen**
  gilt die Luft nicht (`luft: false`) — dort ist nichts zu sehen, was die
  Hand verdecken könnte, und eine verschobene Uhrzeit wäre nur eine
  Überraschung. Tests, die auf eine Uhrzeit zielen, müssen den Finger um
  diese Luft **tiefer** ansetzen

Tests: `test/einfuegestelle_test.dart` (Spalte 300×360, 8–14 Uhr bei 60 px/h,
damit 1 px = 1 Minute ist).

### Lange drücken legt einen Termin an

Wie in Outlook: auf eine freie Stelle drücken und halten, beim Halten steht
dort dasselbe durchscheinende Abbild wie beim Ziehen — eine Stunde lang —
und beim **Loslassen** geht das Terminfenster auf, mit der Uhrzeit unter dem
Finger. Angelegt wird erst beim Speichern.

- Die Fläche liegt im Stapel **unter** den Blöcken. Sonst wäre das
  Verschieben kaputt: dort ist der lange Druck schon an
  `LongPressDraggable` vergeben. `HitTestBehavior.translucent`, damit das
  Raster darunter sichtbar bleibt
- Liegt ein To-do in der Hand, fängt die Tipp-Fläche ganz oben alles ab —
  dann kommt hier nichts an, und das ist richtig so
- `_haelt` merkt, dass **dieses** Halten die Vorschau gesetzt hat: derselbe
  `ValueNotifier` gehört sonst dem Ziehen
- Die Spalte sagt nur die Uhrzeit, das Formular macht die Woche auf
  (`onNeuerTermin`) — `EventEditScreen(start: ...)`
- Das Abbild sitzt dieselben 36 px über dem Finger wie beim Ziehen
- Ein kurzer Tipp legt weiterhin nichts an, und ein Zug scrollt weiterhin:
  der lange Druck gewinnt nur, wenn der Finger erst einmal liegen bleibt
- **Wer still hält, zoomt heran.** Dieselbe Leiter wie beim Ziehen
  (30 → 15 → 5 → 1 Min., `SnapState`): `begin()` beim Drücken,
  ein Ruhe-Zeitgeber von 600 ms wie in `_onDragMove`, `stop()` beim
  Loslassen. Nach jedem Zoomschritt rechnet `_rasterGeaendert()` die
  Vorschau aus dem gemerkten Fingerpunkt neu — unter demselben Finger
  liegt sonst eine andere Uhrzeit, als die Vorschau verspricht
- **Seitwärts wechselt der Tag.** Die Geste gehört der Spalte, in der der
  Finger aufsetzt — eine Spalte kann in einer anderen aber nichts malen.
  Darum liegt die Haltevorschau in `Haltestelle.wo` (Tag, Minute, Dauer),
  gemeinsam für alle Spalten: die haltende schreibt hinein, jede zeichnet,
  wenn der Tag ihrer ist. `_tagUnter()` rechnet den Tag aus dem waagerechten
  Abstand zur eigenen Spalte (alle sind gleich breit) und begrenzt ihn auf
  `wochenStart` … `+ tageSichtbar - 1`. Die Uhrzeit rechnet weiterhin die
  haltende Spalte: senkrecht sind alle gleich
- **Die Fläche braucht einen `ValueKey`**, und das ist keine Zierde:
  sobald das feinere Raster seine Hilfslinien in den Stapel schiebt, rücken
  alle Kinder dahinter eine Stelle weiter. Ohne Schlüssel vergleicht Flutter
  nach Position, trifft auf dasselbe `Positioned`, aktualisiert es mit einem
  anderen Kind — und der `GestureDetector` darin ist mitsamt der laufenden
  Geste weg. Der Fehler sieht aus wie „das Loslassen kommt nicht an"

Tests: `test/neuer_termin_halten_test.dart` — Vorschau beim Halten, Rasten
beim Nachziehen, Tipp ohne Wirkung, der Termin unter dem Finger wird
aufgenommen statt angelegt, und dasselbe in der echten Wochenansicht mit
ihren Scrollern.

## Sonnenstand hinter dem Tag (`week/sonnen_schicht.dart`, `models/sonnenlauf.dart`)

Hinter jeder Tagesspalte liegt ein Farbverlauf: Nacht, erstes Licht, blaue
Stunde, die Glut am Horizont, Tageslicht — und abends dasselbe rückwärts.
Die Zeiten kommen aus dem Standort, jeder Tag der Woche hat seine eigenen.

- **Nachts ist die Farbe durchsichtig.** Die App ist ohnehin dunkel; noch
  dunkler würde nur die Schrift schlucken. Hell wird dazugemalt, nicht
  Dunkel dazu
- Die Schicht liegt **ganz unten** im Stapel der Tagesspalte. Raster,
  Termine und To-dos liegen darüber und bleiben lesbar
- Vier Winkel, nicht zwei: 90,833° (der obere Rand berührt den Horizont),
  96° (bürgerliche Dämmerung) und 102° (erstes/letztes Licht). Der Verlauf
  fängt beim ersten Licht an — die bürgerliche Dämmerung allein dauert hier
  keine halbe Stunde, und ein Verlauf über eine halbe Stunde ist ein Strich
- `DaylightService.sonnenlauf(tag)` gibt **null ohne Standort**: lieber
  keine Sonne als eine erfundene. Die Ersatzzeiten aus den Einstellungen
  (6/20 Uhr) gelten nur für To-dos, die Tageslicht brauchen — im Bild wären
  sie eine Lüge
- Der Standort wird **grob gemerkt** (drei Nachkommastellen, rund hundert
  Meter) und überdauert den Neustart. Sonst stünde der Kalender nach jedem
  Start ohne Sonne da, bis das GPS antwortet — und in der Wohnung antwortet
  es manchmal gar nicht. Er landet damit auch in der Sicherung: die ist
  ohnehin wie ein Tagebuch zu behandeln
- Polarfälle sind echte Fälle, keine Ausnahmen: `durchgehendHell` malt den
  ganzen Tag hell, `durchgehendDunkel` malt gar nichts, und „Sonne kommt
  nicht über den Horizont, es dämmert aber" gibt einen hellen Bogen um
  Mittag ohne Glut
- An kurzen Tagen überholen sich die Stützpunkte sonst (zwei Übergänge von
  je 50 Minuten passen nicht in eine halbe Stunde Sonne). `lichtpunkte()`
  macht die Liste **streng aufsteigend** — ein Verlauf mit rückläufigen
  Stellen bringt Flutter zum Anhalten
- Der Schalter sitzt in den Einstellungen und hängt an
  `DaylightService.sonneAn` (ein `ValueNotifier`). Die Einstellungen sind
  ein **Reiter neben** der Wochenansicht, kein Blatt darüber: ohne den
  Notifier käme ein Umlegen erst beim nächsten Start an

Tests: `test/sonne_test.dart`. Sie prüfen die **Tageslänge**, nicht die Uhr:
gerechnet wird in Ortszeit, und im Test läuft alles in UTC. Bremen im Juni
16 h 55, im Dezember 7 h 47, zur Tagundnachtgleiche 12 h 08; Tromsø im Juni
durchgehend hell, im Dezember nur Dämmerung. Die vereinfachte NOAA-Rechnung
liegt im Winter gut eine Viertelstunde daneben — für einen Farbverlauf
reicht das, für einen Flugplan nicht.

## Ans Losfahren erinnern (`services/departure_reminder_service.dart`)

Meldet sich vor der **Abfahrt**, nicht vor dem Termin: wer um 8:00 anfangen
muss und 20 Minuten fährt, bekommt um 7:35 Bescheid (5 Minuten Vorlauf ist
die Vorgabe). Ohne Anfahrtszeit gibt es nichts loszufahren — keine Meldung.

- Einstellbar in den Einstellungen unter *Benachrichtigungen*: an/aus,
  Vorlauf (0 – 30 Min.) und **wie eindringlich** (`ReminderUrgency`:
  still / normal / dringend / wie ein Wecker)
- **Je Stufe ein eigener Android-Kanal.** Die Wichtigkeit eines Kanals steht
  ab seiner Anlage fest, Android ignoriert jede spätere Änderung. Darum
  `channelId(stufe) = 'abfahrt_<id>'` und nicht ein Kanal mit wechselnder
  Einstellung. Die Zuordnung Stufe → Android steht allein in
  `ReminderService.androidFuer()`
- *Wie ein Wecker* läuft über `AudioAttributesUsage.alarm`: die
  Benachrichtigungs-Lautstärke geht beim Stummschalten mit, die
  Alarm-Lautstärke nicht
- `plan()` ist **reine Rechnung** (Termine, To-dos, `now`, Vorlauf → Liste)
  und darum ohne Datenbank und ohne Android prüfbar. Minuten-Arithmetik statt
  `Duration`, damit die Zeitumstellung nicht die Uhrzeit verschiebt
- Gerechnet wird auf **aufgelösten** Terminen (`TravelService.resolveAll`):
  die Anfahrt eines importierten Termins steht am Kalender, nicht am Termin
- Abo-Termine kommen über `IcsService.fetchEventsOhneUebernommene()` —
  ein übernommener (verschobener) Abo-Termin liegt sonst doppelt vor und
  klingelt zweimal, einmal zur alten Uhrzeit
- Horizont 7 Tage (länger als beim Ortsvorschlag): wer übers Wochenende nicht
  in die App schaut, soll Montag trotzdem gewarnt werden
- `scheduleAll()` läuft nach **jedem** Speichern, Verschieben und Löschen,
  wirft nie und läuft immer nur einmal gleichzeitig (`_laeuft`/`_nochmal`).
  Die Abos werden dabei höchstens alle 15 Minuten neu geholt
- Gestellte Meldungen stehen in `departure_scheduled`; was beim nächsten
  Durchgang fehlt, wird abgesagt. Sonst klingelt ein gelöschter Termin weiter

### Hinweis auf ein anstehendes To-do

Derselbe Dienst, aber ein anderer Anlass: nicht ans Losfahren, sondern ans
**Anfangen**. `planAnstehend()` meldet sich die eingestellten Minuten vor
einem eingeplanten To-do (Vorgabe 10, `0` = aus, Schlüssel
`todo_reminder_minutes`).

- **Eigene Einstellung, nicht am Schalter fürs Losfahren.** Die meisten
  To-dos haben keinen Weg; wer nie irgendwo hinfährt, bekäme sonst nie
  einen Hinweis
- **Wer schon zum Losfahren geweckt wird, bekommt keinen zweiten.**
  `ohne:` nimmt die Kennungen aus `plan()` entgegen — „um 16:40 los" und
  „steht um 17:00 an" sagen zweimal dasselbe
- **Eigene Meldungskennung** (`anstehendId`, aus `'anstehend:<id>'`): mit
  derselben Zahl überschriebe die eine Meldung die andere
- **Eigener Kanal** `todo_anstehend_<stufe>`: wer das Losfahren laut haben
  will, muss darum nicht jedes To-do laut bekommen
- Rein gerechnet wie `plan()`, mit Minuten-Arithmetik und demselben
  Horizont von 7 Tagen

Tests: `test/abfahrt_test.dart`.

### Auf dem Sperrbildschirm steuern (`services/sperrbildschirm_service.dart`)

Anstehende To-dos starten, pausieren und beenden, **ohne die App zu öffnen**.
Zu jedem To-do, das in den nächsten Stunden ansteht, steht eine Meldung mit
zwei Knöpfen auf dem Sperrbildschirm. Wie viele Stunden vorher, steht in den
Einstellungen (`todo_sperr_stunden`, Vorgabe 2, `0` = aus).

- **Wer dorthin gehört** (`anstehende()`, rein): was in den eingestellten
  Stunden anfängt; dazu alles, was **läuft oder pausiert** — sonst ließe es
  sich nicht mehr beenden, und genau das ist der Knopf, den man dann braucht.
  Was länger als die geplante Dauer plus `nachlaufMinuten` (60) vorbei ist,
  fällt wieder weg
- **Wann sie von selbst kommt** (`wecker()`): `Anfang − Stunden`, über
  denselben AlarmManager wie die übrigen Meldungen. Ohne das erschiene sie
  erst, wenn man die App zufällig öffnet — also gerade dann nicht, wenn sie
  gebraucht wird
- **Welche Knöpfe** (`TodoLauf.knoepfe`): offen → *Start*, *Fertig*; läuft →
  *Pause*, *Fertig*; pausiert → *Weiter*, *Fertig*. Höchstens zwei, mehr zeigt
  Android auf dem Sperrbildschirm nicht verlässlich
- **Die Reihenfolge und das Aufklappen.** Vorn steht, was läuft oder
  pausiert — das ist das, woran man gerade sitzt —, dann der Rest nach
  Anfangszeit. Der erste bekommt einen **eigenen Kanal**
  (`todo_sperre_naechst`, normale Stufe) und `BigTextStyleInformation`; die
  übrigen bleiben leise (`Importance.low`). Beides zusammen macht den
  Unterschied: leise Meldungen stellt Android ab Android 12 in einen eigenen
  Abschnitt *unter* die übrigen, und nur ein aufgeklappter Eintrag zeigt
  seine Knöpfe, ohne dass man ihn erst auseinanderzieht
- **`when` ordnet, zeigt aber nichts** (`reihung()`): Android sortiert
  innerhalb einer Stufe das **neueste** `when` nach oben, gewollt ist das
  früheste. Also wird die Anfangszeit umgedreht (`_wendepunkt - Anfang`) und
  mit `showWhen: false` versteckt. Ein `sortKey` wäre das Richtige, den gibt
  das Plugin aber nicht heraus
- **Ein Kanalwechsel greift nicht an Ort und Stelle.** Wird aus der oberen
  Meldung eine untere, muss sie erst weg und dann neu gestellt werden —
  Android übernimmt den neuen Kanal bei einer Aktualisierung nicht. Welche
  die obere war, steht in `todo_sperr_oben`; abgesagt werden nur die beiden
  Betroffenen, und nur wenn sie gleich wieder gestellt werden
- Nach einem Knopfdruck zeichnet `behandeln()` **alles** neu
  (`aktualisieren()`), nicht nur die eine Meldung: was gerade angefangen hat,
  rückt dabei nach oben und klappt auf. Wer nur eine ersetzt, hätte zwei
  aufgeklappte oder gar keine
- **`visibility: public` ist der Punkt**, an dem der Text im **gesperrten**
  Zustand überhaupt lesbar wird. Ohne das stehen dort nur Knöpfe ohne
  Zusammenhang. Der Preis: der Titel des To-dos ist lesbar, ohne das Handy zu
  entsperren
- `ongoing` nur, solange wirklich etwas läuft — was bloß ansteht, darf man
  wegwischen. Leise und ohne Rütteln (`Importance.low`): das ist keine
  Erinnerung, sondern eine Schaltfläche; dafür gibt es den Hinweis vorher
- Läuft im selben Durchgang mit wie die Abfahrt-Erinnerungen
  (`DepartureReminderService.scheduleAll()` ruft `aktualisieren()` am Ende) —
  ein eigener Auslöser wäre eine zweite Stelle, die man vergessen kann

#### Start, Pause, Fertig an einer Stelle (`services/todo_lauf.dart`)

`Lauf.start | pause | weiter | fertig` mit Beschriftung und Knopf-Kennung;
`TodoLauf.naechster()` rechnet den neuen Zustand, `anwenden()` speichert und
verschiebt bei *Fertig* den Zeitplan dahinter (`ShiftService`), `nachId()`
holt das To-do erst. Vorher stand das in `week_screen._onTodoTap` — also im
Bildschirm, den der Sperrbildschirm nicht hat. Der Dialog benutzt jetzt
dieselben Funktionen; zwei Rechnungen für dasselbe laufen sonst auseinander
(die eine zählt Pausen mit, die andere nicht).

#### Ein Stand, egal wer drückt

`TodoLauf.anwenden()` ruft am Ende selbst `aktualisieren()`: wer im Dialog
auf *Start* drückt, findet auf dem Sperrbildschirm *Pause* vor, und wer
abhakt, sieht die Meldung gehen — gleich, ob der Dialog, der Haken im Block
oder ein Knopf auf dem Sperrbildschirm gedrückt wurde. `behandeln()` zeichnet
deshalb nicht selbst nach.

**`TodoLauf.loeschen(id)` statt `LocalService.deleteTodo`.** Ein gelöschtes
To-do ließ vorher seine Meldungen stehen: der Wecker zum Losfahren wurde an
*einer* von drei Stellen abgesagt (`todo_edit_screen`), und auf dem
Sperrbildschirm blieb es bis zum nächsten Durchgang liegen. Jetzt gehen alle
drei Wege (Wochenansicht, Listenbildschirm, Bearbeiten) durch dieselbe
Funktion, und die räumt beides mit weg.

**Das Widget auf dem Startbildschirm hängt mit dran.** Es wurde bisher nur
aus dem `build` der Wochenansicht gefüttert, und zwar aus den To-dos des
*sichtbaren* Zeitraums. Wer in der Liste oder im Formular löschte, bei dem
blieb das gelöschte To-do im Widget stehen; wer eine Woche weiterblätterte,
bei dem stand es leer da. Jetzt holt sich `WidgetService.aktualisieren()` die
heutigen To-dos selbst aus der Datenbank, `TodoLauf` ruft es bei jeder
Änderung und beim Löschen, und die Wochenansicht zeichnet nur noch, wenn
heute im sichtbaren Zeitraum liegt.

**Der Briefkasten für den Hintergrund** (`SperrbildschirmService.portName`).
Ein Knopfdruck schreibt aus einer eigenen Flutter-Maschine; Drift meldet nur
eigene Schreibvorgänge, also sah die laufende App davon nichts — der Block im
Kalender färbte sich nicht. Die Hintergrund-Maschine schickt darum über
`IsolateNameServer` eine Nachricht an den Port, den `_MainScreenState`
anmeldet; die App liest daraufhin alles neu und zeichnet das Widget nach.
`didChangeAppLifecycleState` bleibt als Rückfall, wenn die App beim
Knopfdruck gar nicht lief.

**Im Listenbildschirm gingen die Knöpfe ins Leere**: `TodoStatusDialog` gab
*Start*, *Pause*, *Weiter* und *Fertig* zurück, `todo_list_screen` sah nur
nach `'delete'` und `'edit'` — wer dort auf *Start* drückte, bei dem passierte
nichts. `TodoLauf.ausDialog()` nimmt die vier jetzt an beiden Stellen ab.

#### Der Knopfdruck läuft **immer** im Hintergrund

**Der Fallstrick dieser Baustelle.** Knöpfe mit `showsUserInterface: false`
schickt das Plugin *immer* an seinen `ActionBroadcastReceiver` — auch bei
offener App. Daraus folgt dreierlei:

1. Der Empfänger muss im Manifest stehen, sonst passiert beim Drücken **gar
   nichts**: kein Fehler, keine Zeile im Protokoll (`test/manifest_test.dart`
   bewacht ihn)
2. Android startet dafür eine eigene, nackte Flutter-Maschine ohne `main()`.
   `meldungImHintergrund()` (`services/meldung_hintergrund.dart`) baut auf,
   was gebraucht wird: `DartPluginRegistrant.ensureInitialized()` — sonst
   findet `path_provider` den Ordner der Datenbank nicht — und dann
   `LocalService.init(AppDatabase())`. Die Funktion muss oberste Ebene sein
   und `@pragma('vm:entry-point')` tragen, sonst wirft der Baumschnitt sie im
   Release-Build weg
3. Geschrieben wird damit aus einer **anderen** Verbindung in dieselbe Datei.
   Drift meldet nur eigene Schreibvorgänge: die offene App merkt nichts
   davon. Darum liest `WeekScreenState.didChangeAppLifecycleState` beim
   Zurückkommen alles neu — sonst stünde dort noch „nicht angefangen",
   während das To-do längst läuft

`ReminderService.onAktion` ist der Rückruf für den Fall, dass die App doch
einmal gefragt wird (bei `showsUserInterface: true`); getrennt von `onTap`,
weil ein Tipp auf die Meldung die App öffnen soll und ein Druck auf „Pause"
gerade nicht.

Tests: `test/sperrbildschirm_test.dart` (37) — Fenster, Wecker, Knöpfe,
Zustandswechsel, und dass ein Knopfdruck wirklich in die Datenbank schreibt
und die Meldung danach die neuen Knöpfe trägt; zwei prüfen an zwei
gleichzeitig anstehenden To-dos, dass das nächste oben steht und aufgeklappt
ist — auch nachdem das spätere angefangen wurde.

### To-dos um ein paar Minuten verschieben

Im Status-Dialog eines **eingeplanten** To-dos steht über den übrigen
Knöpfen die Zeile „Verschieben um" mit `+5`, `+10`, `+15` und „… Min".

- Der Dialog gibt eine Zeichenkette zurück, also kommt die Zahl darin mit:
  `shift:10`. `TodoLauf.minutenAus()` liest sie heraus, `verschoben()`
  rechnet (reine Funktion, deshalb leicht zu prüfen), `verschieben()`
  speichert und zieht Sperrbildschirm, Übersicht und Widget nach
- Gerechnet wird in Minuten auf ein `DateTime` — der Tageswechsel kommt
  dadurch von selbst mit (23:55 + 10 Min = morgen 00:05)
- Minus zieht vor. Die drei Knöpfe schieben nach hinten, in „… Min" darf
  eine Zahl mit Minus davor stehen
- Mit „Rückgängig" in der Schnellmeldung — ein kleiner Knopf ist schnell
  danebengedrückt. Das Rückgängig geht über `TodoLauf.zurueck()`, nicht über
  `LocalService.saveTodo`: sonst stünde auf dem Sperrbildschirm weiter die
  neue Zeit
- Der Zustand bleibt, was er war: Verschieben ist kein Anfangen und kein
  Abhaken
- **Fallstrick:** Der Regler des Eingabefelds ist ein Feld des States, nicht
  örtlich in der Methode. Das Blatt geht mit einer kurzen Bewegung zu, und
  solange die läuft, hängt das `TextField` noch daran — ein `dispose`
  direkt nach dem `showDialog` wirft „was used after being disposed"

Tests: `test/todo_verschieben_test.dart` (12).

### Übersicht auf dem Sperrbildschirm (`services/sperr_uebersicht.dart`)

Was als Nächstes ansteht — Termine **und** eingeplante To-dos in einer Reihe,
nach Zeit sortiert, als stille bleibende Meldung mit `InboxStyle`.

- **Zweimal dasselbe, an zwei Stellen.** Seit **Android 16** dürfen fremde
  Widgets wieder auf den Sperrbildschirm (auf dem Pixel: der Streifen links
  daneben, mit einem Wisch zu erreichen). Dieselben Zeilen gehen deshalb an
  das Widget „Was ansteht" *und* in die Meldung. Wer kein Android 16 hat
  oder den Streifen nicht nutzt, sieht die Meldung; beides geht einzeln an
  und aus. Frueher stimmte das nicht: Android hatte Sperrbildschirm-Widgets
  mit 5.0 abgeschafft, und bis Android 16 war eine Meldung mit
  `visibility: public` die einzige Stelle, an der eine App dort Text
  hinschreiben konnte
- `zeilen()` ist reine Rechnung: Fenster 24 Stunden, `infoOnly` (fremder
  Dienstplan) bleibt draußen, Erledigtes und Ungeplantes auch. Was läuft,
  bleibt stehen, bis es vorbei ist; ein nie angefasstes To-do verschwindet
  nach seiner geplanten Dauer
- **Nur To-dos, als Vorgabe** (`sperr_uebersicht_nur_todos`, Vorgabe an):
  auf dem Sperrbildschirm geht es um das, was als Nächstes zu tun ist —
  die Termine stehen ohnehin im Kalender. In den Einstellungen umschaltbar;
  aus heißt: Termine stehen mit dabei. Gilt für die Meldung **und** das
  Widget, denn beide bekommen dieselben Zeilen
- Höchstens `maxZeilen` (6) Einträge, der Rest als „und n weitere" in der
  `summaryText`-Zeile — mehr zeigt Android in einer aufgeklappten Meldung
  ohnehin nicht
- Steht nichts an, steht auch keine Meldung da: ein „nichts steht an" wäre nur
  im Weg
- Eigener Kanal (`sperr_uebersicht`) und eigene Kennung; abschaltbar in den
  Einstellungen (`sperr_uebersicht_an`, Vorgabe an)
- Ihre Termine holt sie sich selbst aus dem Viertelstunden-Puffer
  (`IcsService.gepufferteEvents`) und nie frisch aus dem Netz — eine
  Übersicht ist kein Grund für einen Abruf
- Nachgezogen wird sie dort, wo auch alles andere nachgezogen wird:
  `TodoLauf._nachziehen()` (Sperrbildschirm, Übersicht, Widget) und am Ende
  von `DepartureReminderService.scheduleAll()`

Tests: `test/sperr_uebersicht_test.dart` (15), `test/manifest_test.dart`.

### Das Widget „Was ansteht" (Sperrbildschirm und Startbildschirm)

`AnstehendWidget.kt` (Glance) zeigt dieselben Zeilen wie die Übersicht:
ein schmaler Balken in der Akzentfarbe, die Zeit, der Titel; bis zu fünf
Einträge plus „+ n weitere". Der erste steht größer und fetter da — er ist
der, um den es geht. Tippen öffnet die App.

- **`GlanceTheme`** nimmt ab Android 12 die Farben des Hintergrundbildes
  (`widgetBackground`, `onSurface`, `onSurfaceVariant`, `primary`). Auf dem
  Sperrbildschirm sieht das Widget damit aus, als gehörte es dorthin,
  statt als dunkler Kasten aufzufallen. Dazu `appWidgetBackground()` und
  `cornerRadius(24.dp)`
- Der **Balken** statt gefärbter Schrift: die Uhrzeit bleibt so auch auf
  einem hellen Hintergrundbild lesbar
- **Kein `defaultWeight()`** im Kopf — die Kopfzeile ist nur eine kleine
  Beschriftung, und so bleibt das Widget bei Glance 1.0.0 auf den
  Bausteinen, die sicher da sind
- `android:previewLayout` zeigt in der Auswahl, wie es aussieht; das Bild
  ist ein eigenes XML (`layout/anstehend_preview.xml`), Glance zeichnet es
  nicht selbst

- **`android:widgetCategory="home_screen|keyguard"`** in
  `res/xml/anstehend_widget_info.xml` — Hosts, die nach der Kategorie
  filtern, bieten nur an, was `keyguard` nennt; ohne das taucht es im
  Streifen gar nicht erst auf. `not_keyguard` (API 36) wäre die
  ausdrückliche Absage. Das To-do-Widget nennt es jetzt auch
- **`android:initialLayout`** *und* **`android:initialKeyguardLayout`**,
  beide auf `@layout/glance_default_loading_layout` — das Ladebild aus der
  Glance-Bibliothek. Ohne das erste steht beim Hinzufügen erst einmal
  nichts da; **ohne das zweite brach das Hinzufügen im Streifen ganz ab**
  („Widget konnte nicht hinzugefügt werden"). Die Doku nennt es „nur
  nötig, wenn das Widget auf dem Keyguard erscheinen darf" — genau das ist
  hier der Fall
- **Mindestmaße klein halten** (110×40 dp): passt das Widget nicht in die
  Zelle des Hosts, lehnt der es mit derselben Meldung ab. Die Wunschgröße
  steht in `targetCellWidth/Height`
- **Das Lesen der Daten darf nicht werfen.** Fliegt in `provideGlance`
  etwas, kommt es nie zu `provideContent`, und es steht für immer
  „Wird geladen …" da. Auf einem Gerät, das seit dem Einschalten noch
  nicht entsperrt war, sind die Daten der App gar nicht lesbar — dann eben
  eine leere Liste
- Gefüttert über `WidgetService.anstehend()` mit **fertigen Zeilen** aus
  `SperrUebersicht`: zweimal dieselbe Rechnung läuft früher oder später
  auseinander. Der Schlüssel in den geteilten Daten heißt `anstehend_json`
- **Offen:** wer den Streifen nicht hat, merkt davon nichts — das Widget
  lässt sich dann nur auf den Startbildschirm legen
- **Achtung:** auf dem Sperrbildschirm sind die Titel ohne Entsperren
  lesbar. Gilt für die Meldung genauso

### Weckgenau stellen

`ReminderService._stellen()` versucht `exactAllowWhileIdle` und fällt bei
`exact_alarms_not_permitted` auf `inexactAllowWhileIdle` zurück (einmal je
App-Lauf ins Protokoll). Das Manifest bringt `USE_EXACT_ALARM` mit — das Recht
für Kalender- und Weckerprogramme, das sofort gilt; `SCHEDULE_EXACT_ALARM`
müsste der Benutzer ab Android 14 erst erlauben. Ohne den Rückfall hätte eine
Verweigerung die ganze Planungsschleife abgebrochen.

**Und erst einmal muss überhaupt jemand abnehmen.** Das Plugin stellt den
Wecker über AlarmManager mit einem PendingIntent auf
`ScheduledNotificationReceiver` — eine Klasse, die das Plugin mitbringt, die
aber **die App** im Manifest anmelden muss (steht so im README des Plugins).
Sie fehlte. Damit ist seit jeher keine einzige *geplante* Meldung erschienen:
keine Serien-Erinnerung, kein Ortsvorschlag. Aufgefallen ist es nicht, weil
der Test-Knopf `show()` benutzt — sofort, ohne Wecker, also ohne Empfänger.
Dazu `ScheduledNotificationBootReceiver`, der die Wecker nach einem Neustart
neu stellt; `MY_PACKAGE_REPLACED` steht mit im Filter, weil die App sich
selbst aktualisiert und das für AlarmManager dasselbe Vergessen ist.

`test/manifest_test.dart` bewacht beides. Ein fehlender Eintrag im Manifest
wirft keinen Fehler — es passiert einfach nichts, und das sieht man erst
Wochen später an der Meldung, die nie kam.

Darum stellt der Knopf *Test-Benachrichtigung* jetzt **zwei**: eine sofort
(`show()` — sagt nur, dass die App melden darf) und eine geplante 15 Sekunden
später über `DepartureReminderService.probeStellen()`, in der eingestellten
Stufe und über deren echten Kanal. Kommt die erste und die zweite nicht,
liegt es nicht am Recht, sondern am Wecker. Die Probe trägt eine Kennung aus
`'__probe__'`, die keiner echten Meldung in die Quere kommt.

### Wecker-Diagnose (`DepartureReminderService.diagnose` / `bericht`)

„Der Wecker geht nicht" heißt **vier verschiedene Dinge**, und von außen sehen
sie gleich aus:

1. Es war nichts geplant — kein Termin der nächsten 7 Tage hat eine
   Anfahrtszeit. Ohne Anfahrt gibt es nichts loszufahren, das ist die
   häufigste und harmloseste Ursache.
2. Es wurde nichts gestellt — `zonedSchedule` ist fehlgeschlagen.
3. Der Wecker steht, aber der Kanal ist in den Android-Einstellungen leise
   oder blockiert; die Meldung wird gezeigt und ist doch nicht da.
4. Der Wecker steht nur **ungefähr** (`inexactAllowWhileIdle`) — Android legt
   ungenaue Wecker zusammen und darf sie um viele Minuten verschieben. Eine
   Probe „in 15 Sekunden" kommt dann erst viel später und sieht wie ein
   Ausfall aus.

`diagnose()` **stellt zuerst wirklich eine Probe** (`probeVersuch`, fängt den
Fehler und schreibt ihn ins Protokoll) und sieht dann nach, ob sie angekommen
ist. Der Weg selbst ist die Frage; alles drumherum war schon in Ordnung, als
nichts kam. Danach fragt es für jeden der vier Punkte **Android selbst** und
gibt einen `Weckerbefund` zurück; `bericht(befund, now:)` macht daraus Text — rein
gerechnet, ohne Plugin und ohne Datenbank, darum zeilenweise testbar und
geeignet für den Fehlerbericht. In den Einstellungen hängt der Knopf
*Wecker-Diagnose* daran (mit *Kopieren*).

Die drei Fragen stehen in `ReminderService` und **werfen nie** — eine Diagnose,
die selbst abstürzt, hilft niemandem, und auf anderen Plattformen gibt es die
Antworten gar nicht:

| Frage | Antwort | Was ein `null`/leer heißt |
|-------|---------|---------------------------|
| `darfMelden()` | `bool?` | `null` = Android hat nicht geantwortet, **nicht** „nein" |
| `geplanteKennungen()` | `Set<int>?` | leer = es steht kein einziger Wecker; `null` = **nicht feststellbar** |
| `kanal(id)` | `Kanalbefund?` | `null` = Kanal gibt es nicht, in der Stufe hat es noch nie geklingelt |

Der Unterschied zwischen `null` und leer ist bei `geplanteKennungen()` kein
Feinschliff: das Plugin liest die Liste aus **derselben Ablage**, in die es
beim Stellen schreibt. Ist die kaputt, ist beides kaputt — und wer daraus „es
steht kein Wecker" macht, schickt den Leser zur Planung statt zur Ursache. Der
Bericht schreibt deshalb „nicht feststellbar" und behauptet bei keiner Zeile
„KEIN Wecker"; sie heißt dann `unklar`.

Kanäle entstehen erst, wenn die erste Meldung darin **gezeigt** wird — „noch
nicht angelegt" ist deshalb eine Aussage über die Vergangenheit, kein Fehler.
`getNotificationChannels()` des Plugins stolpert außerdem über jede
Wichtigkeit, die es nicht kennt (`firstWhere` ohne `orElse`); darum liegt die
Abfrage in `try`.

`_stellen()` gibt jetzt eine `Weckweise` zurück (`genau`, `ungenau`,
`garnicht`) und merkt die letzte in `ReminderService.zuletztGestellt`. Damit
sagt der Test-Knopf, **wie** gestellt wurde, statt es zu verschweigen — der
Rückfall auf ungenau stand vorher nur im Protokoll.

**`tz.local` ist eine Falle, nicht die naheliegende Lösung.** Es ist ein
`late`-Feld *ohne Vorgabe*: wer es anfasst, bevor `tz.initializeTimeZones()`
gelaufen ist, bekommt einen `LateInitializationError` — und das passiert beim
**Rechnen des Zeitpunkts**, noch vor jedem Kontakt mit Android. Damit fällt
jede geplante Meldung aus, während `show()` weiter funktioniert; genau dieses
Bild sucht man dann und findet es nicht. Darum rechnet
`ReminderService.zeitpunkt()` immer in `tz.UTC`.

Das ändert nichts am Ergebnis: `TZDateTime.from` behält den **Zeitpunkt** und
wechselt nur die Darstellung (`_toNative(other).toUtc()`), und das Plugin
rechnet auf Android aus Wanduhr plus Zonenname wieder denselben Moment. Die
App ruft nirgends `setLocalLocation()`, `tz.local` war also ohnehin UTC — es
steht jetzt nur da, statt es bloß zu sein.

`_einmalPlanen()` gibt jeder einzelnen Meldung ihr eigenes `try`. Vorher nahm
die erste, die Android ablehnte, alle übrigen mit: der Durchgang brach ab, die
Liste der gestellten Wecker wurde nicht einmal geschrieben, und ein einziger
kaputter Termin ließ den ganzen Wecker verstummen. Vermerkt wird nur, was
wirklich steht (`weise != garnicht`) — sonst gilt beim nächsten Durchgang als
„schon gestellt", was nie stand, und bekommt nie wieder einen Versuch.

## Fahrzeit vom jetzigen Standort (`services/fahrtplaner.dart`, `fahrt_service.dart`, `zielsuche.dart`, `kartenlink.dart`)

Steht am Termin eine Adresse **oder ein geteilter Karten-Link**, rechnet die
App beim Stellen der Wecker den Weg vom jetzigen Standort und nimmt diese
Zahl statt der eingestellten Minuten. Vier Schichten, jede für sich prüfbar:

| Datei | Aufgabe | Netz? |
|---|---|---|
| `kartenlink.dart` | Text → Koordinaten / Kurzlink / Suchtext | nein |
| `zielsuche.dart` | Kurzlink folgen, sonst Geocoder → `Ziel` | ja |
| `fahrt_service.dart` | zwei Punkte → `Fahrzeit` mit Herkunft | ja |
| `fahrtplaner.dart` | **ob** überhaupt gerechnet wird, und merken | – |

**Woher die Adresse kommt.** Bei einem eigenen Termin aus dem Feld „Adresse
oder Karten-Link“, bei einem Abo-Termin aus `LOCATION` der ICS-Datei
(`IcsService._build`), bei einem Termin aus dem Kalender des Handys aus
`Event.location` (`GeraeteKalenderService.ausEvent`). Steht dort nichts, ist der Termin kein Kandidat und
es wird **nichts** gerechnet — kein Schlüssel und kein Schalter ändert daran
etwas. Das ist die erste Stelle, an der man nachsieht, wenn „die Anfahrt
nicht im Kalender steht“.

### Was aus einem Link gelesen wird (`Kartenlink.lesen`)

Die Nadel `!8m2!3d<lat>!4d<lon>` **schlägt** `@lat,lon`: `@` ist der
Kartenausschnitt, nicht das Ziel — bei einem gedrehten Blick steht die Mitte
woanders als der Ort. Von mehreren `!3d..!4d..`-Paaren zählt das **letzte**
(bei einer Route das Ziel). Danach die Abfragefelder
(`destination`, `query`, `daddr`, `q`, `ll`, `center`), `@lat,lon`,
OSM-`#map=z/lat/lon`, Koordinaten im Pfad, `geo:lat,lon?q=…(Name)` und blanke
Koordinaten. Kurzhosts (`maps.app.goo.gl`, `goo.gl`, `g.page`) tragen nichts
in sich — sie gehen als `kurzlink` weiter.

**Stolperstein:** beim Abschneiden von Satzzeichen am Linkende darf eine
schließende Klammer nur weg, wenn sie keine offene schließt. Bei
`geo:…?q=…(Brandenburger Tor)` steckt genau dort der Name.

### Den Kurzlink auflösen (`Zielsuche`)

`http.Request(...)..followRedirects = false` und den `location`-Kopf lesen —
höchstens 5 Sprünge, dann „Der Link führt im Kreis." Kommt kein `location`,
wird der Körper nach einer Maps-Adresse durchsucht (Google antwortet
manchmal mit einer Seite statt einer Weiterleitung). Erst wenn das alles
nichts hergibt, geht der Text als Adresse an den Geocoder.

### Woher die Minuten kommen (`FahrtService.rechnen`, wirft nie)

1. **Google Routes v2** (`routes.googleapis.com/directions/v2:computeRoutes`,
   `TRAFFIC_AWARE`) — **nur** mit einem selbst hinterlegten Schlüssel
2. **OSRM** (`router.project-osrm.org`) — frei, ohne Schlüssel, ohne Verkehr
3. **Gerechnet** — Luftlinie × 1.3, Tempo `18 + (85-18)·km/(km+18)`, plus
   3 Grundminuten. Eine weiche Kurve statt Stufen: in der Stadt langsam, auf
   der Langstrecke zügig, ohne Sprung bei einem Kilometer Unterschied

Die Herkunft (`Fahrtquelle`) wandert **mit der Zahl mit**, bis in den Text
der Meldung: „23 Min. Fahrt (geschätzt)" ist etwas anderes als „(mit
Verkehr)", und um Viertel vor fünf will man den Unterschied sehen, ohne erst
in die App zu gehen.

**Kein Schlüssel steckt im Build.** Das Repo ist öffentlich, und ein
Schlüssel im APK ließe sich auslesen. Googles eigene Empfehlung für
Web-Service-Aufrufe ist IP-Beschränkung oder ein Proxy — ein Handy hat keine
feste IP, und einen Server gibt es hier bewusst nicht. Darum: der Benutzer
trägt in den Einstellungen seinen eigenen Schlüssel ein, er liegt in
`flutter_secure_storage` (`google_routes_key`), **nicht** in
SharedPreferences — `BackupService._settings()` schreibt jeden Pref-Schlüssel
in die Sicherungsdatei, und die liegt im Klartext auf dem Gerät. Ohne
Schlüssel läuft alles weiter, nur eben ohne Stau.

`FahrtService` protokolliert **nie** Koordinaten — nur Statuscode und
Fehlertyp. Sonst stünde die Wohnadresse im Fehlerbericht.

### Für welche Uhrzeit die Verkehrslage gilt

Google rechnet zu einer Uhrzeit, die mitgeschickt wird (`departureTime`,
nur bei DRIVE — für Fuß und Rad weist Google die Einstellung sogar
zurück).

- **Hinweg: die Abfahrt, nicht der Termin** (`Fahrtplaner.abfahrt`). Zu
  einem Termin um 18:00 fährt man bei einer Dreiviertelstunde Weg um 17:15
  los, und um 17:15 steht der Verkehr anders als um 18:00. Wie lange der
  Weg dauert, weiß man vorher nicht — darum die Luftlinien-Schätzung, die
  ohne Netz auskommt: sie liegt daneben, aber um Minuten, nicht um eine
  Stunde. Liegt die Abfahrt schon in der Vergangenheit, wird **jetzt**
  gefragt; eine Uhrzeit von gestern beantwortet Google nicht
- **Rückweg: das Terminende** (`Fahrtziel.ende`). Vorher ging er ganz ohne
  Uhrzeit raus, und damit nach der Lage von jetzt — bei einem Termin, der
  abends endet, der falsche Tagesabschnitt
- Beides kostet **keine zusätzliche Anfrage**: es ist dieselbe Route, nur
  mit der richtigen Uhrzeit daran

Tests: `test/verkehrszeit_test.dart` (5).

### Wann wirklich gerechnet wird (`Fahrtplaner`)

`scheduleAll()` läuft nach **jeder** Änderung, auch beim Verschieben eines
Blocks mit dem Finger. Würde dabei jedes Mal eine Route gerechnet, liefe das
Handy heiß und der freie Dienst wäre zu Recht verstimmt. Darum entscheidet
`Fahrtplaner` erst, **ob**:

- `kandidaten()` — nur was in den nächsten **24 Stunden** ansteht (kürzer als
  der Wecker-Horizont von 7 Tagen: die Verkehrslage von heute sagt nichts
  über nächsten Dienstag), mit Ziel, nicht ganztägig, nicht „nur zur Info",
  nicht erledigt; das Nächste zuerst
- `giltNoch()` — das Gemerkte taugt noch, solange Ziel und Standort dieselben
  sind (≤ 500 m) und die Zahl nicht zu alt ist
- `haltbarkeit()` — Google 45 Min. (sein ganzer Wert ist der Verkehr von
  jetzt), OSM 6 Std., **geschätzt nur 15 Min.**: die entstand, weil gerade
  kein Dienst antwortete, und soll sich selbst ersetzen
- höchstens 8 Routen je Durchgang
- **Ohne Kandidaten wird gar nicht erst nach dem Standort gefragt** — sonst
  leuchtet bei jeder Kleinigkeit das Standort-Symbol auf
- Adresse → Koordinaten wird dauerhaft gemerkt (`fahrzeit_orte`): eine
  Adresse bleibt, wo sie ist

`aktualisieren()` wirft nie — eine Fahrzeit, die nicht kommt, darf den Wecker
nicht aufhalten. Ohne Standort bleibt es bei den eingestellten Minuten.

### Wo die Zahl ankommt

`TravelService.resolve()` zieht sie aus `Fahrtplaner.fuer(id)` — **synchron**,
weil `resolve` in `build()` läuft. Darum füllt `Fahrtplaner.aktualisieren()`
den Speicher **vorher**, und `main()` ruft `Fahrtplaner.load()` neben
`TravelService.load()`. Die Wochenansicht hört auf `Fahrtplaner.revision`:
die Termine selbst haben sich nicht geändert, der Stream meldet also nichts.

**Ein ausdrückliches „Keine" (0) sticht die gerechnete Zahl.** Wer am Termin
auf 0 stellt, sagt „da fahre ich nicht hin" — eine gerechnete Zahl wäre dort
eine Antwort auf eine Frage, die niemand gestellt hat. In `resolve` trennt
`_firstOrNull` dafür „keine Zeit" von „keine Angabe".

In `DepartureReminderService.plan()` gilt dasselbe, aber andersherum
begründet: Termine kommen **aufgelöst** an, ihre 0 ist also schon das
ausdrückliche „Keine" — darum wird dort nichts mehr eingesetzt
(`gerechnetEinsetzen: false`). To-dos kennen den Unterschied nicht, ihre 0
heißt „nichts eingetragen" — dort darf die gerechnete Zahl überhaupt erst
eine Meldung entstehen lassen (`gerechnetEinsetzen: true`).

### Beim To-do gilt sie auf beiden Seiten

Früher galt die gerechnete Zahl beim To-do **nur für den Wecker** — Block
und Einplanung rechneten mit den eingetragenen Minuten weiter. Das war von
außen nicht zu verstehen: der Wecker klingelte früher, als der Block breit
war. Jetzt gilt sie überall, und zwar **hin und zurück**: ein To-do mit
Adresse ist eine Besorgung, und von der kommt man denselben Weg zurück. Die
Rückfahrt ist also die Hinfahrt rückwärts, keine eigene Messung.

**Beim Termin genauso.** Auch dort steht die gerechnete Zahl jetzt auf
beiden Seiten. Das ist eine Annahme: wohin man nach einem Termin fährt,
weiß die App nicht — nach Hause, weiter zum nächsten, woanders hin. Sie
stimmt für den häufigen Fall und ist allemal näher dran als gar nichts.
Wer es anders braucht, stellt die Abfahrt auf **Keine**; das hält, je
Seite getrennt. Eine eigene Rückfahrt zu rechnen hätte den doppelten
Verbrauch gekostet und das Ziel raten müssen.

Dazu brauchte das To-do erst den dritten Zustand. `travelMinutesBefore` ist
ein `int` mit Vorgabe 0, und 0 hieß beides: „nichts eingetragen" und
„ausdrücklich keine Fahrt". Darum jetzt wie beim Termin getrennt:

| Feld | Bedeutung |
|---|---|
| `travelBeforeOverride` / `travelAfterOverride` (`int?`) | was der Mensch eingestellt hat. `null` = **Auto**, `0` = **Keine**, sonst die Minuten. **Nur das wird gespeichert.** |
| `travelMinutesBefore` / `travelMinutesAfter` (`int`) | was gerade gilt — aufgelöst, nicht gespeichert |

`TravelService.resolveTodo` setzt ein, `_seite` entscheidet je Seite: das
Gerechnete gewinnt, ein `0` sticht es zurück. Im Formular hat der Picker
dafür einen Chip **Auto** vor **Keine** bekommen.

**Altbestand:** eine alte `0` wird zu `null` (*Auto*), nicht zu *Keine* — sie
war die unberührte Vorgabe des Formulars und keine Entscheidung. Würde sie
als *Keine* gelesen, bekäme kein einziges altes To-do je eine gerechnete
Fahrzeit. Eine alte Zahl > 0 bleibt, was sie war.

**Aufgelöst wird in `LocalService`**, an allen vier Stellen, an denen ein
To-do aus der Datenbank entsteht — sonst müsste jeder Aufrufer daran denken,
und genau das ging schief. Die Wochenansicht löst bei jedem Zeichnen noch
einmal auf (`Fahrtplaner.revision` meldet sich, der Stream nicht), und
`DepartureReminderService` löst **nach** `Fahrtplaner.aktualisieren` auf —
sonst plänte der Wecker mit dem Stand von vorhin. Doppelt schadet nie:
aufgelöst wird immer aus dem Eingestellten, nie aus dem Ergebnis.

### Einstellungen und Sicherung

Abschnitt *Fahrzeit vom Standort*: Schalter (Vorgabe **an**), das Feld für
den Google-Schlüssel (verdeckt) und *Gerechnete Zeiten vergessen*. Jede der
drei Aktionen stößt `scheduleAll()` an — sonst stünde der Schalter auf „an"
und die Wecker noch auf den alten Minuten. `setAn(false)` wirft das Gemerkte
**sofort** weg, sonst wäre der Schalter eine Lüge.

`fahrzeit_gemerkt` und `fahrzeit_orte` stehen in `BackupService._internal`:
die Zahlen hängen am Standort von gerade eben und wären auf einem anderen
Gerät, an einem anderen Tag, schlicht falsch. Der **Schalter** wandert mit,
die Zahlen nicht. Nach dem Einspielen ruft `restore` `vergessen()`.

Tests: `test/kartenlink_test.dart`, `test/zielsuche_test.dart`,
`test/fahrt_service_test.dart`, `test/fahrtplaner_test.dart`, dazu die
Gruppen *Die gerechnete Fahrzeit in der Kette* in `travel_times_test.dart`
und *Die gerechnete Fahrzeit* in `abfahrt_test.dart`.

## Zwischenstopps (`models/stopp.dart`, `services/stopp_service.dart`)

Unterwegs jemanden abholen, tanken, einkaufen. Ein Stopp kostet zweierlei:
den **Umweg** (den rechnet die Route) und die **Zeit, die man dort steht**
(`minuten` — die kennt keine Karte, die muss man sagen).

- **Je Stopp ein Weg** (`StoppWeg.hin | zurueck | beide`): der Einkauf
  danach ist etwas anderes als die Mitfahrerin davor. `Stopp.aufWeg` gibt
  die Stopps eines Weges in Fahrreihenfolge — auf dem Rückweg
  **andersherum**: wer erst tankt und dann jemanden abholt, setzt ihn
  zurück zuerst wieder ab
- **Der Ort kommt aus einem gespeicherten Ort oder als freie Adresse.** Aus
  einem Ort stehen die Koordinaten schon drin (`lat`/`lon`), dann ist
  nichts nachzuschlagen
- **Gespeichert wird in den Einstellungen**, unter der Kennung des Termins
  — aus demselben Grund wie bei den Zeiten importierter Termine: ein
  Abo-Termin wird bei jedem Abruf neu gelesen
- **Hin und zurück können verschiedene Zahlen sein.** `Gemerkt.zurueck`
  hält den Rückweg, wenn er ein anderer ist; `andererRueckweg` entscheidet,
  ob dafür überhaupt eine zweite Anfrage nötig ist (liegt jeder Stopp auf
  beiden Wegen, ist es dieselbe Strecke andersherum)
- **Der Aufenthalt steckt nicht in der gemerkten Zahl**, sondern kommt erst
  bei `minutenFuer`/`minutenZurueckFuer` dazu — wie der Puffer. Zwanzig
  Minuten mehr Aufenthalt brauchen also keine neue Route.
  `Gemerkt.stopps` hält dafür nur Kennung, Adresse und Weg fest
  (`stoppStand`): davon ändert sich der Weg, von den Minuten nicht
- **Navigieren mit Stopps geht nur über den Maps-Link.**
  `google.navigation:` kennt nur ein Ziel; mit Stopps öffnet `Navi.netz`
  die Route in Google Maps (höchstens neun Wegpunkte), und man tippt dort
  einmal auf „Start". Das steht auch im Fahrt-Blatt, sonst wundert man sich
- **Das Fahrt-Blatt** (`week/fahrt_blatt.dart`) kommt vor dem Losfahren,
  wenn der Termin Stopps hat — oder wenn man „Navigieren" lange drückt.
  Dort lässt sich für **diese eine Fahrt** etwas abwählen oder dazunehmen,
  ohne dass der Termin davon etwas merkt

- **Im Blatt steht der Weg** (`week/weg_zeile.dart`): „Über Tanken · Oma
  (20 Min)", der Rückweg in einer eigenen Zeile. Ohne sie stand dort nur
  eine Zahl, die größer war als die Strecke, und niemand sah, warum.
  Tippen macht die Stopps zum Ändern auf; ohne Stopps steht dort nichts

Tests: `test/stopp_test.dart` (21).

## Puffer: was auf jede gerechnete Fahrt kommt

Eine Route rechnet von Tür zu Tür, als stünde man schon im Auto. In
Wirklichkeit zieht man noch die Jacke an, sucht den Schlüssel und parkt am
Ende ein — Minuten, die sonst jedes Mal fehlen. (Hieß früher „Rüstzeit",
und zwar fest fünf.)

- **Vier Ebenen, die genauere gewinnt:** Termin → Serie → Kalender →
  Vorgabe (`Fahrtplaner.pufferFuer(id, serie:, kalender:)`). Dieselbe
  Vererbung wie bei den Zeiten selbst, damit man nicht zwei Regeln im Kopf
  behalten muss. `TravelService.pufferFuer(event)` löst sie für einen
  Termin auf
- **Null ist eine Antwort, nichts ist keine:** `pufferAm` gibt null zurück,
  wenn nichts eingestellt ist — sonst wäre „zurück auf Vorgabe" nicht von
  „keine Minute" zu unterscheiden. `_setzePuffer` nimmt den Eintrag bei
  null heraus
- Er kommt **auf jede Seite** (Anfahrt und Abfahrt), gilt nur für
  **gerechnete** Routen und nie für eine von Hand eingetragene Zahl: wer
  sie hinschreibt, hat sein Rechnen schon getan
- Er steckt **nicht** in der gemerkten Zahl, sondern kommt erst bei
  `minutenFuer` dazu — eine Änderung wirkt also sofort, ohne neu zu rechnen
- Eingestellt wird er in den Einstellungen (Vorgabe), je Kalender dort in
  der Kalenderzeile, im An-/Abfahrt-Dialog (Termin oder Serie, folgt dem
  Umschalter „Gilt für") und in beiden Formularen
  (`widgets/puffer_wahl.dart`)

## Vom Termin losfahren (`services/navi.dart`)

Die Adresse steht ohnehin am Termin — daraus wird die Fahrzeit gerechnet.
Der Knopf **„Navigieren"** macht die Navigations-App damit auf, in beiden
Blättern zum Termin und im Blatt zum To-do (jeweils nur, wenn eine Adresse
dasteht).

- **Der gerechnete Punkt geht vor der Adresse** (`Navi.punkt(id, adresse)`
  aus `Fahrtplaner.fuer(id)?.nach`): mit ihm hat die App die Fahrzeit
  gerechnet, dorthin führt sie dann auch. Gehört der gemerkte Punkt zu
  einer **anderen** Adresse, zählt er nicht — sonst führe man ans alte Ziel
- Einstellung „Navigieren mit" (`Navi.prefArt`, Vorgabe Google Maps):
  `google.navigation:q=…` führt gleich los, `geo:…?q=…` lässt Android
  fragen, welche App es sein soll
- Nimmt keine App den Link, bleibt der Browser
  (`maps/dir/?api=1&destination=…`). `starten()` wirft nie; `false` heißt
  „ging nicht", und das Blatt sagt es dann
- **Fallstrick:** seit Android 11 sieht eine App nur, wonach sie im
  Manifest unter `<queries>` fragt — `geo` und `google.navigation` stehen
  darum dort, sonst fände der Knopf keine Karten-App
- `Navi.starter` ist die Naht für Tests (statt `launchUrl`)

Tests: `test/navi_test.dart` (12), `test/manifest_test.dart`
(„Nach Karten-Apps fragen").

## Der Ort im Blatt, und ob er gefunden wurde (`week/ort_zeile.dart`)

Ein Termin **ohne** Ort sah im Blatt genauso aus wie einer, dessen Adresse
niemand findet: beide enden bei „Keine An-/Abfahrt", aber nur einer davon
lässt sich beheben. `OrtZeile` steht darum in beiden Termin-Blättern und
im To-do-Blatt und sagt, woran man ist:

| Zeichen | Lage |
|---|---|
| grün „Gefunden: …" | ein Punkt ist bekannt — Fahrzeit und Navigation gehen |
| gelb „Noch nicht nachgeschlagen" | antippen schlägt nach (`Fahrtplaner.ortSuchen`) |
| rot „Nicht gefunden" | die Fahrzeit bleibt bei der eingestellten Zahl |
| grau „Kein Ort" | ohne ihn gibt es weder Fahrzeit noch Navigation |

- Der Punkt kommt aus `Navi.punkt(id, adresse)` (der schon gerechneten
  Fahrt) oder aus `Fahrtplaner.ortBekannt(adresse)` (dem Ortsspeicher)
- **Ein Fehlschlag wird nicht gemerkt**: er kann am Netz gelegen haben.
  „Nicht gefunden" gilt darum nur für diesen einen Versuch; beim nächsten
  Öffnen steht wieder „noch nicht nachgeschlagen"
- Im To-do-Blatt nur, wenn ein Ort dransteht
- **Was gefunden wurde, steht dabei** — rückwärts nachgeschlagen
  (`GeoService.beschreibung`, gemerkt, damit nicht jede Zeile beim Zeichnen
  fragt) und wie weit es weg ist (`letzterStandort`, ohne GPS zu wecken und
  mit Frist). „Grün" allein sagt nämlich nicht, ob der **richtige** Ort
  gefunden wurde: einmal war es eine Arztpraxis zwei Städte weiter
- **Antippen zeigt die anderen Treffer** (`week/treffer_wahl.dart`), jeder
  mit Adresse, Koordinate und Entfernung. Einen zu wählen setzt den Punkt
  (`Fahrtplaner.ortSetzen`) und wirft die dazu gerechneten Fahrzeiten weg:
  sie galten dem falschen Punkt

### Warum ein Ladenname den Geocoder in die Irre führt

Ein geteilter Google-Ortslink trägt oft **keine Koordinate**, sondern nur
`/maps/place/Meller+Kebap+Haus,+Kampstraße+13,+49324+Melle/data=!4m2…`.
Der Geocoder sucht dann nach dem ganzen Satz, kennt den Laden nicht und
nimmt, was am ähnlichsten klingt.

- `Kartenlink.adressteil` schneidet den Namen ab: gesucht wird
  `Kampstraße 13, 49324 Melle`, als Beschriftung bleibt der ganze Text
- `GeoService.punkteZu` fragt **erst ohne** den Namen und nur zur Not mit —
  das gilt auch für eine von Hand getippte Adresse mit Ladennamen davor
- `Uri.decodeComponent` warf bei genau diesem Link („Illegal percent
  encoding"), und damit fiel das Lesen des ganzen Links aus. Im Pfad wird
  darum `_lesbar` benutzt, das so etwas wegsteckt

## Womit man hinfährt (`models/fortbewegung.dart`)

Auto, zu Fuß, Fahrrad. **Die Bahn fehlt mit Absicht:** sie ließe sich nur
mit einem eigenen Google-Schlüssel rechnen (Routes kann TRANSIT), und der
freie Dienst kennt nur Straßen — eine erfundene Bahnzeit sähe aus wie eine
Auskunft.

- **Vorgabe** in den Einstellungen (`Fahrtplaner.prefMittel`), **Ausnahme
  je Termin** (`prefMittelJe`, Kennung → Name). `mittelFuer(id)` löst auf,
  `mittelAm(id)` ist das ausdrücklich Eingestellte (null = Vorgabe)
- **Umstellen wirft das Gemerkte weg:** eine Zahl fürs Auto taugt nicht
  als Zahl fürs Rad. Die Vorgabe nimmt alles mit, was ihr folgt; ein
  Termin mit eigenem Mittel bleibt stehen
- Google bekommt `travelMode`, und `TRAFFIC_AWARE` **nur beim Auto** — für
  Fuß und Rad weist Google es zurück
- Der freie Dienst führt öffentlich nur das Auto-Profil; für Fuß und Rad
  greift meist die Schätzung, und die rechnet mit festem Tempo (4,8 bzw.
  15 km/h), eigenem Umwegfaktor und eigenen Grundminuten
- Die Wahl steht im An-/Abfahrt-Dialog (Abo-Termine) und in beiden
  Formularen (`widgets/mittel_wahl.dart`), die Vorgabe in den Einstellungen

## Warum manchmal nichts gerechnet wird

Von selbst rechnet die App nur ein Stück voraus (`Fahrtplaner.sichtFuer`):
die Verkehrslage von heute sagt über übermorgen nichts, und der freie
Dienst soll nicht für jede Woche im Voraus befragt werden. Im Blatt
stand dafür früher „Keine An-/Abfahrt" — genau wie bei einem Termin, zu
dem es nichts zu fahren gibt.

Jetzt sagt `FahrzeitZeile.abWann`, ab wann gerechnet wird
(„Wird ab 28.12 17:00 gerechnet (Auto)"). Kein Versprechen gibt es ohne
Ort, bei `infoOnly`/ganztägig, wenn schon etwas gemerkt ist, oder wenn am
Termin ausdrücklich „Keine" steht.

**Wie weit, hängt am Mittel** (einstellbar je Mittel, `prefSicht`):

- **Auto: 24 Stunden.** Man fährt von zu Hause los, die Zahl von gestern
  Abend stimmt am Morgen noch
- **Rad und zu Fuß: 3 Stunden.** Die hängen am Standort. Wer sich erst mit
  dem Auto in die Nähe fahren lässt, stünde sonst viel zu früh mit dem
  Rad vor der Tür — gerechnet wurde ja von zu Hause aus
- **Eine lange Fahrt zieht die Grenze vor.** Dauert die gemerkte Fahrt
  länger als die Vorausschau, wird sie trotzdem früh genug gerechnet
  (bekannte Minuten + eine Stunde Luft) — sonst käme die Zahl für eine
  vierstündige Radtour erst, wenn man längst unterwegs sein müsste

Wer nicht warten will: „Neu rechnen" im An-/Abfahrt-Dialog rechnet auch
weiter voraus (`Fahrtplaner.aufVerlangen`, 365 Tage).

Tests: `test/vorausschau_test.dart` (10).

## Gerechnete Fahrzeiten auffrischen

Sie erneuern sich von selbst erst, wenn sie zu alt sind oder man woanders
steht (`_taugt`). Von Hand geht es an drei Stellen:

- **Der ↻ in der Wochenansicht** vergisst die gemerkten Zahlen
  (`Fahrtplaner.vergessen`) und lässt `scheduleAll` sie neu holen — die
  Meldung sagt dann „Fahrzeiten neu gerechnet". Nur, wenn das Rechnen
  überhaupt an ist
- **Im An-/Abfahrt-Dialog** je Termin: `Fahrtplaner.neuRechnen(event:)`
  vergisst die eine Kennung und rechnet sie frisch
- **Einstellungen → Gerechnete Zeiten vergessen** wie bisher, für alles

**Fallstrick:** `aktualisieren()` räumt am Ende weg, was nicht in seinen
Listen steht. Für einen einzelnen Termin läuft es darum mit
`aufraeumen: false` — sonst wäre das Gemerkte aller anderen hin.

Tests: `test/ort_zeile_test.dart` (10), `test/geo_treffer_test.dart` (7),
`test/neu_rechnen_test.dart` (6),
`test/fortbewegung_test.dart` (15).

## Imports week_screen.dart
```dart
import 'package:flutter/gestures.dart';   // PointerScrollEvent
import 'package:flutter/services.dart';   // HardwareKeyboard
import '../models/ics_source.dart';
import '../todos/todo_edit_screen.dart';
```

## R8 im Release-Build (`android/app/proguard-rules.pro`)

**Das war die Ursache, nach der wir vier Runden gesucht haben.** Jede
*geplante* Meldung fiel im fertigen APK aus — Serien-Erinnerungen,
Orts-Vorschläge, der Wecker zum Losfahren. Im Debug lief alles.

Flutter schaltet die Verkleinerung für **jeden** Release-Build selbst ein
(`FlutterPlugin.kt`: `releaseBuildType.isMinifyEnabled = true`); im Workflow
steht dazu keine Zeile, und in `build.gradle.kts` auch nicht. R8 wirft dabei
die generischen Signaturen weg. `flutter_local_notifications` legt seine
geplanten Meldungen mit Gson ab und braucht sie:

```
PlatformException(error, TypeToken must be created with a type argument:
new TypeToken<ArrayList<NotificationDetails>>() {}; When using code shrinkers
(ProGuard, R8, ...) make sure that generic signatures are preserved.)
  at ...FlutterLocalNotificationsPlugin.loadScheduledNotifications
  → saveScheduledNotification → zonedScheduleNotification → zonedSchedule
```

Drei Dinge daran sind gemein:

- `show()` kommt ohne Gson aus und funktionierte weiter. Die Test-Meldung kam
  also an, die 15 Sekunden später nicht — das sieht wie ein Rechte- oder
  Weckerzeiten-Problem aus und ist keines.
- Dasselbe Gson liest die Liste zurück. „Wecker insgesamt gestellt: 0" war
  keine Antwort, sondern derselbe Absturz noch einmal.
- „Kanal noch nicht angelegt" war Folge, nicht Ursache: Kanäle entstehen erst
  beim ersten **gezeigten** Hinweis.

Die Datei `android/app/proguard-rules.pro` behebt es; **Flutter hängt sie von
allein an die Release-Regeln, sobald es sie gibt** — eine Zeile in
`build.gradle.kts` braucht es nicht. Entscheidend sind `-keepattributes
Signature` und das Behalten von `TypeToken` samt seinen anonymen Unterklassen.

Merke für alles Künftige: R8 läuft **nur** im Release. Ein Fehler dieser Art
taucht in keinem Test, keinem `flutter run` und keinem Emulator-Debug auf,
sondern erst im APK aus dem Workflow. Wer eine Bibliothek einbaut, die zur
Laufzeit über Typen nachdenkt (Gson, Reflection, `fromJson` über Generics),
trägt ihre Regeln dort ein. `test/release_build_test.dart` hält die
wichtigsten Zeilen fest, damit sie niemand still wieder löscht.

## Selbst-Update (wie in RHS Einsatz)

Vorlage: `suchgebiet_karten/android/.../Updater.kt` im Programmieren-Repo.
Dort läuft alles native und meldet an eine WebView. Hier ist es geteilt:

- **Dart** (`services/update_service.dart`): Prüfung über `version.json` aus
  dem Release, Download mit Fortschritt nach `<cache>/update/kalender.apk`
- **Native** (`android/.../Updater.kt`, Channel `com.example.kalender/updater`)
  nur, was native sein MUSS: `versionCode` der Installation, `verifyApk`
  (gültiges Paket, gleicher Paketname, höhere Version) und `install` über
  FileProvider

Nötig im Manifest: `REQUEST_INSTALL_PACKAGES` und der FileProvider mit
`${applicationId}.files`; der Pfad `update/` in `res/xml/file_paths.xml` muss
zum Download-Ziel passen.

**Android zeigt immer sein eigenes Installationsfenster** — eine App ohne
Systemrechte kann sich nicht still selbst installieren. Fehlt die Erlaubnis
"Unbekannte Apps installieren", gibt `install` "settings" zurück und die
Einstellung wird geöffnet.

Geladen wird nach `.part` und erst am Ende umbenannt: ein Abbruch hinterlässt
so keine halbe Datei, die der Installer annehmen könnte.

`installedBuild` kommt jetzt vom System (echter versionCode) und fällt nur auf
`kBuildNumber` zurück, wenn der Kanal nicht antwortet.
