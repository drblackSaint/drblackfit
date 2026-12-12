import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../repositories/app_data_store.dart';
import '../utils/exchange/data_importer.dart';
import '../utils/exchange/detect_format.dart';
import '../utils/exchange/export_format.dart';
import '../utils/exchange/import_preview.dart';
import '../utils/exchange/import_result.dart';
import '../utils/exchange/sheet_entity.dart';
import '../utils/exchange/sheet_registry.dart';
import '../utils/file_picker_provider.dart';
import '../utils/message_notifier.dart';
import '../utils/pluralize.dart';
import '../constants.dart';

/// Оркестратор импорта (план v3 §7.1, §7.3–§7.5).
///
/// Пайплайн:
///  1. `FilePickerProvider.pickFile` — выбор `.zip` / `.xlsx`.
///  2. `detectFormat` — определение формата по расширению / magic bytes.
///  3. `previewImport` — без записи в БД.
///  4. Ошибки → диалог ошибок, конец.
///  5. Preview-диалог: counts для обоих сценариев, warnings, удаления,
///     чекбокс variant C, кнопки «Отмена» / «Импортировать».
///  6. `applyImport` с выбранным `deleteMissing`.
///  7. Результат → диалог / `MessageNotifier` по `ImportOutcome`.
///
/// `importer` — DI-точка для тестов; по умолчанию `DataImporter` с
/// `SheetRegistry.standard()`. `FilePickerProvider.pickFile` тоже
/// подменяется в тестах (см. `file_picker_provider.dart`).
/// Публичная точка входа из `MainScreen`: выбор файла + делегирование.
Future<void> importDataFromFile({
  required BuildContext context,
  required AppDataStore store,
  DataImporter? importer,
}) async {
  final picked = await FilePickerProvider.pickFile(
    dialogTitle: 'Выберите файл данных',
    type: FileType.custom,
    allowedExtensions: ['zip', 'xlsx'],
  );
  if (picked == null || picked.path == null) return;
  if (!context.mounted) return;
  await importDataFromPath(
    context: context,
    store: store,
    path: picked.path!,
    importer: importer,
  );
}

/// Читает байты файла и передаёт в [importDataFromBytes].
Future<void> importDataFromPath({
  required BuildContext context,
  required AppDataStore store,
  required String path,
  DataImporter? importer,
}) async {
  final List<int> bytes;
  try {
    final file = File(path);
    final length = await file.length();
    if (length > kMaxImportFileSizeBytes) {
      // Сообщаем об отказе явно, не читая файл в память.
      if (context.mounted) {
        MessageNotifier.showError(
          'Файл слишком большой: '
          '${(length / 1024 / 1024).toStringAsFixed(1)} МБ, '
          'лимит ${kMaxImportFileSizeBytes ~/ 1024 ~/ 1024} МБ. '
          'Данные не изменены.',
          context,
        );
      }
      return;
    }
    bytes = await File(path).readAsBytes();
  } catch (e) {
    if (context.mounted) {
      MessageNotifier.showError(
        'Не удалось прочитать файл: $e. Данные не изменены.',
        context,
      );
    }
    return;
  }
  if (!context.mounted) return;
  await importDataFromBytes(
    context: context,
    store: store,
    bytes: bytes,
    fileName: path.split(RegExp(r'[\\/]')).last,
    importer: importer,
  );
}

