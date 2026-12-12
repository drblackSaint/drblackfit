import 'package:material_ui/material_ui.dart';

/// Обобщённый диалог подтверждения (возвращает `bool`).
///
/// Имя историческое: диалог используется не только для удаления, но и
/// для других необратимых/деструктивных действий (например, переноса
/// даты в журнале). Поэтому цвет подтверждающей кнопки настраивается
/// через [confirmColor] (по умолчанию — красный, как было у удаления).
///
/// Возвращает `true`, если пользователь нажал подтверждающую кнопку,
/// `false` — если «Отмена», закрыл диалог жестом или тапом вне окна.
///
/// Заменяет ~100 строк дублирования в таблицах и экранах: одинаковый
/// AlertDialog с красной кнопкой удаления повторялся в 6 местах.
///
/// Пример:
/// ```dart
/// if (!await showConfirmDeleteDialog(
///   context: context,
///   title: 'Удалить упражнение?',
///   content: 'Упражнение будет удалено из справочника.',
/// )) return;
/// ```
Future<bool> showConfirmDeleteDialog({
  required BuildContext context,
  required String title,

  /// Текст превью (для простых диалогов). Опционален, если задан
  /// [contentWidget] — используется он. Хотя бы один из двух
  /// (`content` / `contentWidget`) должен быть задан (assert).
  String? content,

  /// Превью-виджет (для списков удаляемых: заголовок + строки + хвост).
  /// Оборачивается в `ConstrainedBox + SingleChildScrollView` —
  /// длинные списки не overflow'ят.
  Widget? contentWidget,

  String confirmLabel = 'Удалить',
  String cancelLabel = 'Отмена',

  /// Цвет подтверждающей кнопки. `null` — красный (поведение удаления
  /// не меняется). Для не-удаляющих действий (перенос даты) передаётся
  /// `colorScheme.primary`: красный там семантически неверен.
  Color? confirmColor,

  /// Стабильный ключ подтверждающей кнопки — для тестов, где в дереве
  /// уже есть кнопка с тем же текстом (например, «Перенести» в тулбаре
  /// журнала и «Перенести» в диалоге: `find.text` даст two elements).
  Key? confirmKey,
}) async {
  assert(
    content != null || contentWidget != null,
    'showConfirmDeleteDialog: либо content, либо contentWidget',
  );
  final child = contentWidget ?? Text(content!);
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(title),
      content: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(dialogContext).size.height * 0.6,
        ),
        child: SingleChildScrollView(child: child),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: Text(cancelLabel),
        ),
        TextButton(
          key: confirmKey,
          onPressed: () => Navigator.pop(dialogContext, true),
          style: TextButton.styleFrom(
            foregroundColor: confirmColor ?? Colors.red,
          ),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return result ?? false;
}