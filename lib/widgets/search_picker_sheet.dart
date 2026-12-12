import 'package:material_ui/material_ui.dart';

import '../theme/app_colors.dart';
import 'empty_state.dart';

/// Действие пользователя в sheet поиска, отличное от выбора элемента.
enum SearchPickerAction { add, edit }

/// Конфигурация режима «поиск» для [DropdownWithActions].
///
/// Если `search == null` — виджет работает как обычный
/// `DropdownButtonFormField`. Если задан — тап открывает bottom sheet
/// с поиском, а кнопки «+»/«✎» переезжают в шапку sheet'а.
class DropdownSearchConfig<T> {
  /// Как отрисовать элемент списка. Обязателен: sheet не знает про
  /// `DropdownMenuItem`, он работает с чистыми `T`.
  final String Function(T value) labelBuilder;

  /// Заголовок sheet'а. Обязателен: у каждого call site свой
  /// («Выберите упражнение», «Выберите категорию»).
  final String title;

  /// Placeholder у поля поиска внутри sheet'а. По умолчанию — «Поиск…».
  final String? searchHintText;

  /// Опциональная вторая строка у элемента списка. Для упражнений
  /// можно показать категорию, для измерений — единицу измерения и т.п.
  final String? Function(T value)? subtitleBuilder;

  /// Стиль заголовка элемента в списке sheet'а. Если `null` —
  /// [TextStyle(fontSize: 13, height: 1.2)] (текущий дефолт).
  /// Позволяет включить `fontWeight.w600` точечно на конкретном
  /// call site (например, для упражнений).
  final TextStyle? labelTextStyle;

  const DropdownSearchConfig({
    required this.labelBuilder,
    required this.title,
    this.searchHintText,
    this.subtitleBuilder,
    this.labelTextStyle,
  });
}

/// Открывает bottom sheet с поиском по списку элементов.
///
/// Возвращает:
/// - выбранный элемент типа [T] — пользователь тапнул по нему;
/// - [SearchPickerAction.add] — тапнул «+»;
/// - [SearchPickerAction.edit] — тапнул «✎»;
/// - `null` — «Отмена», тап вне sheet или swipe-down.
///
/// Матчинг: подстрока без учёта регистра, `ё → е`. `contains`, не
/// `startsWith` — иначе «гантели» не находит «Жим лёжа (гантели)».
///
/// [selected] подсвечивается цветом [AppColors.selectedBg]; при открытии
/// список проскроллен так, чтобы выбранный элемент был у верхней кромки
/// viewport'а (приблизительно, по оценке высоты `ListTile`).
Future<Object?> showSearchPickerSheet<T>({
  required BuildContext context,
  required String title,
  required List<T> items,
  required String Function(T value) labelBuilder,
  String? Function(T value)? subtitleBuilder,
  required T? selected,
  required VoidCallback? onAdd,
  required VoidCallback? onEdit,
  String hintText = 'Поиск…',
  TextStyle? labelTextStyle,
}) {
  return showModalBottomSheet<Object?>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _SearchPickerSheet<T>(
      title: title,
      items: items,
      labelBuilder: labelBuilder,
      subtitleBuilder: subtitleBuilder,
      selected: selected,
      onAdd: onAdd,
      onEdit: onEdit,
      hintText: hintText,
      labelTextStyle: labelTextStyle,
    ),
  );
}

class _SearchPickerSheet<T> extends StatefulWidget {
  final String title;
  final List<T> items;
  final String Function(T value) labelBuilder;
  final String? Function(T value)? subtitleBuilder;
  final T? selected;
  final VoidCallback? onAdd;
  final VoidCallback? onEdit;
  final String hintText;
  final TextStyle? labelTextStyle;

  const _SearchPickerSheet({
    required this.title,
    required this.items,
    required this.labelBuilder,
    required this.subtitleBuilder,
    required this.selected,
    required this.onAdd,
    required this.onEdit,
    required this.hintText,
    required this.labelTextStyle,
  });

