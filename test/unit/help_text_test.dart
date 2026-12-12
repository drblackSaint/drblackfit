import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/help_text.dart';

void main() {
  test('appHelpText содержит все 12 разделов', () {
    final lines = appHelpText.split('\n');
    expect(lines.length, greaterThan(0), reason: 'текст не пустой');

    // Проверяем нумерацию разделов (сплошная от 1 до 12).
    // Маркер ищется в полном тексте: разделитель и заголовок лежат
    // на соседних строках, поэтому contains по lines.split('\n') не работает.
    for (var i = 1; i <= 12; i++) {
      expect(
        appHelpText.contains('═══════════════════\n  $i. '),
        true,
        reason: 'раздел $i отсутствует',
      );
    }

    // Проверяем заголовки разделов (актуальная нумерация справки)
    expect(appHelpText.contains('1. Профили'), isTrue);
    expect(appHelpText.contains('2. Журнал тренировок'), isTrue);
    expect(appHelpText.contains('3. Таймер отдыха'), isTrue);
    expect(appHelpText.contains('4. Упражнения'), isTrue);
    expect(appHelpText.contains('5. Тренировочные дни'), isTrue);
    expect(appHelpText.contains('6. Прогресс упражнений'), isTrue);
    expect(appHelpText.contains('7. Измерения'), isTrue);
    expect(appHelpText.contains('8. Настройки'), isTrue);
    expect(
      appHelpText.contains('9. Резервное копирование и восстановление'),
      isTrue,
    );
    expect(appHelpText.contains('10. Экспорт и импорт данных'), isTrue);
    expect(appHelpText.contains('11. Термины'), isTrue);
    expect(appHelpText.contains('12. Обратная связь'), isTrue);
  });

  test('раздел 1 (Профили) описывает переключение и управление', () {
    expect(
      appHelpText.contains('Как переключиться'),
      isTrue,
      reason: 'должен быть раздел про переключение профилей',
    );
    expect(appHelpText.contains('Добавить / изменить / удалить'), isTrue);
  });

  test('раздел 2 (Журнал) описывает действия с записями', () {
    expect(
      appHelpText.contains('Действия с записью'),
      isTrue,
      reason: 'должен быть раздел про действия с записями',
    );
    expect(appHelpText.contains('Тап — выделить'), isTrue);
    expect(appHelpText.contains('Двойной тап — отметить выполнение'), isTrue);
    expect(appHelpText.contains('Долгий тап — меню'), isTrue);
  });

  test('раздел 3 (Кнопки) описывает кнопки внизу', () {
    expect(
      appHelpText.contains('Кнопки внизу'),
      isTrue,
      reason: 'должен быть раздел про кнопки',
    );
    expect(appHelpText.contains('«Добавить»'), isTrue);
    expect(appHelpText.contains('«Повторить»'), isTrue);
    expect(appHelpText.contains('«Изменить»'), isTrue);
    expect(appHelpText.contains('«Перенести»'), isTrue);
    expect(appHelpText.contains('«Новый день»'), isTrue);
    expect(appHelpText.contains('«Удалить»'), isTrue);
  });

  test('раздел 12 (Обратная связь) содержит email', () {
    expect(
      appHelpText.contains('drblack@mail.ru'),
      isTrue,
      reason: 'должен быть email для обратной связи',
    );
  });

  test('текст не содержит заглушек типа TODO или FIXME', () {
    expect(appHelpText.contains('TODO'), isFalse);
    expect(appHelpText.contains('FIXME'), isFalse);
    expect(appHelpText.contains('XXX'), isFalse);
  });
}
