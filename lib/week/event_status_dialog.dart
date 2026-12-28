import 'package:flutter/material.dart';
import '../app_colors.dart';
import '../models/calendar_event.dart';
import 'fahrzeit_zeile.dart';
import 'ort_zeile.dart';
import 'weg_zeile.dart';

class EventStatusDialog extends StatelessWidget {
  final CalendarEvent event;

  const EventStatusDialog({super.key, required this.event});

  static Future<String?> show({
    required BuildContext context,
    required CalendarEvent event,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => EventStatusDialog(event: event),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Unten die Leiste des Handys aussparen: auf Geraeten mit
    // Navigationsleiste lagen die unteren Knoepfe sonst dahinter und waren
    // nur halb zu sehen.
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.all(20),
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
                        color: AppColors.forCategory(event.category),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        event.title,
                        style: const TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ),
                    if (event.isFixed)
                      const Icon(Icons.lock,
                          size: 14, color: AppColors.fixedTag),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  _timeLabel,
                  style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      height: 1.6),
                ),
                OrtZeile(id: event.id, adresse: event.address),
                FahrzeitZeile(event: event),
                WegZeile(id: event.id),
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

  String get _timeLabel => FahrzeitZeile.zeitLabel(event);

  List<Widget> _buildActions(BuildContext context) {
    final actions = <Widget>[];

    if (event.status == EventStatus.pending) {
      actions.add(_ActionChip(
        label: 'Starten',
        icon: Icons.play_arrow,
        color: AppColors.started,
        onTap: () => Navigator.pop(context, 'start'),
      ));
    }
    if (event.status == EventStatus.started) {
      actions.add(_ActionChip(
        label: 'Pause',
        icon: Icons.pause,
        color: AppColors.paused,
        onTap: () => Navigator.pop(context, 'pause'),
      ));
      actions.add(_ActionChip(
        label: 'Fertig',
        icon: Icons.check_circle,
        color: AppColors.started,
        onTap: () => Navigator.pop(context, 'done'),
      ));
    }
    if (event.status == EventStatus.paused) {
      actions.add(_ActionChip(
        label: 'Weiter',
        icon: Icons.play_arrow,
        color: AppColors.started,
        onTap: () => Navigator.pop(context, 'resume'),
      ));
    }
    if (event.status == EventStatus.done) {
      actions.add(_ActionChip(
        label: 'Wieder öffnen',
        icon: Icons.undo,
        color: AppColors.textSecondary,
        onTap: () => Navigator.pop(context, 'reopen'),
      ));
    }

    // Die Adresse steht ohnehin am Termin - dann soll man von hier auch
    // losfahren koennen.
    if ((event.address ?? '').trim().isNotEmpty) {
      actions.add(_ActionChip(
        label: 'Navigieren',
        icon: Icons.navigation_outlined,
        color: AppColors.accent,
        onTap: () => Navigator.pop(context, 'navi'),
      ));
    }
    actions.add(_ActionChip(
      label: 'Bearbeiten',
      icon: Icons.edit_outlined,
      color: AppColors.textSecondary,
      onTap: () => Navigator.pop(context, 'edit'),
    ));
    actions.add(_ActionChip(
      label: 'Löschen',
      icon: Icons.delete_outline,
      color: Colors.redAccent,
      onTap: () => Navigator.pop(context, 'delete'),
    ));

    return actions;
  }
}

class _ActionChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _ActionChip({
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