/// Ядро без файлового I/O: принимает готовые [bytes] + [fileName]
/// (для `detectFormat` по расширению). Используется в widget-тестах
/// (fake-async не выполняет реальный I/O) и в integration-тестах,
/// где байты уже в памяти.
Future<void> importDataFromBytes({
  required BuildContext context,
  required AppDataStore store,
  required List<int> bytes,
  required String fileName,
  DataImporter? importer,
}) async {
  // 1. Определение формата.
  final ExportFormat format;
  try {
    format = detectFormat(fileName, bytes);
  } on SheetParseException catch (e) {
    if (context.mounted) MessageNotifier.showError(e.message, context);
    return;
  }
  if (!context.mounted) return;

  // 2. Preview.
  final effectiveImporter = importer ??
      DataImporter(store: store, registry: SheetRegistry.standard());
  final preview = await effectiveImporter.previewImport(bytes, format);
  if (!context.mounted) return;

  // 3. Ошибки → диалог, кроме чисто файловых: там диалог нечего
  // показывать построчно, а закрывать его пришлось бы вручную.
  if (preview.hasErrors) {
    final errorItems = preview.errors.where((e) => e.isError).toList();
    final onlyFileLevel = errorItems.isNotEmpty &&
        errorItems.every((e) => e.sectionName == 'file' && e.rowNumber == null);
    if (onlyFileLevel) {
      if (context.mounted) {
        MessageNotifier.showError(
          '${errorItems.map((e) => e.message).join(' ')} Данные не изменены.',
          context,
        );
      }
      return;
    }
    await _showImportErrorsDialog(context: context, errors: preview.errors);
    return;
  }

  // 4. Preview-диалог.
  final decision = await _showImportPreviewDialog(
    context: context,
    preview: preview,
    fileName: fileName,
    formatLabel: format == ExportFormat.xlsx ? 'XLSX' : 'ZIP-CSV',
  );
  if (decision == null || !context.mounted) return;

  // 5. Apply.
  final result = await effectiveImporter.applyImport(
    bytes,
    format,
    deleteMissing: decision.deleteMissing,
  );
  if (!context.mounted) return;

  // 6. Результат.
  await _showImportResultDialog(context: context, result: result);
}

// ============================================================
// Preview-диалог
// ============================================================

class ImportPreviewDecision {
  final bool deleteMissing;

  const ImportPreviewDecision({required this.deleteMissing});
}

Future<ImportPreviewDecision?> _showImportPreviewDialog({
  required BuildContext context,
  required ImportPreview preview,
  required String fileName,
  required String formatLabel,
}) =>
    showDialog<ImportPreviewDecision>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _ImportPreviewDialog(
        preview: preview,
        fileName: fileName,
        formatLabel: formatLabel,
      ),
    );

class _ImportPreviewDialog extends StatefulWidget {
  final ImportPreview preview;
  final String fileName;
  final String formatLabel;

  const _ImportPreviewDialog({
    required this.preview,
    required this.fileName,
    required this.formatLabel,
  });

  @override
  State<_ImportPreviewDialog> createState() => _ImportPreviewDialogState();
}

class _ImportPreviewDialogState extends State<_ImportPreviewDialog> {
  bool _deleteMissing = false;

  @override
  Widget build(BuildContext context) {
    final preview = widget.preview;
    final warnings = preview.warnings;
    final execChangeLabel = pluralRu(
      preview.isExecChangeCount,
      'записи',
      'записей',
      'записей',
    );
    final deletedLabel = pluralRu(
      preview.withDelete.deleted,
      'запись',
      'записи',
      'записей',
    );
    // Согласование глагола с числом: «Будет удалена 1 запись»,
    // «Будет удалено 2 записи», «Будет удалено 5 записей».
    final deletedVerb = pluralRu(
      preview.withDelete.deleted,
      'удалена',
      'удалено',
      'удалено',
    );

    return AlertDialog(
      title: const Text('Импорт данных'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _row('Файл', widget.fileName),
            _row('Формат', widget.formatLabel),
            const SizedBox(height: 12),
            const Divider(),
            const SizedBox(height: 8),
            Text(
              'Без удаления: добавится ${preview.withoutDelete.added}, '
              'обновится ${preview.withoutDelete.updated}',
            ),
            Text(
              'С удалением: добавится ${preview.withDelete.added}, '
              'обновится ${preview.withDelete.updated}, '
              'удалится ${preview.withDelete.deleted}',
            ),
            if (preview.isExecChangeCount > 0) ...[
              const SizedBox(height: 8),
              Text(
                'У ${preview.isExecChangeCount} $execChangeLabel '
                'изменится статус выполнения (isExec).',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (warnings.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'Предупреждения (${warnings.length}):',
                style: Theme.of(context).textTheme.labelLarge,
              ),
              for (final w in warnings.take(5))
                Text('• ${w.message}'),
              if (warnings.length > 5)
                Text('… и ещё ${warnings.length - 5}'),
            ],
            const SizedBox(height: 12),
            CheckboxListTile(
              value: _deleteMissing,
              onChanged: (v) =>
                  setState(() => _deleteMissing = v ?? false),
              title: const Text('Удалить отсутствующие в файле'),
              subtitle: preview.withDelete.deleted > 0
                  ? Text(
                      'Будет $deletedVerb ${preview.withDelete.deleted} '
                      '$deletedLabel: ${preview.deletions.take(3).map((d) => d.label).join("; ")}'
                      '${preview.deletions.length > 3 ? "…" : ""}',
                    )
                  : const Text(
                      'В файле нет отсутствующих записей — удалять нечего.',
                    ),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(
            context,
            ImportPreviewDecision(deleteMissing: _deleteMissing),
          ),
          child: const Text('Импортировать'),
        ),
      ],
    );
  }

  Widget _row(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 80,
              child: Text(
                label,
                style: const TextStyle(fontWeight: FontWeight.w500),
              ),
            ),
            Expanded(child: Text(value)),
          ],
        ),
      );
}

