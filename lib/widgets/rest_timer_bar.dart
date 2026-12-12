import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';
import '../utils/rest_timer_controller.dart';

/// Плавающая плашка таймера отдыха.
///
/// Появляется, когда `controller.isActive == true`, и остаётся в
/// состоянии «Отдых закончен» после завершения, пока пользователь
/// не нажмёт «Ок». В остальных случаях — `SizedBox.shrink()`.
///
/// [onCenterTap] — тап по центру круга (обычно открывает диалог).
/// Если `null` — тап по центру игнорируется.
class RestTimerBar extends StatelessWidget {
  final RestTimerController controller;
  final VoidCallback? onCenterTap;

  const RestTimerBar({
    super.key,
    required this.controller,
    this.onCenterTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        if (!controller.isActive && !controller.justFinished) {
          return const SizedBox.shrink();
        }
        if (controller.justFinished) {
          return _buildFinished(context);
        }
        return _buildActive(context);
      },
    );
  }

  Widget _buildActive(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final remaining = controller.remaining;
    final isWarning = remaining.inSeconds <= 5;
    final color = isWarning ? colorScheme.error : colorScheme.primary;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withAlpha(230),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: colorScheme.shadow.withAlpha(40),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          GestureDetector(
            onTap: onCenterTap,
            child: SizedBox(
              width: 56,
              height: 56,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 56,
                    height: 56,
                    child: CircularProgressIndicator(
                      value: controller.progress,
                      strokeWidth: 4,
                      backgroundColor: colorScheme.surface,
                      valueColor: AlwaysStoppedAnimation<Color>(color),
                    ),
                  ),
                  Text(
                    _formatDuration(remaining),
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: color,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Отдых',
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurface,
              ),
            ),
          ),
          _pillButton(
            label: '+15',
            onPressed: () => controller.addTime(15),
          ),
          const SizedBox(width: 4),
          _pillButton(
            label: '−15',
            onPressed: () => controller.addTime(-15),
          ),
          const SizedBox(width: 4),
          IconButton(
            icon: const Icon(Icons.close),
            tooltip: 'Остановить',
            onPressed: controller.stop,
          ),
        ],
      ),
    );
  }

  Widget _buildFinished(BuildContext context) {
    final colors = AppColors.of(context);
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: colors.successBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.successBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle, color: colors.successText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Отдых закончен',
              style: TextStyle(
                color: colors.successText,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          FilledButton.tonal(
            onPressed: controller.acknowledgeFinish,
            child: const Text('Ок'),
          ),
        ],
      ),
    );
  }

  Widget _pillButton({
    required String label,
    required VoidCallback onPressed,
  }) {
    return SizedBox(
      width: 48,
      height: 48,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: EdgeInsets.zero,
          minimumSize: Size.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(label, style: const TextStyle(fontSize: 12)),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }
}