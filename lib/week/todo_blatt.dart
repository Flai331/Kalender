import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/todo.dart';
import '../services/listen_service.dart';

/// Die grosse Liste der To-dos, die noch keinen Platz haben.
///
/// Die Leiste unter der Woche ist eine Reihe Kacheln. Bei zwanzig offenen
/// To-dos hiess Einplanen: seitwaerts durch die Leiste suchen, dann im
/// Kalender zur Stunde scrollen, und weil ein Zug beides nicht gleichzeitig
/// kann, dazwischen hin und her. Dieses Blatt zeigt alle auf einmal,
/// untereinander und mit Suchfeld. Ein Tipp waehlt eines aus — es landet
/// in der Hand, das Blatt faellt zu, und der Platz wird im Kalender
/// angetippt.
///
/// Gibt das gewaehlte To-do zurueck, oder null, wenn niemand etwas waehlt.
class TodoBlatt extends StatefulWidget {
  final List<Todo> todos;

  const TodoBlatt({super.key, required this.todos});

  static Future<Todo?> zeigen(BuildContext context, List<Todo> todos) {
    return showModalBottomSheet<Todo>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (_) => TodoBlatt(todos: todos),
    );
  }

  /// Was die Suche uebrig laesst. Gross und klein ist egal — wer schnell
  /// tippt, tippt klein. Die Beschreibung zaehlt mit: wonach man sucht,
  /// steht oft dort und nicht im Titel.
  static List<Todo> gefiltert(List<Todo> todos, String suche) {
    final s = suche.trim().toLowerCase();
    if (s.isEmpty) return todos;
    return todos
        .where((t) =>
            t.title.toLowerCase().contains(s) ||
            t.description.toLowerCase().contains(s))
        .toList();
  }

  @override
  State<TodoBlatt> createState() => _TodoBlattState();
}

class _TodoBlattState extends State<TodoBlatt> {
  String _suche = '';

  @override
  Widget build(BuildContext context) {
    final liste = TodoBlatt.gefiltert(widget.todos, _suche);
    // Halbe Hoehe reicht nicht, ganze erschlaegt den Kalender dahinter.
    final hoehe = MediaQuery.of(context).size.height * 0.7;
    return SizedBox(
      height: hoehe,
      // Unten die Leiste des Handys aussparen, sonst liegt der letzte
      // Eintrag dahinter.
      child: SafeArea(
        top: false,
        child: Padding(
          // Die Tastatur schiebt das Blatt sonst zu, sobald jemand tippt.
          padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).viewInsets.bottom),
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.textDisabled,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                child: TextField(
                  autofocus: false,
                  style: const TextStyle(color: AppColors.textPrimary),
                  decoration: InputDecoration(
                    isDense: true,
                    prefixIcon: const Icon(Icons.search,
                        size: 20, color: AppColors.textDisabled),
                    hintText: '${widget.todos.length} offen \u2014 suchen',
                    hintStyle: const TextStyle(
                        color: AppColors.textDisabled, fontSize: 14),
                    filled: true,
                    fillColor: AppColors.card,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                  onChanged: (t) => setState(() => _suche = t),
                ),
              ),
              if (liste.isEmpty)
                const Expanded(
                  child: Center(
                    child: Text('Nichts gefunden',
                        style: TextStyle(color: AppColors.textDisabled)),
                  ),
                )
              else
                Expanded(
                  child: ListView.builder(
                    itemCount: liste.length,
                    itemBuilder: (_, i) => _zeile(liste[i]),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _zeile(Todo todo) {
    final mehrere = ListenService.alle.length > 1;
    return ListTile(
      dense: true,
      leading: Icon(Icons.circle,
          size: 12, color: Color(ListenService.farbeOf(todo.listeId))),
      title: Text(todo.title,
          style: const TextStyle(
              color: AppColors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600),
          maxLines: 1,
          overflow: TextOverflow.ellipsis),
      subtitle: Text(
        mehrere
            ? '${todo.estimatedMinutes} min \u00b7 '
                '${ListenService.nameOf(todo.listeId)}'
            : '${todo.estimatedMinutes} min',
        style: const TextStyle(color: AppColors.textDisabled, fontSize: 11),
      ),
      trailing: const Icon(Icons.pan_tool_alt_outlined,
          size: 18, color: AppColors.primary),
      onTap: () => Navigator.pop(context, todo),
    );
  }
}
