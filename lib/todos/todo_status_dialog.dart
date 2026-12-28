import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../week/ort_zeile.dart';
import '../models/todo.dart';
import '../services/local_service.dart';
import '../week/weg_zeile.dart';

class TodoStatusDialog extends StatefulWidget {
  final Todo todo;

  const TodoStatusDialog({super.key, required this.todo});

  static Future<String?> show({
    required BuildContext context,
    required Todo todo,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => TodoStatusDialog(todo: todo),
    );
  }

  @override
  State<TodoStatusDialog> createState() => _TodoStatusDialogState();
}

class _TodoStatusDialogState extends State<TodoStatusDialog> {
  late List<SubTask> _subTasks;

  @override
  void initState() {
    super.initState();
    _subTasks = List.from(widget.todo.subTasks);
  }

  void _toggleSubTask(String id, bool isDone) {
    final prev = List<SubTask>.from(_subTasks);
    final newSubTasks = _subTasks
        .map((s) => s.id == id ? s.copyWith(isDone: isDone) : s)
        .toList();
    setState(() => _subTasks = newSubTasks);
    LocalService.saveTodo(widget.todo.copyWith(subTasks: newSubTasks))
        .catchError((_) {
      // rollback on save failure
      if (mounted) setState(() => _subTasks = prev);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Unten die Leiste des Handys aussparen: auf Geraeten mit
    // Navigationsleiste lagen die unteren Knoepfe sonst dahinter und waren
    // nur halb zu sehen. SafeArea nimmt dafuer MediaQuery.padding, und das
    // ist bei offener Tastatur null — doppelt gerechnet wird also nichts.
    //
    // Und scrollbar: mit vielen Teilschritten ist das Blatt sonst hoeher
    // als der Bildschirm.
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: SingleChildScrollView(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                20, 20, 20, 20 + MediaQuery.of(context).viewInsets.bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: AppColors.forCategory(widget.todo.category),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.todo.title,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    if (widget.todo.isFixed)
                      const Icon(Icons.lock,
                          size: 14, color: AppColors.fixedTag),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _timeInfo(),
                  style: const TextStyle(
                      color: AppColors.textSecondary, fontSize: 13),
                ),
                // Nur, wenn ein Ort dransteht: ein To-do ohne Ziel braucht
                // den Hinweis nicht, dass es keines hat.
                if ((widget.todo.address ?? '').trim().isNotEmpty)
                  OrtZeile(
                      id: widget.todo.id, adresse: widget.todo.address),
                WegZeile(id: widget.todo.id),
                if (_subTasks.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  const Divider(color: AppColors.divider),
                  ..._subTasks.map((s) => CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: s.isDone,
                        activeColor: AppColors.primary,
                        title: Text(
                          s.title,
                          style: TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 14,
                            decoration:
                                s.isDone ? TextDecoration.lineThrough : null,
                          ),
                        ),
                        onChanged: (val) => _toggleSubTask(s.id, val ?? false),
                      )),
                ],
                if (widget.todo.isScheduled) ...[
                  const SizedBox(height: 12),
                  const Divider(color: AppColors.divider),
                  const SizedBox(height: 8),
                  const Text(
                    'Verschieben um',
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final m in _schnell)
                        _MiniChip(
                          label: '+$m',
                          onTap: () => Navigator.pop(context, 'shift:$m'),
                        ),
                      _MiniChip(label: '… Min', onTap: _eigeneZahl),
                    ],
                  ),
                ],
                const SizedBox(height: 16),
                const Divider(color: AppColors.divider),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _buildActions(context),
                ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _timeInfo() {
    if (widget.todo.scheduledStartHour != null) {
      final sh = widget.todo.scheduledStartHour!;
      final sm = widget.todo.scheduledStartMinute ?? 0;
      final total = sh * 60 + sm + widget.todo.estimatedMinutes;
      final eh = (total ~/ 60) % 24;
      final em = total % 60;
      final start = '${sh.toString().padLeft(2, '0')}:${sm.toString().padLeft(2, '0')}';
      final end   = '${eh.toString().padLeft(2, '0')}:${em.toString().padLeft(2, '0')}';
      return '$start – $end  ·  ${widget.todo.estimatedMinutes} Min';
    }
    return '${widget.todo.estimatedMinutes} Min geplant';
  }

  /// Die drei Knoepfe, die ohne Nachfrage verschieben.
  static const _schnell = [5, 10, 15];

  /// Fragt nach einer eigenen Zahl und verschiebt darum.
  ///
  /// Minus zieht vor — wer frueher anfangen will, tippt -10. Null und
  /// Unsinn tun nichts, statt den Dialog zu schliessen.
  /// Das Eingabefeld fuer die eigene Zahl.
  ///
  /// Als Feld und nicht oertlich in [_eigeneZahl]: das Blatt geht mit einer
  /// kurzen Bewegung zu, und solange die laeuft, haengt das TextField noch
  /// an seinem Regler. Ein dispose direkt nach dem showDialog wirft dann
  /// "was used after being disposed".
  final _eigene = TextEditingController();

  @override
  void dispose() {
    _eigene.dispose();
    super.dispose();
  }

  Future<void> _eigeneZahl() async {
    _eigene.clear();
    final wert = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Um wie viele Minuten?',
            style: TextStyle(color: AppColors.textPrimary, fontSize: 16)),
        content: TextField(
          controller: _eigene,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          style: const TextStyle(color: AppColors.textPrimary),
          decoration: const InputDecoration(
            hintText: 'z. B. 20 — mit Minus davor zieht es vor',
            hintStyle:
                TextStyle(color: AppColors.textSecondary, fontSize: 13),
          ),
          onSubmitted: (t) => Navigator.pop(ctx, int.tryParse(t.trim())),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Abbrechen',
                style: TextStyle(color: AppColors.textSecondary)),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(ctx, int.tryParse(_eigene.text.trim())),
            child: const Text('Verschieben',
                style: TextStyle(color: AppColors.primary)),
          ),
        ],
      ),
    );
    if (!mounted || wert == null || wert == 0) return;
    if (!context.mounted) return;
    Navigator.pop(context, 'shift:$wert');
  }

  List<Widget> _buildActions(BuildContext context) {
    final actions = <Widget>[];

    if (widget.todo.status == TodoStatus.pending) {
      actions.add(_Chip(
        label: 'Starten',
        icon: Icons.play_arrow,
        color: AppColors.started,
        onTap: () => Navigator.pop(context, 'start'),
      ));
    }
    if (widget.todo.status == TodoStatus.started) {
      actions.add(_Chip(
        label: 'Pause',
        icon: Icons.pause,
        color: AppColors.paused,
        onTap: () => Navigator.pop(context, 'pause'),
      ));
      actions.add(_Chip(
        label: 'Fertig ✓',
        icon: Icons.check_circle,
        color: AppColors.started,
        onTap: () => Navigator.pop(context, 'done'),
      ));
    }
    if (widget.todo.status == TodoStatus.paused) {
      actions.add(_Chip(
        label: 'Weiter',
        icon: Icons.play_arrow,
        color: AppColors.started,
        onTap: () => Navigator.pop(context, 'resume'),
      ));
    }
    if (widget.todo.status == TodoStatus.done) {
      actions.add(_Chip(
        label: 'Wieder öffnen',
        icon: Icons.undo,
        color: AppColors.textSecondary,
        onTap: () => Navigator.pop(context, 'reopen'),
      ));
    }

    if (widget.todo.isScheduled) {
      actions.add(_Chip(
        label: 'Aus Kalender entfernen',
        icon: Icons.event_busy,
        color: AppColors.textSecondary,
        onTap: () => Navigator.pop(context, 'unschedule'),
      ));
    }

    // Auch ein To-do kann ein Ziel haben - der Einkauf faehrt ja irgendwo
    // hin.
    if ((widget.todo.address ?? '').trim().isNotEmpty) {
      actions.add(_Chip(
        label: 'Navigieren',
        icon: Icons.navigation_outlined,
        color: AppColors.accent,
        onTap: () => Navigator.pop(context, 'navi'),
      ));
    }

    actions.add(_Chip(
      label: 'Bearbeiten',
      icon: Icons.edit_outlined,
      color: AppColors.primary,
      onTap: () => Navigator.pop(context, 'edit'),
    ));

    actions.add(_Chip(
      label: 'Löschen',
      icon: Icons.delete_outline,
      color: Colors.redAccent,
      onTap: () => Navigator.pop(context, 'delete'),
    ));

    return actions;
  }
}

/// Ein kleiner Knopf ohne Sinnbild — fuer die Verschiebe-Zahlen.
///
/// Die grossen Knoepfe mit Sinnbild passen zu viert nicht nebeneinander,
/// auch nicht auf dem schmaleren Pixel.
class _MiniChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _MiniChip({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(20),
          border:
              Border.all(color: AppColors.primary.withValues(alpha: 0.4)),
        ),
        child: Text(
          label,
          style: const TextStyle(
              color: AppColors.primary,
              fontSize: 13,
              fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _Chip({
    required this.label,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: color),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(color: color, fontSize: 13)),
          ],
        ),
      ),
    );
  }
}
