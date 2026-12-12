import 'package:material_ui/material_ui.dart';
import 'search_picker_sheet.dart';
export 'search_picker_sheet.dart' show DropdownSearchConfig, SearchPickerAction;
import '../utils/label_sort.dart';

/// Текст из `DropdownMenuItem.child`, если это `Text`. Иначе `null` —
/// такой элемент не сортируется (стабильный порядок).
String? _textOf<T>(DropdownMenuItem<T> item) {
  final child = item.child;
  return child is Text ? child.data : null;
}

/// Выпадающий список с двумя кнопками действий справа: «Добавить» и
/// «Редактировать».
///
/// Используется везде, где пользователь выбирает сущность из справочника
/// (упражнение, категория, тренировочный день и т.д.) и может сразу
/// создать или отредактировать её, не покидая текущий диалог.
///
/// Два режима:
/// - **[search] == null** — стандартный [DropdownButtonFormField] плюс
///   внешние кнопки «+»/«✎» справа (поведение до появления поиска).
/// - **[search] != null** — вместо dropdown'а рендерится
///   `InkWell + InputDecorator`. Тап открывает bottom sheet с поиском
///   ([showSearchPickerSheet]); кнопки «+»/«✎» переезжают в шапку
///   sheet'а. Внешних кнопок нет.
///
/// Валидация — через стандартный [validator] в обоих режимах. В
/// search-режиме обёрнуто в [FormField], чтобы участвовать в
/// `Form.validate()` и показывать `errorText` в `InputDecoration`.
///
/// [T] — тип значения (обычно `int` — id сущности).
/// [value] — текущее выбранное значение.
/// [items] — полный список пунктов. Может содержать
///   `DropdownMenuItem(value: null, ...)` для случая «Без категории»
///   (тогда используйте `T = int?`). В search-режиме null-пункты
///   отфильтровываются и в sheet не попадают.
/// [onAdd] — если задан, показывается кнопка «+». Родитель сам делает
///   `setState` после закрытия вложенного диалога.
/// [onEdit] — если задан, показывается кнопка «✎».
/// [editEnabled] — если `null`, кнопка «✎» активна только при `value != null`.
///   В search-режиме не используется (там `canEdit` вычисляется в sheet).
/// [helperText] — подпись под полем. Не используйте одновременно с
///   [validator] — при наличии ошибки Material покажет два текста.
/// [autovalidateMode] — по умолчанию `AutovalidateMode.onUserInteraction`.
/// [search] — конфигурация режима «поиск». См. [DropdownSearchConfig].
///
/// Внутри обоих режимов `key: ValueKey<T?>(value)` — при программной
/// смене [value] (например, после «+» → автовыбор нового элемента)
/// `FormFieldState` пересоздаётся и отображает новое значение.
class DropdownWithActions<T> extends StatelessWidget {
  final String label;
  final T? value;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;
  final Future<void> Function()? onAdd;
  final Future<void> Function()? onEdit;
  final bool? editEnabled;
  final String? helperText;
  final FormFieldValidator<T>? validator;
  final AutovalidateMode? autovalidateMode;
  final DropdownSearchConfig<T>? search;

  const DropdownWithActions({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.onAdd,
    this.onEdit,
    this.editEnabled,
    this.helperText,
    this.validator,
    this.autovalidateMode,
    this.search,
  });

  @override
  Widget build(BuildContext context) {
    return search != null
        ? _buildSearchField(context)
        : _buildDropdownField(context);
  }

  /// null-элементы («—», «Без категории») остаются сверху в исходном
  /// порядке; остальные сортируются по тексту `Text.data` с
  /// нормализацией `ё → е`. Элементы с `child != Text` не сортируются
  /// (стабильный порядок, fallback на случай будущих нетекстовых items).
  List<DropdownMenuItem<T>> _sortItems(List<DropdownMenuItem<T>> items) {
    final nullItems = <DropdownMenuItem<T>>[];
    final nonNullItems = <DropdownMenuItem<T>>[];
    for (final item in items) {
      if (item.value == null) {
        nullItems.add(item);
      } else {
        nonNullItems.add(item);
      }
    }
    nonNullItems.sort((a, b) {
      final ta = _textOf(a);
      final tb = _textOf(b);
      if (ta == null || tb == null) return 0;
      return compareByLabel(ta, tb);
    });
    return [...nullItems, ...nonNullItems];
  }

