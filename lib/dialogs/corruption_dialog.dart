import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../data/data_manager.dart';
import '../repositories/app_data_store.dart';
import '../utils/exchange/exchange_sharing.dart';
import '../utils/corruption_recovery.dart';
import '../utils/pluralize.dart';
import '../widgets/dialog_status_banner.dart';

/// Чтение файла карантина для «Выгрузить как есть» в
/// [RecoveryPreviewDialog].
///
/// DI-точка для widget-тестов: реальный `File.readAsBytes` в fake-async
/// `testWidgets` не завершается, поэтому тест подменяет чтение и
/// проверяет именно обработку `ShareOutcome` (как `ExchangeSharing.
/// shareProvider`). В проде — обычное чтение файла.
@visibleForTesting
Future<List<int>> Function(File file) recoveryPreviewFileReader = (file) =>
    file.readAsBytes();

/// Текст статуса успешного восстановления:
/// «Восстановлено N записей [(M конфликт(ов) переназначен(ы))]. Backup: …».
///
/// Вынесено из диалога ради unit-теста склонений (`pluralize_test` не
/// покрывает составные фразы): грамматика «1 запись / 2 записи /
/// 5 записей» и «1 конфликт переназначен / 2 конфликта переназначены»
/// иначе проверяется только глазами.
@visibleForTesting
String recoverySuccessMessage({
  required int applied,
  required int droppedConflicts,
  required String? backupPath,
}) {
  final appliedLabel = pluralRu(applied, 'запись', 'записи', 'записей');
  final extra = droppedConflicts > 0
      ? ' ($droppedConflicts '
            '${pluralRu(droppedConflicts, 'конфликт', 'конфликта', 'конфликтов')} '
            '${pluralRu(droppedConflicts, 'переназначен', 'переназначены', 'переназначены')})'
      : '';
  return 'Восстановлено $applied $appliedLabel$extra. '
      'Backup: ${backupPath ?? '—'}';
}

/// Диалог управления карантинами.
///
/// Список по base (порядок — `corruptionCache`, собранный
/// `refreshCorruptionInfo`). Для каждого base:
///  * corruptFiles — с кнопками «Выгрузить» / «Удалить»;
///  * `hasPending` — блок «N записей в pending»; для leaf — кнопка
///    «Разрешить» (после подтверждения — `dismissQuarantine`: отказ от
///    восстановления, pending теряется, main перезаписывается текущими
///    `_entries`); для reference — кнопка «Заменить основной файл…» с
///    отдельным подтверждением (автоматического merge/восстановления нет);
///  * reference-таблицы (`isReferenceTable`) — пометка «автовосстановление
///    недоступно (FK)» (кнопка «Восстановить» отсутствует);
///  * pending-corrupt (`isPendingCorrupt`) — подпись «pending потерян».
///
/// «Очистить все» — с подтверждением. Обрабатывает базы раздельно:
/// удаляет все corruptFiles, leaf-pending разрешает через
/// `dismissQuarantine`, а reference-pending **не** заменяет пакетно —
/// добавляет сообщение об ошибке/предупреждении.
///
/// Разрешение карантина для **leaf**-таблиц происходит при удалении
/// последней main-копии (`DataManager.deleteCorruptFile`: dismiss до
/// delete, main перезаписывается текущими, возможно пустыми `_entries`).
/// Для **reference**-таблиц при активном карантине последняя main-копия
/// защищена; при неактивном (main валиден, pending нет) она архивируется
/// в `.resolved-*` (не удаляется). Сбой одной базы не мешает обработать
/// остальные: ошибки собираются и показываются один раз.
///
/// **Диалог не слушает store.** После действий — `store.refreshCorruptionInfo()`
/// (или `dismissQuarantine`, который делает `reloadAll`) + `setState`.
/// Это проще, чем `Consumer` внутри `showDialog`, и следует паттерну
/// `import_data_dialog`.
Future<void> showCorruptionDialog({
  required BuildContext context,
  required AppDataStore store,
}) => showDialog<void>(
  context: context,
  builder: (_) => _CorruptionDialog(store: store),
);

