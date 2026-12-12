import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';

/// Non-dismissible предупреждение: системные уведомления для приложения
/// отключены, поэтому сигнал таймера отдыха не придёт, когда приложение
/// свёрнуто или экран заблокирован.
///
/// Показывается только на Android/iOS — на Windows/web permission-модели
/// нет (условие выставляет main.dart через
/// RestTimerController.setNotificationsAllowed).
///
/// Ссылки в системные настройки сознательно нет: для неё нужна
/// отдельная зависимость (app_settings / permission_handler),
/// а её добавление без запроса запрещено.
class NotificationsBanner extends StatelessWidget {
  const NotificationsBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Material(
      color: Colors.transparent,
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        decoration: BoxDecoration(
          color: colors.warningBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: colors.warningText),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              Icons.notifications_off_outlined,
              size: 20,
              color: colors.warningText,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Уведомления для DrBlackFit отключены: сигнал таймера отдыха '
                'не придёт, если приложение свёрнуто. Разрешите уведомления '
                'в настройках системы.',
                style: TextStyle(
                  fontSize: 12,
                  height: 1.35,
                  fontWeight: FontWeight.w500,
                  color: colors.warningText,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
