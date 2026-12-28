// lib/dialogs/skipped_records_dialog.dart
import 'package:material_ui/material_ui.dart';

import '../repositories/app_data_store.dart';
import '../utils/backup_manager.dart';
import '../utils/pluralize.dart';
import '../widgets/dialog_error_banner.dart';

/// Диалог «часть записей не прочитана» (открывается из
/// `SkippedRecordsBanner`).
///
/// Показывает по каждому base: сколько записей не удалось разобрать при
/// загрузке и состояние снимка `<base>.pre-skip-save-*.json` — путь,
/// «будет создан при первом сохранении» или «не создан» (попытка уже
/// была и провалилась). Кнопка «Создать резервную копию» вызывает
/// `BackupManager.backup()`; ошибка показывается через
/// [DialogErrorBanner] (в диалогах `MessageNotifier` не используется —
/// SnackBar под `Navigator`-оверлеем не виден).
///
/// **Сводка обновляется перед показом**: снимок появляется только при
/// первом сохранении (пользовательском или служебном в `init` —
/// миграция/cleanup), которое может произойти после сборки кэша; без
/// `refreshCorruptionInfo()` путь в диалоге мог бы остаться `null`.
///
/// Снимок `*.pre-skip-save-*.json` **входит** в ZIP-бэкап как
/// recovery-артефакт в пределах бюджета (штатные `_dataFiles` — только
/// 10 JSON, артефакты добавляются отдельно) — в диалоге об этом есть
/// предупреждение.
Future<void> showSkippedRecordsDialog({
  required BuildContext context,
  required AppDataStore store,
}) async {
  // Снимок «до» создаётся первым сохранением — возможно, уже после
  // сборки кэша в init; без refresh путь мог бы остаться null.
  try {
    await store.refreshCorruptionInfo();
  } catch (_) {
    // Сводка — не критично для показа диалога: остаются прежние данные.
  }
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (_) => _SkippedRecordsDialog(store: store),
  );
}

class _SkippedRecordsDialog extends StatefulWidget {
  final AppDataStore store;

  const _SkippedRecordsDialog({required this.store});

  @override
  State<_SkippedRecordsDialog> createState() => _SkippedRecordsDialogState();
}

class _SkippedRecordsDialogState extends State<_SkippedRecordsDialog> {
  bool _busy = false;
  String? _error;
  String? _success;

  Future<void> _backup() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _success = null;
    });
    final result = await BackupManager.backup();
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (result == null) {
        _success =
            'Резервная копия создана или отправлена (отмена — не ошибка).';
      } else if (BackupManager.isBackupCancelled(result)) {
        // Пользователь закрыл share-шит: бэкапа нет, но это не ошибка.
        _success = 'Резервная копия не отправлена (отмена — не ошибка).';
      } else {
        _error = result;
      }
    });
  }

  /// Текст про снимок для одного base.
  String _snapshotText(SkippedRecordsInfo info) {
    final path = info.snapshotPath;
    if (path != null) return 'Снимок: $path';
    if (info.hasPreSkip) {
      return 'Есть снимок до потери записей, но путь не определён — '
          'создайте резервную копию.';
    }
    return 'Снимок будет создан при первом сохранении.';
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Часть записей не прочитана'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sticky: ошибка и успех сохранения не должны уезжать при
          // прокрутке списка записей.
          if (_error != null) DialogErrorBanner(message: _error),
          if (_success != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _success!,
                      style: TextStyle(
                        fontSize: 13,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'При запуске не удалось разобрать часть записей или '
                    'остался снимок до потери. В памяти этих записей уже '
                    'нет; при следующем сохранении файл будет перезаписан '
                    'без них, но снимок сохранится.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  for (final info in store.skippedRecords) ...[
                    Text(
                      info.count > 0
                          ? '${info.base}.json — ${info.count} '
                                '${pluralRu(info.count, 'запись', 'записи', 'записей')}'
                          : '${info.base}.json — есть снимок до потери записей',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _snapshotText(info),
                      style: theme.textTheme.bodySmall?.copyWith(fontSize: 11),
                    ),
                    const SizedBox(height: 8),
                  ],
                  const SizedBox(height: 4),
                  Text(
                    'Снимки «*.pre-skip-save-*.json» входят в резервную '
                    'копию.',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : _backup,
          child: const Text('Создать резервную копию'),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Закрыть'),
        ),
      ],
    );
  }
}