class _CorruptionDialog extends StatefulWidget {
  final AppDataStore store;

  const _CorruptionDialog({required this.store});

  @override
  State<_CorruptionDialog> createState() => _CorruptionDialogState();
}

class _CorruptionDialogState extends State<_CorruptionDialog> {
  bool _busy = false;

  /// Результат последнего действия. Показывается баннером внутри диалога:
  /// `MessageNotifier` здесь не виден — `SnackBar` рисуется `Scaffold`-ом
  /// **под** маршрутом диалога.
  String? _status;
  bool _statusIsError = true;

  void _setStatus(String message, {bool isError = true}) {
    if (!mounted) return;
    setState(() {
      _status = message;
      _statusIsError = isError;
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      // refreshCorruptionInfo инкрементит corruptionVersion и делает
      // notifyListeners; но диалог не подписан на store — перерисовываем
      // вручную.
      await widget.store.refreshCorruptionInfo();
      if (mounted) setState(() {});
    } catch (e) {
      _setStatus('Не удалось выполнить: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share(CorruptFile file) async {
    List<int> bytes;
    try {
      bytes = await file.file.readAsBytes();
    } catch (e) {
      _setStatus('Не удалось прочитать файл: $e');
      return;
    }
    final fileName = file.file.path.split(RegExp(r'[\\/]')).last;
    final result = await ExchangeSharing.shareBytes(
      bytes: bytes,
      fileName: fileName,
      text: 'Карантин DrBlackFit: ${file.baseName}',
    );
    if (!mounted) return;
    switch (result.outcome) {
      case ShareOutcome.shared:
        break; // без сообщения — пользователь видит share-диалог
      case ShareOutcome.dismissed:
        break; // отмена — не ошибка
      case ShareOutcome.failed:
        _setStatus(result.error ?? 'Не удалось поделиться файлом');
    }
  }

  Future<void> _delete(CorruptFile file) async {
    final fileName = file.file.path.split(RegExp(r'[\\/]')).last;
    final info =
        _infoFor(file.baseName) ??
        _infoFor(
          file.baseName.endsWith('.recovery-pending')
              ? file.baseName.substring(
                  0,
                  file.baseName.length - '.recovery-pending'.length,
                )
              : file.baseName,
        );
    final ok = await _confirmDelete(file, fileName, info);
    if (ok != true) return;
    await _run(
      () => widget.store.deleteCorruptFile(
        info?.base ?? file.baseName,
        file.file,
      ),
    );
  }

  /// Текст подтверждения зависит от ситуации (иначе «Удалить/Очистить»
  /// обещает не то, что произойдёт).
  Future<bool?> _confirmDelete(
    CorruptFile file,
    String fileName,
    CorruptionInfo? info,
  ) {
    final body = _deleteBody(file, info);
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Удалить файл карантина?'),
        content: Text(
          'Файл «$fileName» будет убран. Перед этим создаётся снимок; '
          'последняя копия сохраняется.\n\n$body',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
  }

  CorruptionInfo? _infoFor(String base) {
    final infos = widget.store.corruptionCache ?? const [];
    for (final i in infos) {
      if (i.base == base) return i;
    }
    return null;
  }

  bool _isLastMainCopy(CorruptFile file, CorruptionInfo? info) {
    if (info == null) return false;
    if (file.isPendingCorrupt) return false;
    final mainCopies = info.corruptFiles
        .where((c) => !c.isPendingCorrupt)
        .length;
    return mainCopies <= 1;
  }

  String _deleteBody(CorruptFile file, CorruptionInfo? info) {
    // Ветки повторяют фактическую логику `DataManager.deleteCorruptFile`
    // (порядок важен): текст подтверждения не должен обещать не то, что
    // произойдёт на диске.
    if (file.isPendingCorrupt) {
      return 'Перед удалением будет создан снимок `pre-dismiss-*`; '
          'активный pending-файл не изменится.';
    }
    final isReference = info?.isReferenceTable ?? false;
    final hasPending = info?.hasPending ?? false;
    final mainQuarantined = info?.mainQuarantined ?? false;
    final wasQuarantined = info?.wasQuarantined ?? false;
    final isLastMain = _isLastMainCopy(file, info);

    // Последняя main-копия reference при активном карантине — отказ.
    if (isReference &&
        isLastMain &&
        (mainQuarantined || wasQuarantined || hasPending)) {
      return 'Карантин справочника активен: последняя копия не удаляется. '
          'Выгрузите её и восстановите данные вручную или из резервной '
          'копии; при наличии pending замена основного файла выполняется '
          'только отдельной кнопкой „Заменить основной файл…“ с '
          'подтверждением.';
    }
    // Последняя main-копия leaf при pending — удаление запрещено.
    if (isLastMain && hasPending) {
      return 'Сначала разрешите несохранённые изменения (pending) кнопкой '
          '„Разрешить“. Копия карантина не удаляется.';
    }
    // Последняя main-копия, карантин неактивен (leaf или reference):
    // копия не удаляется, а переносится в `.resolved-*`.
    if (isLastMain && !mainQuarantined && !wasQuarantined && !hasPending) {
      return 'Копия будет перенесена в `.resolved-*` (не удалена); '
          'основной файл не изменится.';
    }
    // Последняя main-копия leaf при активном карантине: снимки + dismiss
    // + `.resolved-*`; старые байты в активное состояние не входят.
    if (isLastMain && (mainQuarantined || wasQuarantined) && !hasPending) {
      return 'Основной файл будет заменён текущими данными приложения '
          '(возможно, пустым списком), карантин снимется. Если основного '
          'файла нет, он будет создан из этих данных. Повреждённые байты '
          'из копии в активное состояние не войдут: они останутся в '
          'снимке `pre-dismiss-*` и в `.resolved-*`.';
    }
    if (info != null && !isLastMain) {
      return 'Перед удалением будет создан снимок `pre-dismiss-*`; '
          'другая main-копия останется.';
    }
    return 'Перед удалением будет создан снимок `pre-dismiss-*`.';
  }

  Future<void> _dismiss(CorruptionInfo info) async {
    final ok = await _confirmDismiss(info);
    if (ok != true) return;
    await _run(() => widget.store.dismissQuarantine(info.base));
  }

  Future<bool?> _confirmDismiss(CorruptionInfo info) {
    if (info.isReferenceTable) {
      final profilesNote = info.base == 'profiles'
          ? ' Для `profiles` новый pending-профиль (например, id 1) '
              'заменит активные профили: старый профиль перестанет быть '
              'видимым, журнал/измерения/дни старого профиля могут '
              'скрыться, связи по id могут сломаться.'
          : '';
      return showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Заменить основной файл справочника?'),
          content: Text(
            'Основной файл `${info.base}.json` будет заменён текущими '
            'данными приложения (pending). Старые записи из него исчезнут '
            'из активного состояния; их байты останутся в `.corrupt-*` '
            '(если есть) и, если основной файл существовал, в снимке '
            '`pre-dismiss-*` main. Если основного файла уже не было '
            '(legacy), старые байты остаются только в `.corrupt-*`; сам '
            '`dismissQuarantine()` без `source` его не удаляет.$profilesNote '
            'Продолжить?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: TextButton.styleFrom(foregroundColor: Colors.red),
              child: const Text('Заменить основной файл'),
            ),
          ],
        ),
      );
    }
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Отклонить несохранённые изменения?'),
        content: Text(
          'Pending для ${info.base}.json будет отложен, а перед перезаписью '
          'main создаётся снимок `pre-dismiss-*`. Основной файл будет '
          'заменён текущими данными приложения (возможно, пустым списком); '
          'если основного файла нет, он будет создан из этих данных. '
          'Данные можно будет восстановить из снимка.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: TextButton.styleFrom(foregroundColor: Colors.red),
            child: const Text('Отклонить'),
          ),
        ],
      ),
    );
  }

  Future<void> _onRestore(CorruptFile file) async {
    if (_busy) return;
    setState(() => _busy = true);
    RecoveryAttempt<dynamic> attempt;
    try {
      attempt = await widget.store.tryRecoverCorrupt(file.baseName, file.file);
    } catch (e) {
      _setStatus('Не удалось прочитать карантин: $e');
      if (mounted) setState(() => _busy = false);
      return;
    }
    if (!mounted) return;
    if (!attempt.success) {
      _setStatus(attempt.error ?? 'Не удалось восстановить');
      setState(() => _busy = false);
      return;
    }
    final decision = await showRecoveryPreview(
      context: context,
      store: widget.store,
      corruptFile: file,
      attempt: attempt,
    );
    if (decision != true || !mounted) {
      if (mounted) setState(() => _busy = false);
      return;
    }
    // applyRecovery внутри вызывает reloadAll → менеджеры пересоздаются,
    // corruptionCache пересобирается через _refreshCorruptionInfoSilent.
    try {
      final result = await widget.store.applyRecovery(
        file.baseName,
        file.file,
        attempt.recovered,
      );
      if (!mounted) return;
      if (result.success) {
        _setStatus(
          recoverySuccessMessage(
            applied: result.applied,
            droppedConflicts: result.droppedConflicts,
            backupPath: result.preRecoveryBackupPath,
          ),
          isError: false,
        );
      } else {
        _setStatus(result.error ?? 'Не удалось применить');
      }
    } catch (e) {
      _setStatus('Ошибка применения: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearAll() async {
    if (_busy) return;
    final ok = await _confirmClearAll();
    if (ok != true) return;
    setState(() => _busy = true);
    final infos = widget.store.corruptionCache ?? const [];
    final errors = <String>[];
    try {
      // Каждый base обрабатывается отдельно. Ошибка удаления одной копии
      // не должна отменять dismiss: снимок main+pending делает именно он.
      for (final info in infos) {
        for (final file in info.corruptFiles) {
          try {
            await widget.store.deleteCorruptFile(info.base, file.file);
          } catch (e) {
            errors.add('${info.base}.json: $e');
          }
        }
        if (info.hasPending) {
          if (info.isReferenceTable) {
            // Reference-pending не заменяет основной файл пакетно:
            // замена — только вручную, отдельной кнопкой и с
            // подтверждением. Сообщение собирается, остальные базы
            // обрабатываются дальше.
            errors.add(
              '${info.base}.json: pending справочника не заменяет основной '
              'файл пакетно; откройте запись и подтвердите замену отдельно.',
            );
            continue;
          }
          try {
            await widget.store.dismissQuarantine(info.base);
          } catch (e) {
            errors.add('${info.base}.json: $e');
          }
        }
      }
      try {
        await widget.store.refreshCorruptionInfo();
      } catch (e) {
        errors.add('обновление списка: $e');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted) return;
    if (errors.isNotEmpty) {
      _setStatus('Не удалось обработать: ${errors.join('; ')}');
    }
  }

  Future<bool?> _confirmClearAll() => showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Очистить все карантины?'),
      content: const Text(
        'Перед каждой перезаписью создаётся снимок main/pending; '
        'последняя копия leaf сохраняется как `resolved-*`, последняя '
        'копия справочника при активном карантине не удаляется.\n\n'
        'Для журнала, измерений и дней (leaf) основной файл будет '
        'создан или перезаписан текущим состоянием (возможно пустым) — '
        'снимок останется.\n\n'
        'Pending справочников не заменяет основной файл пакетно; для них '
        'замена выполняется только отдельно и с подтверждением. Неактивные '
        'копии (в т.ч. справочников) переносятся в `.resolved-*`, активные '
        'последние копии справочников защищены.\n\n'
        'Pending leaf будет отложен, а не удалён безвозвратно.\n\n'
        'Данные можно будет восстановить из снимков.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          child: const Text('Очистить'),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final infos = widget.store.corruptionCache ?? const [];

    return AlertDialog(
      title: const Text('Повреждённые файлы'),
      content: SizedBox(
        width: 500,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Sticky: результат последнего действия не должен уезжать
            // при прокрутке списка карантинов.
            DialogStatusBanner(message: _status, isError: _statusIsError),
            Flexible(
              child: SingleChildScrollView(
                child: infos.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('Карантинов нет.'),
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final info in infos) ...[
                            _buildBaseBlock(info),
                            const Divider(height: 24),
                          ],
                        ],
                      ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        if (infos.isNotEmpty)
          TextButton(
            onPressed: _busy ? null : _clearAll,
            child: const Text('Очистить все…'),
          ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Закрыть'),
        ),
      ],
    );
  }

  Widget _buildBaseBlock(CorruptionInfo info) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              '${info.base}.json',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            if (info.isReferenceTable) ...[
              const SizedBox(width: 8),
              Text(
                '(справочник, FK)',
                style: TextStyle(
                  fontSize: 11,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        if (info.isReferenceTable)
          Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 4),
            child: Text(
              'Автовосстановление недоступно: id используется как FK. '
              'Выгрузите файл и восстановите вручную.',
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        if (info.hasPending)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    info.isReferenceTable
                        ? 'Есть несохранённые изменения (pending) для '
                            'справочника. Автоматического восстановления/'
                            'слияния нет: замена основного файла выполняется '
                            'только вручную — кнопкой „Заменить основной '
                            'файл…“; старые записи из main будут заменены; '
                            'их байты останутся в `.corrupt-*` (если есть) '
                            'и, если main существовал, в снимке '
                            '`pre-dismiss-*` main.'
                        : 'Есть несохранённые изменения после повреждения '
                            '(pending). Они сохранятся при восстановлении.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: _busy ? null : () => _dismiss(info),
                  child: Text(
                    info.isReferenceTable
                        ? 'Заменить основной файл…'
                        : 'Разрешить',
                  ),
                ),
              ],
            ),
          ),
        // «Карантин без копии»: main битый/отсутствует, все `.corrupt-*`
        // удалены. Действий нет — только предупреждение (read-only).
        if (info.corruptFiles.isEmpty && !info.hasPending)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: Text(
              info.mainQuarantined
                  ? 'Копия удалена, карантин не разрешён. Если основной файл '
                        'ещё на диске, следующий запуск создаст копию '
                        'заново; если основной файл отсутствует, '
                        'автоматически восстановить его нельзя — '
                        'используйте снимки или резервные копии.'
                  : 'Файлы карантина удалены, карантин не разрешён. '
                        'Перезапустите приложение.',
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final file in info.corruptFiles) _buildFileRow(file),
      ],
    );
  }

  /// Reference-таблица: `isReferenceTable` в `corruptionCache`
  /// (у `CorruptFile` этого флага нет). `_buildFileRow` получает
  /// `info`, но `file.baseName` может быть `<base>.recovery-pending`
  /// у pending-corrupt — такие уже отсечены в `_buildFileRow`.
  bool _isReference(CorruptFile file) {
    final infos = widget.store.corruptionCache ?? const [];
    for (final i in infos) {
      if (i.base == file.baseName) return i.isReferenceTable;
    }
    return false;
  }

  Widget _buildFileRow(CorruptFile file) {
    final fileName = file.file.path.split(RegExp(r'[\\/]')).last;
    final sizeStr = _formatSize(file.sizeBytes);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  fileName,
                  style: const TextStyle(fontSize: 12),
                  overflow: TextOverflow.ellipsis,
                ),
                if (file.isPendingCorrupt)
                  Text(
                    'pending потерян (был повреждён)',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                Text(
                  sizeStr,
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (!file.isPendingCorrupt && !_isReference(file))
            TextButton(
              onPressed: _busy ? null : () => _onRestore(file),
              child: const Text('Восстановить'),
            ),
          TextButton(
            onPressed: _busy ? null : () => _share(file),
            child: const Text('Выгрузить'),
          ),
          TextButton(
            onPressed: _busy ? null : () => _delete(file),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes Б';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} КБ';
    }
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} МБ';
  }
}

