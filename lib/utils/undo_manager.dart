import 'dart:async';
import 'package:material_ui/material_ui.dart';

import 'message_notifier.dart';
import 'undo_action.dart';

/// Централизованный показ SnackBar с кнопкой «Отменить».
///
/// В отличие от [MessageNotifier.showInfo] / [showError], undo-снэкбар
/// живёт 5 секунд (а не 2/4) — чтобы пользователь успел среагировать.
///
/// При нажатии «Отменить» вызывает [UndoableAction.execute], затем
/// показывает короткое подтверждение «Восстановлено» либо ошибку.
///
/// Отдельный fallback-[Timer] на [duration] скрывает SnackBar
/// принудительно, если встроенный механизм не сработал (известное
/// поведение Flutter: SnackBar с `action` не закрывается по
/// `duration`, когда включён `accessibleNavigation`). Таймер
/// отменяется при закрытии SnackBar любым способом
/// (нажатие кнопки, свайп, `clearSnackBars`), чтобы не оставлять
/// висящих таймеров (важно для widget-тестов и для продакшна).
class UndoManager {
  UndoManager._();

  static const Duration duration = Duration(seconds: 5);
  static const String undoLabel = 'Отменить';
  static const String successMessage = 'Восстановлено';
  static const String errorPrefix = 'Не удалось восстановить';

  static void show({
    required BuildContext context,
    required UndoableAction action,
  }) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();

    var dismissed = false;
    var closed = false;
    Timer? fallbackTimer;

    final controller = messenger.showSnackBar(
      SnackBar(
        content: Text(action.message),
        duration: duration,
        behavior: SnackBarBehavior.floating,
        action: SnackBarAction(
          label: undoLabel,
          onPressed: () async {
            dismissed = true;
            fallbackTimer?.cancel();
            try {
              await action.execute();
              if (context.mounted) {
                MessageNotifier.showInfo(successMessage, context);
              }
            } catch (e) {
              if (context.mounted) {
                MessageNotifier.showError('$errorPrefix: $e', context);
              }
            }
          },
        ),
      ),
    );

    controller.closed.then((_) {
      closed = true;
      fallbackTimer?.cancel();
    });

    fallbackTimer = Timer(duration, () {
      if (!dismissed && !closed && messenger.mounted) {
        messenger.hideCurrentSnackBar(reason: SnackBarClosedReason.timeout);
      }
    });
  }
}