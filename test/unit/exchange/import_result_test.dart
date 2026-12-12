import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/import_result.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  group('ImportResult.success', () {
    test('outcome=success, counts, warnings', () {
      final r = ImportResult.success(
        added: 5,
        updated: 3,
        deleted: 1,
        warnings: [ImportError.warning('x', 'w')],
      );
      expect(r.outcome, ImportOutcome.success);
      expect(r.added, 5);
      expect(r.updated, 3);
      expect(r.deleted, 1);
      expect(r.warnings, hasLength(1));
      expect(r.errors, isEmpty);
      expect(r.isSuccess, isTrue);
      expect(r.hasErrors, isFalse);
      expect(r.backupPath, isNull);
    });
  });

  group('ImportResult.failed', () {
    test('errors + warnings, counts = 0', () {
      final r = ImportResult.failed(
        [
          ImportError.error('x', 'e1'),
          ImportError.error('y', 'e2'),
        ],
        warnings: [ImportError.warning('x', 'w')],
      );
      expect(r.outcome, ImportOutcome.failed);
      expect(r.errors, hasLength(2));
      expect(r.warnings, hasLength(1));
      expect(r.added, 0);
      expect(r.isSuccess, isFalse);
      expect(r.hasErrors, isTrue);
    });
  });

  group('ImportResult.backupFailed', () {
    test('errors содержит один ImportError про backup', () {
      final r = ImportResult.backupFailed('no space');
      expect(r.outcome, ImportOutcome.backupFailed);
      expect(r.errors, hasLength(1));
      expect(r.errors.first.sectionName, 'backup');
      expect(r.errors.first.message, 'no space');
    });
  });

  group('ImportResult.applyFailedRolledBack', () {
    test('backupPath + exception', () {
      final r = ImportResult.applyFailedRolledBack(
        backupPath: '/path/to/backup.zip',
        exception: StateError('boom'),
      );
      expect(r.outcome, ImportOutcome.applyFailedRolledBack);
      expect(r.backupPath, '/path/to/backup.zip');
      expect(r.exception, isA<StateError>());
      expect(r.isSuccess, isFalse);
    });
  });

  group('ImportResult.applyFailedRollbackFailed', () {
    test('backupPath + exception', () {
      final r = ImportResult.applyFailedRollbackFailed(
        backupPath: '/path/to/backup.zip',
        exception: StateError('boom'),
      );
      expect(r.outcome, ImportOutcome.applyFailedRollbackFailed);
      expect(r.backupPath, '/path/to/backup.zip');
      expect(r.exception, isA<StateError>());
    });
  });

  test('toString содержит outcome и счётчики', () {
    final r = ImportResult.success(added: 1, updated: 2, deleted: 3);
    expect(r.toString(), contains('success'));
    expect(r.toString(), contains('+1'));
    expect(r.toString(), contains('~2'));
    expect(r.toString(), contains('-3'));
  });
}