/// Preview восстановления: стратегия, «M из N», «пропущено».
/// Пользователь решает «Применить» (→ `store.applyRecovery`) или
/// «Отмена». «Выгрузить как есть» — share исходного corrupt-файла,
/// диалог остаётся открытым.
Future<bool?> showRecoveryPreview({
  required BuildContext context,
  required AppDataStore store,
  required CorruptFile corruptFile,
  required RecoveryAttempt<dynamic> attempt,
}) => showDialog<bool>(
  context: context,
  barrierDismissible: false,
  builder: (_) => RecoveryPreviewDialog(
    store: store,
    corruptFile: corruptFile,
    attempt: attempt,
  ),
);

class RecoveryPreviewDialog extends StatefulWidget {
  final AppDataStore store;
  final CorruptFile corruptFile;
  final RecoveryAttempt<dynamic> attempt;

  const RecoveryPreviewDialog({
    super.key,
    required this.store,
    required this.corruptFile,
    required this.attempt,
  });

  @override
  State<RecoveryPreviewDialog> createState() => _RecoveryPreviewDialogState();
}

class _RecoveryPreviewDialogState extends State<RecoveryPreviewDialog> {
  bool _busy = false;

  /// Ошибка выгрузки. Баннером внутри диалога, а не `MessageNotifier`:
  /// `SnackBar` под маршрутом диалога не виден.
  String? _status;

