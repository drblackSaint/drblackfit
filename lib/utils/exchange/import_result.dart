import 'sheet_entity.dart';

/// Итог `DataImporter.applyImport` (PR4). Один тип — единая точка
/// для UI (PR5), вместо `ImportPreview.failed` + `ImportResult.success`
/// + отдельных `ImportOutcome.*` (см. A–E §6).
///
/// `ImportPreview` остаётся отдельным типом (фаза preview); этот enum
/// и класс относятся только к финальному результату `applyImport`.
enum ImportOutcome {
  /// Импорт применён.
  success,

  /// Ошибки валидации (preview или повторной в apply) — БД не тронута.
  failed,

  /// Не удалось создать `backup_pre_import_<ts>.zip` — импорт отменён
  /// **до** любых мутаций. См. A–E §4.3: backup обязателен, потому что
  /// rollback работает только при наличии backup.
  backupFailed,

  /// Применение упало; откат из backup успешен — БД восстановлена.
  applyFailedRolledBack,

  /// Применение упало; откат тоже упал — БД в неизвестном состоянии,
  /// у пользователя есть путь к backup для ручного восстановления.
  applyFailedRollbackFailed,

  /// У пользователя есть pending (`<file>.recovery-pending.json`):
  /// несохранённые изменения после повреждения. `reloadAll` после
  /// apply загрузил бы pending, а не импортированные данные —
  /// пользователь увидел бы «Импортировано», а состояние осталось бы
  /// старым. Отказ **до** backup/apply, БД не тронута.
  pendingRecoveryExists,
}

/// Результат `applyImport`. Для `success` — counts + warnings.
/// Для error-исходов — `errors` (сгруппированы по секциям) и/или
/// `backupPath` (путь к auto-backup для ручного восстановления).
///
/// **Это данные, а не UI-сообщение.** UI (PR5) по `outcome` выбирает
/// `MessageNotifier.showInfo/Error` или диалог со списком `errors` —
/// см. правило `[SUBSECTION: DIALOG ERROR BANNER]`.
class ImportResult {
  final ImportOutcome outcome;

  /// Сколько записей добавлено. Для error-исходов — сколько успело
  /// добавиться до сбоя (для `applyFailedRolledBack` обычно совпадает
  /// с preview, т.к. rollback вернул состояние).
  final int added;

  /// Сколько обновлено. См. [added].
  final int updated;

  /// Сколько удалено (variant C). См. [added].
  final int deleted;

  /// Ошибки валидации. Пусто, если `outcome != failed`.
  final List<ImportError> errors;

  /// Warnings (не блокируют импорт). Показываются в диалоге результата.
  final List<ImportError> warnings;

  /// Путь к auto-backup. Не-null только для `backupFailed` /
  /// `applyFailedRolledBack` / `applyFailedRollbackFailed`.
  final String? backupPath;

  /// Исключение, из-за которого `applyFailed*`. Для логов/диагностики.
  final Object? exception;

  const ImportResult({
    required this.outcome,
    this.added = 0,
    this.updated = 0,
    this.deleted = 0,
    this.errors = const [],
    this.warnings = const [],
    this.backupPath,
    this.exception,
  });

  bool get isSuccess => outcome == ImportOutcome.success;
  bool get hasErrors => errors.isNotEmpty;

  factory ImportResult.success({
    required int added,
    required int updated,
    required int deleted,
    List<ImportError> warnings = const [],
  }) =>
      ImportResult(
        outcome: ImportOutcome.success,
        added: added,
        updated: updated,
        deleted: deleted,
        warnings: warnings,
      );

  factory ImportResult.failed(
    List<ImportError> errors, {
    List<ImportError> warnings = const [],
  }) =>
      ImportResult(
        outcome: ImportOutcome.failed,
        errors: errors,
        warnings: warnings,
      );

  factory ImportResult.backupFailed(String message) => ImportResult(
        outcome: ImportOutcome.backupFailed,
        errors: [
          ImportError.error('backup', message),
        ],
      );

  factory ImportResult.pendingRecoveryExists([String? message]) =>
      ImportResult(
        outcome: ImportOutcome.pendingRecoveryExists,
        errors: [
          ImportError.error(
            'pending',
            message ??
                'Есть несохранённые изменения после повреждения '
                    '(pending). Сначала разрешите карантин в диалоге '
                    'восстановления, затем повторите импорт.',
          ),
        ],
      );

  factory ImportResult.applyFailedRolledBack({
    required String backupPath,
    required Object exception,
    List<ImportError> warnings = const [],
  }) =>
      ImportResult(
        outcome: ImportOutcome.applyFailedRolledBack,
        backupPath: backupPath,
        exception: exception,
        warnings: warnings,
      );

  factory ImportResult.applyFailedRollbackFailed({
    required String backupPath,
    required Object exception,
    List<ImportError> warnings = const [],
  }) =>
      ImportResult(
        outcome: ImportOutcome.applyFailedRollbackFailed,
        backupPath: backupPath,
        exception: exception,
        warnings: warnings,
      );

  @override
  String toString() =>
      'ImportResult(${outcome.name}, +$added ~$updated -$deleted, '
      'errors=${errors.length}, warnings=${warnings.length}, '
      'backup=${backupPath ?? "—"})';
}