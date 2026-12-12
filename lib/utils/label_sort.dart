/// Сравнение строк для сортировки «по названию» в UI.
///
/// Особенности:
/// - case-insensitive: `A` и `a` считаются равными;
/// - `ё → е`: иначе «Ёлка» (U+0451) встала бы после «Яблоко» (U+044F)
///   в Unicode-порядке.
///
/// Возвращает `< 0`, `0` или `> 0` — как `String.compareTo`.
int compareByLabel(String a, String b) {
  final na = a.toLowerCase().replaceAll('ё', 'е');
  final nb = b.toLowerCase().replaceAll('ё', 'е');
  return na.compareTo(nb);
}

/// Сортирует копию `input` по [compareByLabel]. Исходный не меняется.
List<String> sortedByLabel(Iterable<String> input) =>
    List<String>.from(input)..sort(compareByLabel);