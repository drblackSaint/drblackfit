import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../data/measurement_category_entry.dart';
import '../data/measurement_entry.dart';
import '../data/repository_exceptions.dart';
import '../repositories/app_data_store.dart';
import '../constants.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';
import '../widgets/dropdown_with_actions.dart';
import 'measurement_category_dialog.dart';
import '../utils/decimal_parse.dart';

/// Диалог создания / редактирования измерения.
///
/// Контроллеры живут внутри `_MeasurementDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации диалога.
///
/// Предусловие «нет категорий измерений» проверяется ДО открытия
/// диалога — SnackBar виден нормально, т.к. диалога ещё нет.
///
/// Возвращает id сохранённой записи или `null`, если пользователь отменил.
Future<int?> showMeasurementDialog({
  required BuildContext context,
  required AppDataStore store,
  MeasurementEntry? initial,
  DateTime? initialDate,
}) async {
  if (store.measurementCategories.isEmpty) {
    MessageNotifier.showError(
      'Сначала добавьте категории измерений '
      '(меню -> Категории измерений)',
      context,
    );
    return null;
  }

  return showDialog<int>(
    context: context,
    builder: (_) => _MeasurementDialog(
      store: store,
      initial: initial,
      initialDate: initialDate,
    ),
  );
}

class _MeasurementDialog extends StatefulWidget {
  final AppDataStore store;
  final MeasurementEntry? initial;
  final DateTime? initialDate;

  const _MeasurementDialog({
    required this.store,
    this.initial,
    this.initialDate,
  });

  @override
  State<_MeasurementDialog> createState() => _MeasurementDialogState();
}

class _MeasurementDialogState extends State<_MeasurementDialog> {
  late DateTime selectedDate;
  int? selectedCategoryId;
  late final TextEditingController valueController;
  late final TextEditingController commentController;
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();
  String? saveError;

  bool get isEditing => widget.initial != null;
  int? get initialId => widget.initial?.id;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    selectedDate = initial != null
        ? DateTime.parse(initial.date)
        : (widget.initialDate ?? DateTime.now());
    selectedCategoryId = initial?.categoryId;
    valueController = TextEditingController(
        text: initial != null ? initial.value.toString() : '');
    commentController =
        TextEditingController(text: initial?.comment ?? '');
  }

  @override
  void dispose() {
    valueController.dispose();
    commentController.dispose();
    super.dispose();
  }

  Future<void> _onAddCategory() async {
    final newId = await showMeasurementCategoryDialog(
      context: context,
      store: widget.store,
    );
    if (newId == null || !mounted) return;
    setState(() => selectedCategoryId = newId);
  }

  Future<void> _onEditCategory() async {
    final id = selectedCategoryId;
    if (id == null) return;
    final current = widget.store.measurementCategories.firstWhere(
      (c) => c.id == id,
      orElse: () => MeasurementCategoryEntry(id: 0, name: ''),
    );
    if (current.id == 0) return;
    await showMeasurementCategoryDialog(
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

    // Validator уже прошёл, но tryParseDecimal безопаснее double.parse:
    // не бросит, если валидатор и парсер когда-нибудь разойдутся.
    final parsedValue = tryParseDecimal(valueController.text);
    if (parsedValue == null) return;
    final value = parsedValue;
    final dateStr = DateFormat('yyyy-MM-dd').format(selectedDate);
    final trimmedComment = commentController.text.trim();
    final comment = trimmedComment.isEmpty ? null : trimmedComment;

    try {
      final int savedId;
      if (isEditing && initialId != null) {
        // Копия существующего измерения: `copyWith` сохраняет поля, которых
        // нет в форме (profileId и всё, что появится в модели позже).
        // `comment: null` здесь означает «стереть комментарий».
        await widget.store.updateMeasurement(
          initialId!,
          widget.initial!.copyWith(
            categoryId: selectedCategoryId!,
            value: value,
            date: dateStr,
            comment: comment,
          ),
        );
        savedId = initialId!;
      } else {
        // Создание с нуля (не копия) — конструктор.
        savedId = await widget.store.addMeasurement(
          MeasurementEntry(
            id: 0,
            categoryId: selectedCategoryId!,
            value: value,
            date: dateStr,
            comment: comment,
          ),
        );
      }
      if (mounted) Navigator.pop(context, savedId);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: измерение сохранено (в pending-файл). id берём
      // из `PendingWriteException<int>` (`addMeasurement`), а для
      // `PendingWriteExceptionVoid` (`updateMeasurement`) — id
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
          ? 'Редактировать измерение'
          : 'Новое измерение'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DialogErrorBanner(message: saveError),
          Flexible(
            child: SingleChildScrollView(
              child: Form(
                key: formKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onTap: () async {
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: selectedDate,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                          locale: kAppLocale,
                        );
                        if (picked != null && mounted) {
                          setState(() => selectedDate = picked);
                        }
                      },
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Дата',
                          border: OutlineInputBorder(),
                        ),
                        child: Text(DateFormat('yyyy-MM-dd')
                            .format(selectedDate)),
                      ),
                    ),
                    const SizedBox(height: 16),
                    DropdownWithActions<int>(
                      label: 'Категория',
                      value: selectedCategoryId,
                      items: widget.store.measurementCategories
                          .map((c) => DropdownMenuItem<int>(
                                value: c.id,
                                child: Text(
                                  c.name,
                                  overflow: TextOverflow.ellipsis,
                                  softWrap: false,
                                ),
                              ))
                          .toList(),
                      search: DropdownSearchConfig<int>(
                        labelBuilder: (id) => widget.store
                                .measurementCategories
                                .firstWhere(
                                  (c) => c.id == id,
                                  orElse: () =>
                                      MeasurementCategoryEntry(id: 0, name: '?'),
                                )
                                .name,
                        title: 'Выберите категорию',
                        searchHintText: 'Поиск категории…',
                        labelTextStyle: const TextStyle(
                            fontSize: 13,
                            height: 1.2,
                            fontWeight: FontWeight.w600,
                          ),
                      ),
                      onChanged: (v) =>
                          setState(() => selectedCategoryId = v),
                      validator: (v) =>
                          v == null ? 'Выберите категорию' : null,
                      onAdd: _onAddCategory,
                      onEdit: _onEditCategory,
                    ),
                    const SizedBox(height: 16),
                    TextFormField(
                      controller: valueController,
                      decoration: const InputDecoration(
                        labelText: 'Значение (см/кг/%)',
                        errorMaxLines: 3,
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(
                              decimal: true),
                      validator: (value) {
                        final text = (value ?? '').trim();
                        if (text.isEmpty) {
                          return 'Введите значение';
                        }
                        final v = tryParseDecimal(text);
                        if (v == null || v <= 0) {
                          return 'Значение должно быть числом > 0';
                        }
                        return null;
                      },
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      controller: commentController,
                      decoration: const InputDecoration(
                        labelText: 'Комментарий (опционально)',
                        errorMaxLines: 3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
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