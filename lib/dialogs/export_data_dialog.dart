import 'package:material_ui/material_ui.dart';

import '../repositories/app_data_store.dart';
import '../utils/exchange/data_exporter.dart';
import '../utils/exchange/exchange_sharing.dart';
import '../utils/exchange/export_format.dart';
import '../utils/exchange/sheet_registry.dart';
import '../utils/message_notifier.dart';
import '../widgets/dialog_error_banner.dart';

/// Диалог экспорта данных (план v3 §7.2).
///
/// Показывает сводку по активному профилю (N тренировок, M измерений,
/// K тренировочных дней, справочники), даёт выбрать формат
/// (XLSX по умолчанию / ZIP-CSV), по «Поделиться» — собирает файл
/// через [DataExporter] и отдаёт через системный Share.
///
/// `exporter` — DI-точка для тестов; по умолчанию `SheetRegistry.standard()`.
Future<void> showExportDataDialog({
  required BuildContext context,
  required AppDataStore store,
  DataExporter? exporter,
}) async {
  final effectiveExporter =
      exporter ?? DataExporter(registry: SheetRegistry.standard());
  await showDialog<void>(
    context: context,
    builder: (_) =>
        _ExportDataDialog(store: store, exporter: effectiveExporter),
  );
}

class _ExportDataDialog extends StatefulWidget {
  final AppDataStore store;
  final DataExporter exporter;

  const _ExportDataDialog({required this.store, required this.exporter});

  @override
  State<_ExportDataDialog> createState() => _ExportDataDialogState();
}

class _ExportDataDialogState extends State<_ExportDataDialog> {
  ExportFormat _format = ExportFormat.xlsx;
  bool _isWorking = false;
  String? _error;

  Future<void> _share() async {
    setState(() {
      _isWorking = true;
      _error = null;
    });

    try {
      final export = await widget.exporter.exportAllResult(
        widget.store,
        _format,
      );
      final bytes = export.bytes;
      final ext = _format == ExportFormat.xlsx ? 'xlsx' : 'zip';
      final ts = DateTime.now().millisecondsSinceEpoch;
      final fileName = 'drblackfit_export_$ts.$ext';

      if (!mounted) return;
      final result = await ExchangeSharing.shareBytes(
        bytes: bytes,
        fileName: fileName,
        text: 'Экспорт данных DrBlackFit',
      );

      if (!mounted) return;
      switch (result.outcome) {
        case ShareOutcome.shared:
          // MessageNotifier нужен живой context — вызываем до pop.
          // SnackBar рисуется Scaffold'ом под маршрутом диалога: пока
          // диалог открыт, он не виден; `pop` идёт сразу следом, поэтому
          // сообщение появляется вместе с закрытием.
          if (export.skippedOrphans > 0) {
            MessageNotifier.showWarning(
              'Экспорт готов; ${export.skippedOrphans} записей с '
              'отсутствующим упражнением не вошли в файл. Они остаются '
              'в приложении и в ZIP-бэкапе.',
              context,
            );
          } else {
            MessageNotifier.showInfo('Экспорт готов', context);
          }
          Navigator.pop(context);
          break;
        case ShareOutcome.dismissed:
          MessageNotifier.showInfo('Экспорт отменён', context);
          Navigator.pop(context);
          break;
        case ShareOutcome.failed:
          setState(() {
            _isWorking = false;
            _error = result.error ?? 'Не удалось экспортировать данные';
          });
          break;
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isWorking = false;
        _error = 'Не удалось собрать файл экспорта: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final profileName = store.currentProfile?.name ?? '—';
    return AlertDialog(
      title: const Text('Экспорт данных'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Sticky: баннер вне SingleChildScrollView — не уезжает при
          // прокрутке формы. `DialogErrorBanner` сам даёт SizedBox.shrink
          // при `message == null`.
          DialogErrorBanner(message: _error),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Будут выгружены данные профиля «$profileName»:',
                    style: Theme.of(context).textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  Text('• Тренировок: ${store.workouts.length}'),
                  Text('• Измерений: ${store.measurements.length}'),
                  Text('• Тренировочных дней: ${store.trainingDays.length}'),
                  Text(
                    '• Справочники: ${store.exercises.length} упражнений, '
                    '${store.categories.length} категорий, '
                    '${store.measurementCategories.length} категорий '
                    'измерений.',
                  ),
                  if (store.hasAnyUnresolvedQuarantine) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Внимание: есть неразрешённый карантин. Экспорт '
                      'содержит только текущие данные приложения и не '
                      'заменяет восстановление повреждённых файлов.',
                      style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  DropdownButtonFormField<ExportFormat>(
                    initialValue: _format,
                    decoration: const InputDecoration(
                      labelText: 'Формат',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: _isWorking
                        ? null
                        : (v) {
                            if (v != null) setState(() => _format = v);
                          },
                    items: const [
                      DropdownMenuItem(
                        value: ExportFormat.xlsx,
                        child: Text('XLSX (Excel)'),
                      ),
                      DropdownMenuItem(
                        value: ExportFormat.zipCsv,
                        child: Text('ZIP с CSV'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'XLSX рекомендуется для Excel. CSV — для скриптов и '
                    'Google Sheets.',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _isWorking ? null : () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _isWorking ? null : _share,
          child: _isWorking
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Поделиться'),
        ),
      ],
    );
  }
}
