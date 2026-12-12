import 'package:material_ui/material_ui.dart';

import '../data/category_entry.dart';
import '../data/repository_exceptions.dart';
import '../repositories/app_data_store.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';

/// Диалог создания / редактирования категории упражнений.
///
/// Контроллеры живут внутри `_CategoryDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации диалога.
/// Раньше `dispose` был в `finally` вокруг `await showDialog(...)`,
/// что давало `TextEditingController used after disposed` при ребилде
/// `TextFormField` в закрывающемся диалоге.
///
/// Возвращает id сохранённой записи или `null`, если пользователь отменил.
Future<int?> showCategoryDialog({
  required BuildContext context,
  required AppDataStore store,
  CategoryEntry? initial,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _CategoryDialog(store: store, initial: initial),
  );
}

class _CategoryDialog extends StatefulWidget {
  final AppDataStore store;
  final CategoryEntry? initial;

  const _CategoryDialog({required this.store, this.initial});

  @override
  State<_CategoryDialog> createState() => _CategoryDialogState();
}

class _CategoryDialogState extends State<_CategoryDialog> {
  late final TextEditingController nameController;
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  bool isCardio = false;
  String? saveError;

  bool get isEditing => widget.initial != null;
  int? get initialId => widget.initial?.id;

  @override
  void initState() {
    super.initState();
    nameController =
        TextEditingController(text: widget.initial?.name ?? '');
    isCardio = widget.initial?.cardio == 1;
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
        await widget.store.updateCategory(
          initialId!,
          CategoryEntry(
            id: initialId!,
            name: name,
            cardio: isCardio ? 1 : 0,
          ),
        );
        savedId = initialId!;
      } else {
        savedId = await widget.store.addCategory(
          CategoryEntry(id: 0, name: name, cardio: isCardio ? 1 : 0),
        );
      }
      if (mounted) Navigator.pop(context, savedId);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: категория сохранена (в pending-файл). id берём
      // из `PendingWriteException<int>` (`addCategory`), а для
      // `PendingWriteExceptionVoid` (`updateCategory`) — id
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
                helperText: 'до 300 символов',
                errorMaxLines: 3,
              ),
              maxLength: 300,
              maxLines: 2,
              validator: (value) {
                final name = value?.trim() ?? '';
                if (name.isEmpty) {
                  return 'Название не может быть пустым';
                }
                final exists = widget.store.categories.any((c) =>
                    c.name.toLowerCase() == name.toLowerCase() &&
                    (isEditing ? c.id != initialId : true));
                if (exists) {
                  return 'Категория с таким названием уже существует';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Checkbox(
                  value: isCardio,
                  onChanged: (v) =>
                      setState(() => isCardio = v ?? false),
                ),
                const Text('Кардио'),
              ],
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