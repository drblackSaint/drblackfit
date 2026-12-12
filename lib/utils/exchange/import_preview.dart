import 'sheet_entity.dart';

/// Счётчики одной секции для одного сценария (с удалением / без).
class ImportCounts {
  final int added;
  final int updated;
  final int deleted;

  const ImportCounts({
    this.added = 0,
    this.updated = 0,
    this.deleted = 0,
  });

  @override
  String toString() => 'ImportCounts(added=$added, updated=$updated, '
      'deleted=$deleted)';
}

/// Одна удаляемая запись — для отображения в диалоге preview
/// (`§7.3 плана v3`: «Полный список удаляемых (id + дата + имя)»).
class DeletionItem {
  final String sectionName;
  final int id;
  final String label;

  const DeletionItem({
    required this.sectionName,
    required this.id,
    required this.label,
  });

  @override
  String toString() => 'DeletionItem($sectionName, id=$id, "$label")';
}

/// Результат `DataImporter.previewImport` — **без записи в БД**.
///
/// **Это данные, а не UI-сообщение.** UI (PR5) рендерит в диалоге
/// preview: `withDelete` / `withoutDelete` counts, `deletions` (для
/// чекбокса variant C), `isExecChangeCount`, `warnings`. `errors`
/// (severity = error) → диалог ошибок, `hasErrors == true` блокирует
/// кнопку «Импортировать».
class ImportPreview {
  final bool hasErrors;
  final List<ImportError> errors;
  final List<ImportError> warnings;

  /// Counts, если variant C **включён** (удалять отсутствующие).
  final ImportCounts withDelete;

  /// Counts, если variant C **выключен**.
  final ImportCounts withoutDelete;

  /// Список удаляемых записей (для UI). Считается всегда — UI
  /// показывает его только при включённом чекбоксе variant C.
  final List<DeletionItem> deletions;

  /// Сколько у записей журнала изменится `isExec` (§UX S10 из плана).
  final int isExecChangeCount;

  const ImportPreview({
    required this.hasErrors,
    this.errors = const [],
    this.warnings = const [],
    this.withDelete = const ImportCounts(),
    this.withoutDelete = const ImportCounts(),
    this.deletions = const [],
    this.isExecChangeCount = 0,
  });

  bool get isReady => !hasErrors;

  factory ImportPreview.failed(
    List<ImportError> errors, {
    List<ImportError> warnings = const [],
  }) =>
      ImportPreview(
        hasErrors: true,
        errors: errors,
        warnings: warnings,
      );

  factory ImportPreview.ready({
    required ImportCounts withDelete,
    required ImportCounts withoutDelete,
    List<ImportError> warnings = const [],
    List<DeletionItem> deletions = const [],
    int isExecChangeCount = 0,
  }) =>
      ImportPreview(
        hasErrors: false,
        warnings: warnings,
        withDelete: withDelete,
        withoutDelete: withoutDelete,
        deletions: deletions,
        isExecChangeCount: isExecChangeCount,
      );

  @override
  String toString() => 'ImportPreview('
      '${hasErrors ? "failed" : "ready"}, '
      'errors=${errors.length}, warnings=${warnings.length}, '
      'withDelete=$withDelete, withoutDelete=$withoutDelete, '
      'deletions=${deletions.length}, isExec=$isExecChangeCount)';
}