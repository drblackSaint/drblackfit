import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';

class MessageNotifier {
  static void showInfo(String message, BuildContext context) {
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  static void showWarning(String message, BuildContext context) {
    final colors = AppColors.of(context);
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: colors.warningText),
        ),
        duration: const Duration(seconds: 4),
        backgroundColor: colors.warningBg,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  static void showError(String message, BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: colorScheme.onErrorContainer),
        ),
        duration: const Duration(seconds: 4),
        backgroundColor: colorScheme.errorContainer,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}