  void _setStatus(String message) {
    if (!mounted) return;
    setState(() => _status = message);
  }

  Future<void> _share() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final bytes = await recoveryPreviewFileReader(widget.corruptFile.file);
      final fileName = widget.corruptFile.file.path
          .split(RegExp(r'[\\/]'))
          .last;
      // `shareBytes` не бросает: исход приходит в `result.outcome`.
      // `catch` ниже ловит только `readAsBytes`.
      final result = await ExchangeSharing.shareBytes(
        bytes: bytes,
        fileName: fileName,
        text: 'Карантин DrBlackFit: ${widget.corruptFile.baseName}',
      );
      if (!mounted) return;
      switch (result.outcome) {
        case ShareOutcome.shared:
          break; // пользователь видит share-диалог — сообщение не нужно
        case ShareOutcome.dismissed:
          break; // отмена — не ошибка
        case ShareOutcome.failed:
          _setStatus(result.error ?? 'Не удалось выгрузить файл');
      }
    } catch (e) {
      _setStatus('Не удалось выгрузить: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _strategyLabel(String strategy) {
    switch (strategy) {
      case 'as-is':
        return 'как есть';
      case 'wrap-object':
        return 'обёрнут в массив';
      case 'trim-tail':
        return 'обрезан хвост';
      case 'scan-braces':
        return 'сканер скобок';
      default:
        return strategy;
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.attempt;
    final recoveredCount = a.recovered.length;
    final summary = 'Восстановлено: $recoveredCount из ${a.totalFound}';
    return AlertDialog(
      title: const Text('Восстановление из карантина'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sticky: ошибка выгрузки не должна уезжать при скролле.
          DialogStatusBanner(message: _status),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Файл: ${widget.corruptFile.file.path.split(RegExp(r'[\\/]')).last}',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 8),
                  Text('Стратегия: «${_strategyLabel(a.strategy)}»'),
                  Text(summary),
                  if (a.skipped > 0)
                    Text(
                      'Не удалось прочитать: ${a.skipped} '
                      '${pluralRu(a.skipped, 'запись', 'записи', 'записей')}',
                    ),
                  const SizedBox(height: 8),
                  Text(
                    'Записи будут добавлены к текущему состоянию. '
                    'Существующие записи имеют приоритет; конфликты id получат '
                    'новые id (кроме справочников).',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Будет создан backup: '
                    '${widget.corruptFile.baseName}.pre-recovery-<ts>.json',
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : _share,
          child: const Text('Выгрузить как есть'),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context, true),
          child: const Text('Применить'),
        ),
      ],
    );
  }
}
