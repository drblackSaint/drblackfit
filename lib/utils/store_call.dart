import 'package:material_ui/material_ui.dart';

import '../data/repository_exceptions.dart';
import 'message_notifier.dart';

String describeRepositoryException(RepositoryException e) {
  return switch (e) {
    RepositoryIoException() =>
      'Проблема с диском (${e.fileName}). '
          'Попробуйте ещё раз или освободите место.',
    RepositoryQuarantinedException() =>
      'Файл ${e.fileName} повреждён. '
          'Разрешите карантин в диалоге восстановления.',
    RepositoryNotReadyException() =>
      'Профиль не загружен (${e.reason}). '
          'Перезапустите приложение или выберите профиль.',
    RepositorySerializationException() =>
      'Не удалось сохранить ${e.fileName}: в данных недопустимое число. '
          'Файл не изменён.',
    RepositoryDeleteRefusedException() => 'Удаление запрещено: ${e.reason}',
    PendingWriteExceptionBase() =>
      'Сохранено, но не в основной файл '
          '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
          'Разрешите карантин в диалоге восстановления.',
    RepositoryUnexpectedException() => 'Неожиданная ошибка: ${e.cause ?? e}',
  };
}

String describeStateError(StateError e) {
  final m = e.message.trim();
  return m.isEmpty ? 'Операция невозможна в текущем состоянии' : m;
}

/// Результат [safeStoreCall]: успех с значением либо ошибка.
///
/// `sealed` — чтобы вызывающий код не забывал обработать `Err`
/// (switch по `Ok` / `Err` исчерпывающий).
sealed class SafeResult<T> {
  const SafeResult();
}

/// Успешное выполнение store-операции.
///
/// Для `void`-операций и `PendingWriteExceptionVoid` значение — `null`.
final class Ok<T> extends SafeResult<T> {
  final T value;
  const Ok(this.value);
}

/// Store-операция завершилась ошибкой; пользователю уже показан SnackBar.
final class Err<T> extends SafeResult<T> {
  final RepositoryException error;
  const Err(this.error);
}

/// Выполняет mutating-вызов store и приводит любые ошибки к [SafeResult].
///
/// - `PendingWriteExceptionBase` — **не ошибка**: показывается оранжевый
///   warning, результат — `Ok` (для `PendingWriteException<T>` — с `result`,
///   для `-Void` и `T == void` — с `null`). `-Void` в non-void вызове —
///   misuse, возвращается `Err`.
/// - `RepositoryQuarantinedException` / `RepositoryNotReadyException` —
///   `Err` + сообщение «Нельзя выполнить: …».
/// - `RepositoryIoException` / прочие `RepositoryException` — `Err` +
///   «Не удалось `action`: …».
/// - `StateError` — `Err` + текст из [describeStateError].
/// - любое другое исключение — `Err(RepositoryUnexpectedException)`.
///
/// Все сообщения показываются только при `context.mounted`.
Future<SafeResult<T>> safeStoreCall<T>({
  required BuildContext context,
  required Future<T> Function() call,
  required String action,
}) async {
  try {
    return Ok(await call());
  } on PendingWriteExceptionBase catch (e) {
    if (context.mounted) {
      MessageNotifier.showWarning(
        'Сохранено, но не в основной файл '
        '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
        'Разрешите карантин в диалоге восстановления.',
        context,
      );
    }
    if (e is PendingWriteException<T>) return Ok(e.result);
    // `T == void` в Dart не парсится (`void` — не выражение), поэтому
    // проверяем имя типа: `null as T` валиден ровно для `T == void`.
    if (T.toString() == 'void') return Ok<T>(null as T);
    // Защита от misuse: PendingWriteExceptionVoid в non-void safeStoreCall —
    // не должно происходить; иначе — ошибка, а не молчаливый краш.
    return Err(RepositoryUnexpectedException(cause: e));
  } on RepositoryQuarantinedException catch (e) {
    if (context.mounted) {
      MessageNotifier.showError(
        'Нельзя выполнить: ${describeRepositoryException(e)}',
        context,
      );
    }
    return Err(e);
  } on RepositoryNotReadyException catch (e) {
    if (context.mounted) {
      MessageNotifier.showError(describeRepositoryException(e), context);
    }
    return Err(e);
  } on RepositoryIoException catch (e) {
    if (context.mounted) {
      MessageNotifier.showError(
        'Не удалось $action: ${describeRepositoryException(e)}',
        context,
      );
    }
    return Err(e);
  } on RepositoryException catch (e) {
    if (context.mounted) {
      MessageNotifier.showError(
        'Не удалось $action: ${describeRepositoryException(e)}',
        context,
      );
    }
    return Err(e);
  } on StateError catch (e) {
    if (context.mounted) {
      MessageNotifier.showError(
        'Нельзя выполнить: ${describeStateError(e)}',
        context,
      );
    }
    return Err(RepositoryUnexpectedException(cause: e));
  } catch (e, st) {
    if (context.mounted) {
      MessageNotifier.showError('Не удалось $action: $e', context);
    }
    return Err(RepositoryUnexpectedException(cause: e, stackTrace: st));
  }
}