  @override
  State<_SearchPickerSheet<T>> createState() => _SearchPickerSheetState<T>();
}

class _SearchPickerSheetState<T> extends State<_SearchPickerSheet<T>> {
  late final TextEditingController _searchController;
  late final ScrollController _scrollController;
  String _query = '';
  final GlobalKey _selectedItemKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _scrollController = ScrollController();
    _searchController = TextEditingController();
    // Точный скролл к выбранному элементу — после первого кадра, когда
    // `ListView` уже построил все children (включая выбранный) и у
    // `GlobalKey` появился `currentContext`. Оценка `itemExtent`
    // ненадёжна при переменных шрифтах/DPI, поэтому отказались.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  String _normalize(String s) => s.toLowerCase().replaceAll('ё', 'е');

  void _scrollToSelected() {
    if (!mounted) return;
    final ctx = _selectedItemKey.currentContext;
    if (ctx == null) return;
    // alignment: 0.0 — выбранный элемент у верхней кромки viewport'а.
    // duration: 0 — мгновенно, без анимации при открытии.
    Scrollable.ensureVisible(
      ctx,
      alignment: 0.0,
      duration: Duration.zero,
    );
  }

  List<T> get _filteredItems {
    if (_query.isEmpty) return widget.items;
    final q = _normalize(_query);
    return widget.items
        .where((item) => _normalize(widget.labelBuilder(item)).contains(q))
        .toList();
  }

  bool _isSelected(T item) {
    if (widget.selected == null) return false;
    return item == widget.selected;
  }

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final filtered = _filteredItems;
    final canEdit = widget.onEdit != null && widget.selected != null;
    final canAdd = widget.onAdd != null;

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: Column(
        children: [
          // Шапка: title + [+][✎]
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 8, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: Theme.of(context).textTheme.titleMedium,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  tooltip: 'Добавить',
                  icon: const Icon(Icons.add),
                  onPressed: canAdd
                      ? () =>
                          Navigator.pop(context, SearchPickerAction.add)
                      : null,
                ),
                IconButton(
                  tooltip: 'Редактировать',
                  icon: const Icon(Icons.edit),
                  onPressed: canEdit
                      ? () =>
                          Navigator.pop(context, SearchPickerAction.edit)
                      : null,
                ),
              ],
            ),
          ),
          // Поиск
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: widget.hintText,
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          // Список
          Expanded(
            child: filtered.isEmpty
                ? const EmptyState(
                    icon: Icons.search_off,
                    title: 'Ничего не найдено',
                    message: 'Попробуйте изменить запрос.',
                  )
                // SingleChildScrollView + Column: строит ВСЕ элементы
                // сразу, включая выбранный за пределами viewport. Нужно
                // для `Scrollable.ensureVisible` в `_scrollToSelected`:
                // у ленивого `ListView` выбранный элемент за пределами
                // viewport не построен, `_selectedItemKey.currentContext
                // == null`, `ensureVisible` — no-op.
                //
                // Trade-off: нет виртуализации. Для поиска по справочнику
                // (десятки–сотни элементов) это незначительно; для тысяч
                // — не тот сценарий.
                : SingleChildScrollView(
                    controller: _scrollController,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final item in filtered)
                          _buildItem(context, item, colors),
                      ],
                    ),
                  ),
          ),
          // Нижняя панель
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Отмена'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildItem(BuildContext context, T item, AppColors colors) {
    final isSelected = _isSelected(item);
    final subtitle = widget.subtitleBuilder?.call(item);
    return ListTile(
      key: isSelected ? _selectedItemKey : null,
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
      selected: isSelected,
      selectedTileColor: colors.selectedBg,
      title: Text(
        widget.labelBuilder(item),
        overflow: TextOverflow.ellipsis,
        style: widget.labelTextStyle ?? const TextStyle(fontSize: 13, height: 1.2),
      ),
      subtitle: subtitle != null
          ? Text(
              subtitle,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, height: 1.2),
            )
          : null,
      onTap: () => Navigator.pop(context, item),
    );
  }
}