// ============================================================
// Диалог ошибок валидации
// ============================================================

Future<void> _showImportErrorsDialog({
  required BuildContext context,
  required List<ImportError> errors,
}) async {
  final errorsOnly = errors.where((e) => e.isError).toList();
  final bySection = <String, List<ImportError>>{};
  for (final e in errorsOnly) {
    bySection.putIfAbsent(e.sectionName, () => []).add(e);
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Ошибки валидации (${errorsOnly.length})'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final entry in bySection.entries) ...[
              Text(
                entry.key,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final e in entry.value)
                Padding(
                  padding: const EdgeInsets.only(left: 8, bottom: 2),
                  child: Text(
                    e.rowNumber != null
                        ? 'Строка ${e.rowNumber}: ${e.message}'
                        : e.message,
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

// ============================================================
// Диалог результата / уведомления
// ============================================================

Future<void> _showImportResultDialog({
  required BuildContext context,
  required ImportResult result,
}) async {
  switch (result.outcome) {
    case ImportOutcome.success:
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Импорт завершён'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Добавлено: ${result.added}'),
                Text('Обновлено: ${result.updated}'),
                if (result.deleted > 0) Text('Удалено: ${result.deleted}'),
                if (result.warnings.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Предупреждения (${result.warnings.length}):',
                    style: Theme.of(dialogContext).textTheme.labelLarge,
                  ),
                  for (final w in result.warnings.take(5))
                    Text('• ${w.message}'),
                  if (result.warnings.length > 5)
                    Text('… и ещё ${result.warnings.length - 5}'),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      break;
    case ImportOutcome.failed:
      await _showImportErrorsDialog(context: context, errors: result.errors);
      break;
    case ImportOutcome.backupFailed:
      MessageNotifier.showError(
        result.errors.isNotEmpty
            ? result.errors.first.message
            : 'Не удалось создать резервную копию перед импортом.',
        context,
      );
      break;
    case ImportOutcome.applyFailedRolledBack:
      MessageNotifier.showError(
        'Импорт не удался, данные восстановлены из авто-бэкапа '
        '«${result.backupPath ?? "—"}».',
        context,
      );
      break;
    case ImportOutcome.applyFailedRollbackFailed:
      MessageNotifier.showError(
        'Импорт не удался, откат тоже упал. '
        'Восстановите данные вручную из файла: '
        '«${result.backupPath ?? "—"}».',
        context,
      );
      break;
    case ImportOutcome.pendingRecoveryExists:
      MessageNotifier.showError(
        result.errors.isNotEmpty
            ? result.errors.first.message
            : 'Есть несохранённые изменения после повреждения '
                '(pending). Сначала разрешите карантин.',
        context,
      );
      break;
  }
}