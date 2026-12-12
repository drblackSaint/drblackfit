import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Guard-тест правила: в `lib/widgets/**` поиск по списку — только
/// `firstWhereOrNull` (или `Map`-индекс); `.firstWhere(` запрещён.
///
/// Причина: `firstWhere` бросает `StateError`, если выбранная запись
/// исчезла (удаление из соседнего экрана, каскад, restore/import, смена
/// профиля). В обработчике кнопки это красное сообщение
/// `GlobalErrorHandler` вместо действия.
///
/// Тест намеренно простой (регексп по строкам, без парсинга AST):
/// fail-closed, ловит и перенос параметров на следующую строку. Не ловит
/// разрыв имени и `(` — осознанный компромисс, см. план
/// `plans/needImpl/id-lookup-and-selection-safety.md § 6`.
void main() {
  test('в lib/widgets нет firstWhere без orElse', () {
    // Запуск из корня пакета: Flutter запускает тесты с cwd = корень.
    final dir = Directory('lib/widgets');
    expect(dir.existsSync(), isTrue,
        reason: 'тест запускается из корня пакета');

    final files = dir
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .toList();
    expect(files.length, greaterThan(20), reason: 'sanity: файлы найдены');

    final offenders = <String>[];
    for (final f in files) {
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (RegExp(r'\.firstWhere\(').hasMatch(lines[i])) {
          offenders.add('${f.path}:${i + 1}');
        }
      }
    }
    expect(offenders, isEmpty,
        reason: 'В lib/widgets используйте firstWhereOrNull '
            '(lib/utils/iterable_lookup.dart): firstWhere бросает '
            'StateError, если выбранная запись исчезла');

    // Self-check детектора: тест обязан ловить нарушителя и не ловить
    // хелпер (иначе «зелёный» тест ничего не доказывает).
    expect(RegExp(r'\.firstWhere\(').hasMatch('x.firstWhere((e) => true)'),
        isTrue);
    expect(
        RegExp(r'\.firstWhere\(')
            .hasMatch('firstWhereOrNull(x, (e) => true)'),
        isFalse);
  });
}
