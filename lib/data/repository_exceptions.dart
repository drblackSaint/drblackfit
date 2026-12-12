/// Базовый тип для всех repository-исключений.
///
/// **Все наследники — в этом файле:** `sealed` в Dart разрешает
/// наследование только внутри одной библиотеки.
sealed class RepositoryException implements Exception {
  final Object? cause;
  final StackTrace? stackTrace;
  const RepositoryException({this.cause, this.stackTrace});
}

/// IO-ошибка записи/чтения. Только на реальный сбой ФС.
/// Отсутствие файла — норма, не бросается.
final class RepositoryIoException extends RepositoryException {
  final String fileName;
  final String operation; // 'save', 'load', 'save-pending'
  const RepositoryIoException({
    required this.fileName,
    required this.operation,
    super.cause,
    super.stackTrace,
  });
  @override
  String toString() => 'RepositoryIoException($fileName/$operation): $cause';
}

/// Файл в карантине — операция отклонена.
final class RepositoryQuarantinedException extends RepositoryException {
  final String fileName;
  const RepositoryQuarantinedException({required this.fileName});
  @override
  String toString() => 'RepositoryQuarantinedException($fileName)';
}

/// Store не готов к mutating-операциям (нет активного профиля).
///
/// Бросается `_ensureProfileAvailable` при `_currentProfileId <= 0`.
/// Семантически отличается от карантина: файлы в порядке, но
/// профиль ещё не выбран/не загружен.
final class RepositoryNotReadyException extends RepositoryException {
  final String reason;
  const RepositoryNotReadyException({required this.reason});
  @override
  String toString() => 'RepositoryNotReadyException($reason)';
}

/// Fallback для непредвиденных ошибок.
final class RepositoryUnexpectedException extends RepositoryException {
  const RepositoryUnexpectedException({super.cause, super.stackTrace});
}

/// Ошибка сериализации при сохранении: в данных недопустимое число
/// (`NaN`/`Infinity`/вне диапазона). Main не записан.
final class RepositorySerializationException extends RepositoryException {
  final String fileName;
  const RepositorySerializationException({
    required this.fileName,
    super.cause,
    super.stackTrace,
  });
  @override
  String toString() => 'RepositorySerializationException($fileName): $cause';
}

/// Удаление копии запрещено политикой сохранности данных
/// (последняя reference-копия или last leaf с pending).
final class RepositoryDeleteRefusedException extends RepositoryException {
  final String fileName;
  final String reason;
  const RepositoryDeleteRefusedException({
    required this.fileName,
    required this.reason,
    super.cause,
    super.stackTrace,
  });
  @override
  String toString() => 'RepositoryDeleteRefusedException($fileName): $reason';
}

/// Общий родитель для pending-исключений.
///
/// **Зачем:** `safeStoreCall<T>` и `GlobalErrorHandler` ловят базу,
/// а не generic-тип. Иначе `PendingWriteException<int>` из nested
/// `_mutate<int>` не совпадёт с `on PendingWriteException<void>`.
sealed class PendingWriteExceptionBase extends RepositoryException {
  final List<String> pendingBases;
  const PendingWriteExceptionBase({
    required this.pendingBases,
    super.cause,
    super.stackTrace,
  });
}

/// Запись успешна, но ушла в pending. **Не ошибка.**
final class PendingWriteException<T> extends PendingWriteExceptionBase {
  final T result;
  const PendingWriteException({
    required this.result,
    required super.pendingBases,
    super.cause,
    super.stackTrace,
  });
  @override
  String toString() =>
      'PendingWriteException(result: $result, pending: $pendingBases)';
}

/// Для методов, возвращающих `void` (Dart не позволяет
/// `PendingWriteException<void>(result: result)`).
final class PendingWriteExceptionVoid extends PendingWriteExceptionBase {
  const PendingWriteExceptionVoid({
    required super.pendingBases,
    super.cause,
    super.stackTrace,
  });
  @override
  String toString() => 'PendingWriteExceptionVoid(pending: $pendingBases)';
}
