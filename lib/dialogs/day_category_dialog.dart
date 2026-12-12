import 'package:material_ui/material_ui.dart';

import '../data/day_category_entry.dart';
import '../data/repository_exceptions.dart';
import '../repositories/app_data_store.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';

/// Диалог создания / редактирования категории тренировочного дня.
///
/// Контроллеры живут внутри `_DayCategoryDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации диалога.
///
/// Возвращает id сохранённой записи или `null`, если пользователь отменил.
Future<int?> showDayCategoryDialog({
  required BuildContext context,
  required AppDataStore store,
  DayCategoryEntry? initial,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _DayCategoryDialog(store: store, initial: initial),
  );
}

class _DayCategoryDialog extends StatefulWidget {
  final AppDataStore store;
  final DayCategoryEntry? initial;

  const _DayCategoryDialog({required this.store, this.initial});

  @override
  State<_DayCategoryDialog> createState() => _DayCategoryDialogState();
}

class _DayCategoryDialogState extends State<_DayCategoryDialog> {
  late final TextEditingController nameController;
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  String? saveError;

  bool get isEditing => widget.initial != null;
  int? get initialId => widget.initial?.id;

  @override
  void initState() {
    super.initState();
    nameController =
        TextEditingController(text: widget.initial?.name ?? '');
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  Future<void> _onSave() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saveError = null);
    final name = nameController.text.trim();
    try {
      final int savedId;
      if (isEditing && initialId != null) {
        await widget.store.updateDayCategory(
          initialId!,
          DayCategoryEntry(id: initialId!, name: name),
        );
        savedId = initialId!;
      } else {
        savedId = await widget.store.addDayCategory(
          DayCategoryEntry(id: 0, name: name),
        );
      }
      if (mounted) Navigator.pop(context, savedId);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: категория дня сохранена (в pending-файл). id
      // берём из `PendingWriteException<int>` (`addDayCategory`), а для
      // `PendingWriteExceptionVoid` (`updateDayCategory`) — id
      // редактируемой записи.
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
          ? 'Редактировать категорию дня'
          : 'Новая категория дня'),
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
                helperText: 'до 200 символов',
                errorMaxLines: 3,
              ),
              maxLength: 200,
              validator: (value) {
                final name = value?.trim() ?? '';
                if (name.isEmpty) {
                  return 'Название не может быть пустым';
                }
                final exists = widget.store.dayCategories.any((c) =>
                    c.name.toLowerCase() == name.toLowerCase() &&
                    (isEditing ? c.id != initialId : true));
                if (exists) {
                  return 'Категория с таким названием уже существует';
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