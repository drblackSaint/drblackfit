import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/utils/store_call.dart';

void main() {
  group('describeRepositoryException покрывает 6 типов', () {
    test('RepositoryIoException', () {
      const e = RepositoryIoException(
        fileName: 'profile.json',
        operation: 'save',
      );

      expect(
        describeRepositoryException(e),
        'Проблема с диском (profile.json). '
        'Попробуйте ещё раз или освободите место.',
      );
    });

    test('RepositoryQuarantinedException', () {
      const e = RepositoryQuarantinedException(fileName: 'profiles.json');

      expect(
        describeRepositoryException(e),
        'Файл profiles.json повреждён. '
        'Разрешите карантин в диалоге восстановления.',
      );
    });

    test('RepositoryNotReadyException', () {
      const e = RepositoryNotReadyException(
        reason: 'активный профиль не выбран',
      );

      expect(
        describeRepositoryException(e),
        'Профиль не загружен (активный профиль не выбран). '
        'Перезапустите приложение или выберите профиль.',
      );
    });

    test('PendingWriteException<T>', () {
      const e = PendingWriteException<int>(
        result: 1,
        pendingBases: ['workouts.json', 'settings.json'],
      );

      expect(
        describeRepositoryException(e),
        'Сохранено, но не в основной файл '
        '(обнаружено повреждение: workouts.json, settings.json). '
        'Разрешите карантин в диалоге восстановления.',
      );
    });

    test('PendingWriteExceptionVoid', () {
      const e = PendingWriteExceptionVoid(pendingBases: ['workouts.json']);

      expect(
        describeRepositoryException(e),
        'Сохранено, но не в основной файл '
        '(обнаружено повреждение: workouts.json). '
        'Разрешите карантин в диалоге восстановления.',
      );
    });

    test('RepositoryUnexpectedException', () {
      final withCause = RepositoryUnexpectedException(cause: 'boom');

      expect(
        describeRepositoryException(withCause),
        'Неожиданная ошибка: boom',
      );

      final withoutCause = const RepositoryUnexpectedException();

      expect(
        describeRepositoryException(withoutCause),
        'Неожиданная ошибка: $withoutCause',
      );
    });
  });

  group('describeStateError', () {
    test('с message', () {
      expect(
        describeStateError(StateError('Нет активного профиля')),
        'Нет активного профиля',
      );
    });

    test('без message — фолбэк', () {
      expect(
        describeStateError(StateError('')),
        'Операция невозможна в текущем состоянии',
      );
    });

    test('message из пробелов — фолбэк после trim', () {
      expect(
        describeStateError(StateError('   ')),
        'Операция невозможна в текущем состоянии',
      );
    });

    test('message с окружающими пробелами — trim', () {
      expect(describeStateError(StateError('  Нельзя  ')), 'Нельзя');
    });
  });
}
