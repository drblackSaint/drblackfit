import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../data/measurement_category_entry.dart';
import '../data/repository_exceptions.dart';
import '../repositories/app_data_store.dart';
import '../utils/decimal_parse.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';

/// Диалог создания / редактирования категории измерений.
///
/// Контроллеры живут внутри `_MeasurementCategoryDialog` (StatefulWidget)
/// и диспозятся в `State.dispose()` — после exit-анимации диалога.
///
/// `targetController` принимает и точку, и запятую в качестве десятичного
/// разделителя (для русской раскладки).
///
/// Возвращает id сохранённой записи или `null`, если пользователь отменил.
Future<int?> showMeasurementCategoryDialog({
  required BuildContext context,
  required AppDataStore store,
  MeasurementCategoryEntry? initial,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) =>
        _MeasurementCategoryDialog(store: store, initial: initial),
  );
}

class _MeasurementCategoryDialog extends StatefulWidget {
  final AppDataStore store;
  final MeasurementCategoryEntry? initial;

  const _MeasurementCategoryDialog({
    required this.store,
    this.initial,
  });

  @override
  State<_MeasurementCategoryDialog> createState() =>
      _MeasurementCategoryDialogState();
}

class _MeasurementCategoryDialogState
    extends State<_MeasurementCategoryDialog> {
  late final TextEditingController nameController;
  late final TextEditingController targetController;
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  String? saveError;

  bool get isEditing => widget.initial != null;
  int? get initialId => widget.initial?.id;

  @override
  void initState() {
    super.initState();
    nameController =
        TextEditingController(text: widget.initial?.name ?? '');
    targetController = TextEditingController(
        text: widget.initial?.targetValue.toString() ?? '');
  }

  @override
  void dispose() {
    nameController.dispose();
    targetController.dispose();
    super.dispose();
  }

  Future<void> _onSave() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saveError = null);
    final name = nameController.text.trim();
    // Пустое поле → 0.0 (как было). Невалидное не пройдёт validator,
    // но tryParseDecimal защищает от расхождения validator/parse.
    final target = tryParseDecimal(targetController.text) ?? 0.0;
    try {
      final int savedId;
      if (isEditing && initialId != null) {
        await widget.store.updateMeasurementCategory(
          initialId!,
          MeasurementCategoryEntry(
            id: initialId!,
            name: name,
            targetValue: target,
          ),
        );
        savedId = initialId!;
      } else {
        savedId = await widget.store.addMeasurementCategory(
          MeasurementCategoryEntry(
            id: 0,
            name: name,
            targetValue: target,
          ),
        );
      }
      if (mounted) Navigator.pop(context, savedId);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: категория измерений сохранена (в pending-файл).
      // id берём из `PendingWriteException<int>`
      // (`addMeasurementCategory`), а для `PendingWriteExceptionVoid`
      // (`updateMeasurementCategory`) — id редактируемой записи.
      final pendingId =
          e is PendingWriteException<int> ? e.result : initialId;
      if (mounted) {
        // Warning внутри диалога допустим, т.к. диалог сразу закрывается
        // (`Navigator.pop` ниже): оверлея уже нет, SnackBar виден.
        MessageNotifier.showWarning(
          'Сохранено, но не в основной файл '
          '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
          'Разрешите карантин в диалоге восстановления.',
          context,
        );
        Navigator.pop(context, pendingId);
      }
    } on RepositoryException catch (e) {
      if (mounted) {
        setState(() => saveError = describeRepositoryException(e));
      }
    } on StateError catch (e) {
      if (mounted) {
        setState(() => saveError = describeStateError(e));
      }
    } catch (e) {
      if (mounted) {
        setState(() => saveError = 'Не удалось сохранить: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(isEditing
          ? 'Редактировать категорию'
          : 'Новая категория'),
      content: Form(
        key: formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DialogErrorBanner(message: saveError),
            TextFormField(
              controller: nameController,
              decoration: const InputDecoration(
                labelText: 'Название категории',
                errorMaxLines: 3,
              ),
              maxLength: 200,
              validator: (value) {
                final name = value?.trim() ?? '';
                if (name.isEmpty) {
                  return 'Название не может быть пустым';
                }
                final exists = widget.store.measurementCategories.any(
                    (c) =>
                        c.name.toLowerCase() == name.toLowerCase() &&
                        (isEditing ? c.id != initialId : true));
                if (exists) {
                  return 'Категория с таким названием уже существует';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: targetController,
              decoration: const InputDecoration(
                labelText: 'Целевое значение (см/кг/%)',
                errorMaxLines: 3,
              ),
              keyboardType: const TextInputType.numberWithOptions(
                  decimal: true),
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]')),
              ],
              validator: (value) {
                final text = (value ?? '').trim();
                if (text.isEmpty) return null;
                if (tryParseDecimal(text) == null) {
                  return 'Введите число';
                }
                return null;
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _onSave,
          child: Text(isEditing ? 'Сохранить' : 'Добавить'),
        ),
      ],
    );
  }
}