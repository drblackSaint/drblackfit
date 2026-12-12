import 'package:material_ui/material_ui.dart';

import '../data/repository_exceptions.dart';
import 'store_call.dart';

/// Глобальный safety net для ошибок, не пойманных на UI-слое.
///
/// Подключается двумя путями (см. `main.dart`):
/// - `FlutterError.onError` — фреймворковые ошибки сборки/layout;
/// - `runZonedGuarded` — uncaught async-ошибки.
///
/// `PendingWriteExceptionBase` — **не ошибка**: запись успешна, но ушла
/// в pending-файл. Для него показывается оранжевый warning без префикса
/// «Ошибка: ». Все остальные ошибки — красный SnackBar с префиксом.
class GlobalErrorHandler {
  /// Ключ, который передаётся в `MaterialApp.scaffoldMessengerKey`.
  static final GlobalKey<ScaffoldMessengerState> messengerKey =
      GlobalKey<ScaffoldMessengerState>();

  /// Время последнего показа по тексту — дедупликация одинаковых сообщений.
  static final Map<String, DateTime> _lastShownAt = {};
  static const _dedupWindow = Duration(seconds: 2);
  static const _dedupCleanup = Duration(seconds: 20);

  /// Показывает ошибку пользователю.
  ///
  /// [stack] печатается в `debugPrint`, но не показывается в UI.
  static void showError(Object error, {StackTrace? stack}) {
    if (error is PendingWriteExceptionBase) {
      _showWarning(error);
      return;
    }
    _showSnackBar(
      _humanize(error),
      backgroundColor: const Color(0xFFB00020),
      prefix: 'Ошибка: ',
      stack: stack,
    );
  }

  /// Pending — не ошибка: оранжевый warning без префикса «Ошибка: ».
  static void _showWarning(PendingWriteExceptionBase e) {
    _showSnackBar(
      'Сохранено, но не в основной файл '
      '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
      'Разрешите карантин в диалоге восстановления.',
      backgroundColor: const Color(0xFFE65100),
      prefix: '',
      stack: null,
    );
  }

  static void _showSnackBar(
    String text, {
    required Color backgroundColor,
    required String prefix,
    StackTrace? stack,
  }) {
    final key = text;
    final now = DateTime.now();
    final last = _lastShownAt[key];
    if (last != null && now.difference(last) < _dedupWindow) return;
    _lastShownAt[key] = now;
    _lastShownAt.removeWhere((_, t) => now.difference(t) > _dedupCleanup);

    final messenger = messengerKey.currentState;
    if (messenger == null) {
      debugPrint('GlobalErrorHandler (no messenger): $text\n$stack');
      return;
    }
    if (stack != null) debugPrint('GlobalErrorHandler: $text\n$stack');
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        content: Text('$prefix$text'),
        duration: const Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
        backgroundColor: backgroundColor,
      ),
    );
  }

  static String _humanize(Object e) {
    if (e is RepositoryException) return describeRepositoryException(e);
    if (e is StateError) return describeStateError(e);
    return e.toString();
  }

  @visibleForTesting
  static void resetForTesting() {
    _lastShownAt.clear();
  }
}
