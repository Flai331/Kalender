import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:home_widget/home_widget.dart';
import '../models/todo.dart';
import 'category_service.dart';
import 'feedback_service.dart';
import 'local_service.dart';

class WidgetService {
  static const _appGroupId = 'group.com.example.kalender';
  static const _androidWidgetName = 'TodoWidgetReceiver';

  static bool get _supported => !kIsWeb && Platform.isAndroid;

  static Future<void> init() async {
    if (!_supported) return;
    await HomeWidget.setAppGroupId(_appGroupId);
  }

  /// Zeichnet das Widget aus der Datenbank neu.
  ///
  /// Ohne Zutun eines Bildschirms. Vorher wurde es nur aus dem `build` der
  /// Wochenansicht gefuettert, und zwar aus den To-dos des *sichtbaren*
  /// Zeitraums: wer in der Liste loeschte, im Formular loeschte oder einen
  /// Knopf auf dem Sperrbildschirm drueckte, bei dem stand im Widget noch
  /// der alte Stand — ein geloeschtes To-do blieb dort stehen.
  ///
  /// Wirft nie: das Widget ist Beiwerk, es darf kein Loeschen kippen.
  static Future<void> aktualisieren() async {
    if (!_supported) return;
    try {
      await update(
          todayTodos: await LocalService.getTodosForDate(DateTime.now()));
    } catch (e) {
      FeedbackService.log('Widget nicht aktualisierbar: $e');
    }
  }

  /// Writes today's todos grouped by category to shared storage and triggers redraw.
  static Future<void> update({required List<Todo> todayTodos}) async {
    if (!_supported) return;

    // Group by category, only scheduled + not completed
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final t in todayTodos) {
      if (t.isCompleted) continue;
      // Gruppiert wird nach dem NAMEN der Kategorie: das Widget zeigt den
      // Schluessel der Gruppe unveraendert als Ueberschrift an, und der ist
      // fuer Augen nicht gemacht ('vacation', 'haus_garten').
      grouped.putIfAbsent(CategoryService.labelOf(t.category), () => []).add({
        'id': t.id,
        'title': t.title,
        'isDone': t.status == TodoStatus.done,
        'estimatedMinutes': t.estimatedMinutes,
      });
    }

    await HomeWidget.saveWidgetData<String>('todos_json', jsonEncode(grouped));
    await HomeWidget.updateWidget(
      androidName: _androidWidgetName,
    );
  }
}
