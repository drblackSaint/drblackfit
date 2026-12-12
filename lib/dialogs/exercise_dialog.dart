import 'package:material_ui/material_ui.dart';

import '../data/category_entry.dart';
import '../data/exercise_entry.dart';
import '../data/repository_exceptions.dart';
import '../repositories/app_data_store.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';
import '../widgets/dropdown_with_actions.dart';
import 'category_dialog.dart';

/// Диалог создания / редактирования упражнения.
///
/// Контроллеры живут внутри `_ExerciseDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации диалога.
///
/// Кнопки «+»/«✎» у dropdown «Категория» открывают вложенный
/// [showCategoryDialog]; после его закрытия список категорий
/// перечитывается.
///
/// Возвращает id сохранённой записи или `null`, если пользователь отменил.
Future<int?> showExerciseDialog({
  required BuildContext context,
  required AppDataStore store,
  ExerciseEntry? initial,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _ExerciseDialog(store: store, initial: initial),
  );
}

class _ExerciseDialog extends StatefulWidget {
  final AppDataStore store;
  final ExerciseEntry? initial;

  const _ExerciseDialog({required this.store, this.initial});

  @override
  State<_ExerciseDialog> createState() => _ExerciseDialogState();
}

class _ExerciseDialogState extends State<_ExerciseDialog> {
  late final TextEditingController nameController;
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  int? selectedCategoryId;
  String? saveError;

  bool get isEditing => widget.initial != null;
  int? get initialId => widget.initial?.id;

  @override
  void initState() {
    super.initState();
    nameController =
        TextEditingController(text: widget.initial?.name ?? '');
    final initialCategoryId = widget.initial?.categoryId;
    if (initialCategoryId != null &&
        initialCategoryId != 0 &&
        widget.store.categories.any((c) => c.id == initialCategoryId)) {
      selectedCategoryId = initialCategoryId;
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    super.dispose();
  }

  Future<void> _onAddCategory() async {
    final newId = await showCategoryDialog(
      context: context,
      store: widget.store,
    );
    if (newId == null || !mounted) return;
    setState(() => selectedCategoryId = newId);
  }

  Future<void> _onEditCategory() async {
    final id = selectedCategoryId;
    if (id == null) return;
    final current = widget.store.categories.firstWhere(
      (c) => c.id == id,
      orElse: () => CategoryEntry(id: 0, name: ''),
    );
    if (current.id == 0) return;
    await showCategoryDialog(
      context: context,
      store: widget.store,
      initial: current,
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _onSave() async {
    if (!formKey.currentState!.validate()) return;
    setState(() => saveError = null);
    final name = nameController.text.trim();
    final categoryId = selectedCategoryId ?? 0;
    try {
      final int savedId;
      if (isEditing && initialId != null) {
        await widget.store.updateExercise(
          initialId!,
          ExerciseEntry(
            id: initialId!,
            name: name,
            categoryId: categoryId,
          ),
        );
        savedId = initialId!;
      } else {
        savedId = await widget.store.addExercise(
          ExerciseEntry(id: 0, name: name, categoryId: categoryId),
        );
      }
      if (mounted) Navigator.pop(context, savedId);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: упражнение сохранено (в pending-файл). id берём
      // из `PendingWriteException<int>` (`addExercise`), а для
      // `PendingWriteExceptionVoid` (`updateExercise`) — id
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
      insetPadding:
          const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(maxWidth: 640),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      title: Text(isEditing
          ? 'Редактировать упражнение'
          : 'Новое упражнение'),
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
                labelText: 'Название упражнения',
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
                final exists = widget.store.exercises.any((e) =>
                    e.name.toLowerCase() == name.toLowerCase() &&
                    (isEditing ? e.id != initialId : true));
                if (exists) {
                  return 'Упражнение с таким названием уже существует';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            DropdownWithActions<int?>(
              label: 'Категория',
              value: selectedCategoryId,
              items: [
                const DropdownMenuItem<int?>(
                  value: null,
                  child: Text('Без категории'),
                ),
                ...widget.store.categories.map((cat) =>
                    DropdownMenuItem<int?>(
                      value: cat.id,
                      child: Text(
                        cat.name,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                      ),
                    )),
              ],
              onChanged: (v) =>
                  setState(() => selectedCategoryId = v),
              onAdd: _onAddCategory,
              onEdit: _onEditCategory,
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