  Widget _buildDropdownField(BuildContext context) {
    final canEdit = (editEnabled ?? (value != null)) && onEdit != null;
    final sortedItems = _sortItems(items);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: DropdownButtonFormField<T>(
                key: ValueKey<T?>(value),
                decoration: InputDecoration(
                  labelText: label,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  errorMaxLines: 3,
                ),
                isExpanded: true,
                initialValue: value,
                items: sortedItems,
                onChanged: onChanged,
                validator: validator,
                autovalidateMode:
                    autovalidateMode ?? AutovalidateMode.onUserInteraction,
              ),
            ),
            if (onEdit != null) ...[
              const SizedBox(width: 2),
              _ActionButton(
                icon: Icons.edit,
                tooltip: 'Редактировать',
                onPressed: canEdit ? onEdit : null,
              ),
            ],
            if (onAdd != null) ...[
              const SizedBox(width: 2),
              _ActionButton(
                icon: Icons.add,
                tooltip: 'Добавить',
                onPressed: onAdd,
              ),
            ],
          ],
        ),
        if (helperText != null)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 4, right: 4),
            child: Text(
              helperText!,
              style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).hintColor,
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildSearchField(BuildContext context) {
    final displayText = _displayTextFor(value);
    final hintColor = Theme.of(context).hintColor;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        FormField<T>(
          key: ValueKey<T?>(value),
          initialValue: value,
          validator: validator,
          autovalidateMode:
              autovalidateMode ?? AutovalidateMode.onUserInteraction,
          builder: (field) {
            return InkWell(
              onTap: () => _openPicker(context),
              child: InputDecorator(
                decoration: InputDecoration(
                  labelText: label,
                  border: const OutlineInputBorder(),
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  errorText: field.errorText,
                  errorMaxLines: 3,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        displayText ?? '',
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: displayText == null
                            ? TextStyle(color: hintColor)
                            : null,
                      ),
                    ),
                    const Icon(Icons.arrow_drop_down),
                  ],
                ),
              ),
            );
          },
        ),
        if (helperText != null)
          Padding(
            padding: const EdgeInsets.only(left: 12, top: 4, right: 4),
            child: Text(
              helperText!,
              style: TextStyle(fontSize: 12, color: hintColor),
            ),
          ),
      ],
    );
  }

  /// Текст, который показывается в закрытом поле. Берём из `child`
  /// совпадающего `DropdownMenuItem`, если это `Text`. Fallback —
  /// `value.toString()` (не наш типичный случай, но не падаем).
  String? _displayTextFor(T? value) {
    if (value == null) return null;
    for (final item in items) {
      if (item.value == value) {
        final child = item.child;
        if (child is Text) return child.data;
      }
    }
    return value.toString();
  }

  Future<void> _openPicker(BuildContext context) async {
    final allItems = items
        .map((i) => i.value)
        .whereType<T>()
        .toList(growable: false);
    allItems.sort((a, b) => compareByLabel(
          search!.labelBuilder(a),
          search!.labelBuilder(b),
        ));
    final result = await showSearchPickerSheet<T>(
      context: context,
      title: search!.title,
      items: allItems,
      labelBuilder: search!.labelBuilder,
      subtitleBuilder: search!.subtitleBuilder,
      selected: value,
      // Пустые callbacks — маркер «кнопка разрешена». Реальную работу
      // делает caller ниже, после разбора [SearchPickerAction].
      onAdd: onAdd != null ? () {} : null,
      onEdit: onEdit != null ? () {} : null,
      hintText: search!.searchHintText ?? 'Поиск…',
      labelTextStyle: search!.labelTextStyle,
    );
    if (result == null) return;
    if (result is SearchPickerAction) {
      switch (result) {
        case SearchPickerAction.add:
          await onAdd?.call();
          break;
        case SearchPickerAction.edit:
          await onEdit?.call();
          break;
      }
      return;
    }
    if (result is T) {
      onChanged(result as T);
    }
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Future<void> Function()? onPressed;

  const _ActionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: SizedBox(
        width: 44,
        height: 48,
        child: IconButton(
          padding: EdgeInsets.zero,
          icon: Icon(icon, size: 20),
          tooltip: tooltip,
          onPressed: onPressed == null ? null : () => onPressed!(),
        ),
      ),
    );
  }
}