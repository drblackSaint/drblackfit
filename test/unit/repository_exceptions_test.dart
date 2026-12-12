import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/repository_exceptions.dart';

/// `switch` по `RepositoryException` без `default` — проверка exhaustive.
String _kindOf(RepositoryException e) => switch (e) {
  RepositoryIoException() => 'io',
  RepositoryQuarantinedException() => 'quarantined',
  RepositoryNotReadyException() => 'not-ready',
  RepositorySerializationException() => 'serialization',
  RepositoryDeleteRefusedException() => 'delete-refused',
  PendingWriteExceptionBase() => 'pending',
  RepositoryUnexpectedException() => 'unexpected',
};

/// `switch` по `PendingWriteExceptionBase` даёт ровно два случая.
String _pendingKindOf(PendingWriteExceptionBase e) => switch (e) {
  PendingWriteException() => 'value',
  PendingWriteExceptionVoid() => 'void',
};

void main() {
  group('RepositoryException', () {
    test('RepositoryIoException carries fileName/operation/cause', () {
      final cause = Exception('disk full');
      final e = RepositoryIoException(
        fileName: 'workouts.json',
        operation: 'save',
        cause: cause,
      );

      expect(e.fileName, 'workouts.json');
      expect(e.operation, 'save');
      expect(e.cause, same(cause));
      expect(e, isA<RepositoryException>());
      expect(e.toString(), 'RepositoryIoException(workouts.json/save): $cause');
    });

    test('RepositoryQuarantinedException carries fileName', () {
      const e = RepositoryQuarantinedException(fileName: 'profiles.json');

      expect(e.fileName, 'profiles.json');
      expect(e, isA<RepositoryException>());
      expect(e.toString(), 'RepositoryQuarantinedException(profiles.json)');
    });

    test('RepositoryNotReadyException carries reason', () {
      const e = RepositoryNotReadyException(
        reason: 'активный профиль не выбран',
      );

      expect(e.reason, 'активный профиль не выбран');
      expect(e, isA<RepositoryException>());
      expect(
        e.toString(),
        'RepositoryNotReadyException(активный профиль не выбран)',
      );
    });

    test('RepositoryUnexpectedException carries cause and stackTrace', () {
      final cause = ArgumentError('bad');
      final st = StackTrace.current;
      final e = RepositoryUnexpectedException(cause: cause, stackTrace: st);

      expect(e.cause, same(cause));
      expect(e.stackTrace, same(st));
      expect(e, isA<RepositoryException>());
    });
  });

  group('PendingWriteException', () {
    test('PendingWriteException<int> carries result и наследует базу', () {
      const e = PendingWriteException<int>(
        result: 42,
        pendingBases: ['workouts.json'],
      );

      expect(e.result, 42);
      expect(e.pendingBases, ['workouts.json']);
      expect(e, isA<PendingWriteExceptionBase>());
      expect(e, isA<RepositoryException>());
      expect(
        e.toString(),
        'PendingWriteException(result: 42, pending: [workouts.json])',
      );
    });

    test('PendingWriteExceptionVoid наследует базу', () {
      const e = PendingWriteExceptionVoid(pendingBases: ['settings.json']);

      expect(e.pendingBases, ['settings.json']);
      expect(e, isA<PendingWriteExceptionBase>());
      expect(e, isA<RepositoryException>());
      expect(
        e.toString(),
        'PendingWriteExceptionVoid(pending: [settings.json])',
      );
    });

    test('B6 sanity: оба pending-типа — PendingWriteExceptionBase', () {
      const Object voidException = PendingWriteExceptionVoid(pendingBases: []);
      const Object intException = PendingWriteException<int>(
        result: 1,
        pendingBases: [],
      );

      expect(voidException is PendingWriteExceptionBase, isTrue);
      expect(intException is PendingWriteExceptionBase, isTrue);
    });
  });

  group('exhaustive switch', () {
    test('switch по RepositoryException без default компилируется', () {
      expect(
        _kindOf(
          const RepositoryIoException(fileName: 'a.json', operation: 'load'),
        ),
        'io',
      );
      expect(
        _kindOf(const RepositoryQuarantinedException(fileName: 'a.json')),
        'quarantined',
      );
      expect(
        _kindOf(const RepositoryNotReadyException(reason: 'r')),
        'not-ready',
      );
      expect(
        _kindOf(const PendingWriteException<int>(result: 0, pendingBases: [])),
        'pending',
      );
      expect(
        _kindOf(const PendingWriteExceptionVoid(pendingBases: [])),
        'pending',
      );
      expect(_kindOf(const RepositoryUnexpectedException()), 'unexpected');
    });

    test('switch по PendingWriteExceptionBase даёт два случая', () {
      expect(
        _pendingKindOf(
          const PendingWriteException<int>(result: 7, pendingBases: []),
        ),
        'value',
      );
      expect(
        _pendingKindOf(const PendingWriteExceptionVoid(pendingBases: [])),
        'void',
      );
    });
  });
}
