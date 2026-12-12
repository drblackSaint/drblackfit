import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../constants.dart';
import '../data/repository_exceptions.dart';
import '../utils/message_notifier.dart';
import '../utils/rest_timer_controller.dart';
import '../widgets/dialog_error_banner.dart';
import 'package:provider/provider.dart';
import '../repositories/app_data_store.dart';

/// Открывает диалог таймера отдыха, беря контроллер из Provider.
///
/// На шаге 4 `initialSeconds` — константа, `onSaveDefault` — no-op.
/// На шаге 5 будет использоваться `SettingsEntry.restDurationSeconds`
/// и `AppDataStore.saveRestDuration`.
Future<void> openRestTimerDialog(BuildContext context) async {
  final controller =
      Provider.of<RestTimerController>(context, listen: false);
  final store = Provider.of<AppDataStore>(context, listen: false);
  final initial = store.settings?.restDurationSeconds ??
      kDefaultRestDurationSeconds;
  await showRestTimerDialog(
    context: context,
    controller: controller,
    initialSeconds: initial,
    onSaveDefault: store.saveRestDuration,
  );
}

/// Открывает диалог настройки / управления таймером отдыха.
///
/// Если таймер активен — диалог показывает оставшееся время и
/// кнопки `+15 / −15 / Стоп`. Иначе — пресеты, «Своё», чекбокс
/// «Запомнить как значение по умолчанию» и «Старт».
Future<void> showRestTimerDialog({
  required BuildContext context,
  required RestTimerController controller,
  required int initialSeconds,
  required Future<void> Function(int) onSaveDefault,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => RestTimerDialog(
      controller: controller,
      initialSeconds: initialSeconds,
      onSaveDefault: onSaveDefault,
    ),
  );
}

class RestTimerDialog extends StatefulWidget {
  final RestTimerController controller;
  final int initialSeconds;
  final Future<void> Function(int) onSaveDefault;

  const RestTimerDialog({
    super.key,
    required this.controller,
    required this.initialSeconds,
    required this.onSaveDefault,
  });

  @override
  State<RestTimerDialog> createState() => _RestTimerDialogState();
}

class _RestTimerDialogState extends State<RestTimerDialog> {
  final TextEditingController _customController = TextEditingController();
  int? _selectedPreset;
  bool _rememberAsDefault = false;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    if (kRestDurationOptions.contains(widget.initialSeconds)) {
      _selectedPreset = widget.initialSeconds;
    } else {
      _customController.text = widget.initialSeconds.toString();
    }
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  int? _resolveSeconds() {
    if (_selectedPreset != null) return _selectedPreset;
    final v = int.tryParse(_customController.text.trim());
    if (v == null) return null;
    if (v < kRestDurationMinSeconds || v > kRestDurationMaxSeconds) {
      return null;
    }
    return v;
  }

  String? _validationError() {
    if (_selectedPreset != null) return null;
    final text = _customController.text.trim();
    if (text.isEmpty) return null;
    final v = int.tryParse(text);
    if (v == null ||
        v < kRestDurationMinSeconds ||
        v > kRestDurationMaxSeconds) {
      return 'Введите от $kRestDurationMinSeconds '
          'до $kRestDurationMaxSeconds секунд';
    }
    return null;
  }

  bool get _isValid => _resolveSeconds() != null;

  void _onPresetTap(int v) {
    setState(() {
      _selectedPreset = v;
      _customController.text = '';
    });
  }

  void _onCustomChanged(String _) {
    setState(() => _selectedPreset = null);
  }

  Future<void> _onStart() async {
    final seconds = _resolveSeconds();
    if (seconds == null) return;

    if (_rememberAsDefault) {
      setState(() {
        _saving = true;
        _error = null;
      });
      try {
        await widget.onSaveDefault(seconds);
      } on PendingWriteExceptionBase catch (e) {
        // Pending — не ошибка: значение сохранено (в pending-файл).
        // Стартуем таймер и закрываем диалог, пользователю — warning
        // (он переживёт pop: диалог закрывается сразу ниже).
        if (mounted) {
          MessageNotifier.showWarning(
            'Значение сохранено, но не в основной файл '
            '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
            'Разрешите карантин в диалоге восстановления.',
            context,
          );
        }
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _error = 'Не удалось сохранить значение по умолчанию';
        });
        return;
      }
      if (!mounted) return;
    }

    widget.controller.start(seconds);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        if (widget.controller.isActive) {
          return _buildActiveDialog(context);
        }
        return _buildSetupDialog(context);
      },
    );
  }

  Widget _buildSetupDialog(BuildContext context) {
    final error = _error ?? _validationError();
    return AlertDialog(
      title: const Text('Таймер отдыха'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Sticky: ошибка сохранения не должна уезжать при скролле.
          DialogErrorBanner(message: error),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final v in kRestDurationOptions)
                        ChoiceChip(
                          label: Text('$v с'),
                          selected: _selectedPreset == v,
                          onSelected: (_) => _onPresetTap(v),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _customController,
                    keyboardType: TextInputType.number,
                    inputFormatters: [
                      FilteringTextInputFormatter.digitsOnly,
                    ],
                    decoration: const InputDecoration(
                      labelText: 'Своё, сек',
                      hintText: '10–3600',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: _onCustomChanged,
                  ),
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    value: _rememberAsDefault,
                    onChanged: (v) =>
                        setState(() => _rememberAsDefault = v ?? false),
                    title: const Text('Запомнить как значение по умолчанию'),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: (_isValid && !_saving) ? _onStart : null,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Старт'),
        ),
      ],
    );
  }

  Widget _buildActiveDialog(BuildContext context) {
    final remaining = widget.controller.remaining;
    final colorScheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('Таймер отдыха'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            _formatDuration(remaining),
            style: Theme.of(context).textTheme.displayMedium?.copyWith(
                  color: remaining.inSeconds <= 5
                      ? colorScheme.error
                      : colorScheme.primary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => widget.controller.addTime(15),
                child: const Text('+15 с'),
              ),
              OutlinedButton(
                onPressed: () => widget.controller.addTime(-15),
                child: const Text('−15 с'),
              ),
              FilledButton.tonal(
                onPressed: () {
                  widget.controller.stop();
                  Navigator.of(context).pop();
                },
                child: const Text('Стоп'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}