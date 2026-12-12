/// Первый элемент, удовлетворяющий [test], либо `null`.
///
/// Замена `Iterable.firstWhere` там, где «элемента нет» — штатная
/// ситуация: выбор пережил удаление записи, каскад, restore/import или
/// смену профиля. `firstWhere` в этом случае бросает `StateError`,
/// который в обработчике кнопки всплывает как красное сообщение
/// `GlobalErrorHandler` и ломает состояние экрана.
///
/// Единственный разрешённый способ поиска «может не найти» в UI:
/// в `lib/widgets/**` вызов `.firstWhere(` запрещён guard-тестом
/// (`test/unit/widgets_first_where_guard_test.dart`).
///
/// Своя реализация, а не `package:collection`: зависимости нет в
/// `pubspec.yaml`, а импорт транзитивного пакета нарушил бы
/// `depend_on_referenced_packages`. Шесть строк дешевле лишней
/// supply-chain-зависимости.
///
/// Если `package:collection` когда-нибудь появится напрямую, конфликт
/// имени решается `show`/`hide` на импорте.
T? firstWhereOrNull<T>(Iterable<T> items, bool Function(T item) test) {
  for (final item in items) {
    if (test(item)) return item;
  }
  return null;
}
