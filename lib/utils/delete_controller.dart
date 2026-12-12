import 'package:material_ui/material_ui.dart';

import '../widgets/confirm_delete_dialog.dart';
import 'store_call.dart';
import 'undo_action.dart';
import 'undo_manager.dart';

/// Инкапсулирует цикл «подтверди → удали → обнови → предложи Undo».
///
/// Один контроллер создаётся на операцию. Все вариации настраиваются
/// параметрами:
/// - одиночное или множественное удаление (`items`);
/// - с Undo или без (`withUndo`);
/// - любые тексты подтверждения и успеха.
///
/// Контроллер не знает, что за хранилище: JSON, БД, облако. Всё
/// делегируется через `deleteOne` / `restoreOne` / `refresh`. Замена
/// `AppDataStore` на другую реализацию не потребует правок в контроллере.
///
/// Пример использования (журнал тренировок):
/// ```dart
/// final controller = DeleteController<WorkoutEntry>(
///   context: context,
///   deleteOne: (w) => _store.deleteWorkout(w.id),
///   restoreOne: _store.restoreWorkout,
///   refresh: _refreshData,
/// );
/// final ok = await controller.delete(
///   items: deleted,
///   title: 'Удалить тренировки?',
///   // content: '...' — для простого текста,
///   // contentWidget: _buildDeletePreview(deleted) — для списка.
///   contentWidget: _buildDeletePreview(deleted),
///   successMessage: 'Удалено: ${deleted.length}',
/// );
/// ```
///
/// Пример каскадного удаления без Undo (упражнение с записями в журнале
/// и в днях — откат такого масштаба не поддерживается):
/// ```dart
/// final controller = DeleteController<ExerciseEntry>(
///   context: context,
///   deleteOne: (e) => _store.deleteExercise(e.id),
///   restoreOne: (_) async {},   // не используется при withUndo: false
///   refresh: _refreshData,
/// );
/// await controller.delete(
///   items: [exercise],
///   title: 'Удалить упражнение?',
///   content: 'Каскадное удаление...',
///   successMessage: 'Упражнение удалено',
///   withUndo: false,
/// );
/// ```
class DeleteController<T> {
  final BuildContext context;
  final Future<void> Function(T item) deleteOne;
  final Future<void> Function(T item) restoreOne;
  final Future<void> Function() refresh;

  /// Опциональный batch-метод. Если задан — используется вместо
  /// N × `deleteOne` (одна запись на диск + один `refresh` в конце).
  /// Если не задан — fallback на поштучное удаление.
  final Future<void> Function(List<T> items)? bulkDelete;

  const DeleteController({
    required this.context,
    required this.deleteOne,
    required this.restoreOne,
    required this.refresh,
    this.bulkDelete,
  });

  /// Запрашивает подтверждение, удаляет `items`, обновляет состояние и,
  /// если `withUndo == true`, показывает SnackBar с кнопкой «Отменить».
  ///
  /// Возвращает:
  /// - `true` — удаление произошло (пользователь подтвердил);
  /// - `false` — пользователь отменил, `items` пуст или операция упала.
  ///
  /// Удаление идёт последовательно. При ошибке посреди цикла возвращается
  /// `false`, но уже удалённые элементы **ОСТАЮТСЯ** удалёнными
  /// (partial delete). Для all-or-nothing используйте `bulkDelete` —
  /// он атомарен в рамках одного менеджера.
  ///
  /// **By design change (rev. 5):** контракт изменён с `throw` на
  /// `return false + partial delete`. Раньше ошибка пробрасывалась
  /// наружу, но UI не ловил — пользователь терял данные молча.
  ///
  /// Каждый вызов идёт через `safeStoreCall<void>`: пользователь видит
  /// SnackBar (warning для pending, error для остального), Undo при
  /// ошибке не показывается.
  Future<bool> delete({
    required List<T> items,
    required String title,

    /// Текст превью (для простых диалогов). Опционален, если задан
    /// [contentWidget]. Ровно один из двух должен быть задан —
    /// `assert` в `showConfirmDeleteDialog` это ловит.
    String? content,

    /// Превью-виджет (для списков удаляемых). Приоритетнее [content].
    Widget? contentWidget,
    required String successMessage,
    bool withUndo = true,
  }) async {
    if (items.isEmpty) return false;

    if (!await showConfirmDeleteDialog(
      context: context,
      title: title,
      content: content,
      contentWidget: contentWidget,
    )) {
      return false;
    }

    // После await диалога контекст мог размонтироваться. Guard нужен и
    // для `use_build_context_synchronously` перед `safeStoreCall`.
    if (!context.mounted) return false;

    if (bulkDelete != null) {
      final result = await safeStoreCall<void>(
        context: context,
        action: 'удалить',
        call: () => bulkDelete!(items),
      );
      if (result is! Ok) return false;
    } else {
      for (final item in items) {
        final result = await safeStoreCall<void>(
          context: context,
          action: 'удалить',
          call: () => deleteOne(item),
        );
        // partial: уже удалённые элементы остаются удалёнными.
        if (result is! Ok) return false;
      }
    }
    await refresh();

    if (!context.mounted) return true;

    if (withUndo) {
      UndoManager.show(
        context: context,
        action: UndoAction<T>(
          items: items,
          message: successMessage,
          onRestore: restoreOne,
          onRefresh: refresh,
        ),
      );
    }
    return true;
  }
}