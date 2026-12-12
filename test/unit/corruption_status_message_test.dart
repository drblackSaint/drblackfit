import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/dialogs/corruption_dialog.dart';

/// Текст статуса восстановления из карантина — склонения и составная
/// фраза. Сам баннер (`DialogStatusBanner`) рисуется внутри диалога:
/// `MessageNotifier` под маршрутом диалога не виден, поэтому результат
/// показывается строкой состояния.
void main() {
  group('recoverySuccessMessage', () {
    test('1 запись, без конфликтов', () {
      expect(
        recoverySuccessMessage(
          applied: 1,
          droppedConflicts: 0,
          backupPath: '/docs/workouts.pre-recovery-1.json',
        ),
        'Восстановлено 1 запись. '
        'Backup: /docs/workouts.pre-recovery-1.json',
      );
    });

    test('2 записи, без конфликтов', () {
      expect(
        recoverySuccessMessage(
          applied: 2,
          droppedConflicts: 0,
          backupPath: null,
        ),
        'Восстановлено 2 записи. Backup: —',
      );
    });

    test('без пути backup — прочерк', () {
      expect(
        recoverySuccessMessage(
          applied: 5,
          droppedConflicts: 0,
          backupPath: null,
        ),
        contains('Backup: —'),
      );
    });

    test('1 конфликт — «конфликт переназначен»', () {
      expect(
        recoverySuccessMessage(
          applied: 3,
          droppedConflicts: 1,
          backupPath: null,
        ),
        'Восстановлено 3 записи (1 конфликт переназначен). Backup: —',
      );
    });

    test('2 конфликта — «конфликта переназначены»', () {
      expect(
        recoverySuccessMessage(
          applied: 4,
          droppedConflicts: 2,
          backupPath: null,
        ),
        'Восстановлено 4 записи (2 конфликта переназначены). Backup: —',
      );
    });

    test('5 конфликтов — «конфликтов переназначены»', () {
      expect(
        recoverySuccessMessage(
          applied: 10,
          droppedConflicts: 5,
          backupPath: null,
        ),
        'Восстановлено 10 записей (5 конфликтов переназначены). '
        'Backup: —',
      );
    });

    test('11 записей / 21 запись, 21 конфликт', () {
      expect(
        recoverySuccessMessage(
          applied: 11,
          droppedConflicts: 0,
          backupPath: null,
        ),
        contains('Восстановлено 11 записей'),
      );
      expect(
        recoverySuccessMessage(
          applied: 21,
          droppedConflicts: 21,
          backupPath: null,
        ),
        contains('(21 конфликт переназначен)'),
      );
    });
  });
}
