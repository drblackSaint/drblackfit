/// Контракт для любого действия, которое можно отменить.
///
/// Реализации:
/// - [UndoAction] — отмена удаления группы сущностей одного типа.
///
/// В будущем сюда можно добавить UndoDateShiftAction, UndoBulkEditAction
/// и любые другие обратимые операции. [UndoManager] работает через
/// этот интерфейс и не завязан на конкретный тип действия.
abstract interface class UndoableAction {
  /// Текст, который показывается пользователю в SnackBar
  /// (например, «Удалено: 3»).
  String get message;

  /// Выполняет откат. Может бросить исключение — [UndoManager]
  /// перехватит его и покажет сообщение об ошибке.
  Future<void> execute();
}

/// Описание операции «отменить удаление группы сущностей».
///
/// Инкапсулирует:
/// - снимок удалённых записей;
/// - функцию восстановления одной записи (обычно делегирует в
///   `AppDataStore.restore*`, который идёт в `EntityRepository.insertEntry`);
/// - функцию обновления состояния после восстановления
///   (обычно `refresh*` или локальный `_refreshData`).
///
/// Пример использования в виджете:
/// ```dart
/// UndoManager.show(
///   context: context,
///   action: UndoAction<WorkoutEntry>(
///     items: deleted,
///     message: 'Удалено: ${deleted.length}',
///     onRestore: _store.restoreWorkout,
///     onRefresh: _refreshData,
///   ),
/// );
/// ```
class UndoAction<T> implements UndoableAction {
  /// Снимок удалённых записей. Восстановление идёт в порядке списка.
  final List<T> items;

  @override
  final String message;

  /// Восстановление одной записи.
  final Future<void> Function(T item) onRestore;

  /// Обновление состояния после восстановления всех записей.
  final Future<void> Function() onRefresh;

  const UndoAction({
    required this.items,
    required this.message,
    required this.onRestore,
    required this.onRefresh,
  });

  @override
  Future<void> execute() async {
    for (final item in items) {
      await onRestore(item);
    }
    await onRefresh();
  }
}