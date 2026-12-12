import 'package:material_ui/material_ui.dart';

/// Диалог подтверждения восстановления из резервной копии.
///
/// Показывает имя архива, сводку текущих данных (активный профиль и
/// глобальные ресурсы), предупреждение о замене и о том, что перед
/// восстановлением будет создана авто-копия. Возвращает `true` —
/// «Восстановить», `false` — «Отмена» / тап вне / back.
Future<bool> showConfirmRestoreDialog({
  required BuildContext context,
  required String archiveName,
  required String currentProfileName,
  required int activeWorkoutsCount,
  required int activeMeasurementsCount,
  required int activeTrainingDaysCount,
  required int profilesCount,
  required int exercisesCount,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Восстановить из копии?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Файл:',
                style: TextStyle(fontWeight: FontWeight.w500)),
            Text(archiveName,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 12),
            const Text('Текущие данные будут заменены содержимым копии.'),
            const SizedBox(height: 12),
            Text('Профиль «$currentProfileName»:',
                style: Theme.of(dialogContext).textTheme.labelLarge),
            Text('• Тренировок: $activeWorkoutsCount'),
            Text('• Измерений: $activeMeasurementsCount'),
            Text('• Тренировочных дней: $activeTrainingDaysCount'),
            const SizedBox(height: 8),
            Text('Всего в приложении:',
                style: Theme.of(dialogContext).textTheme.labelLarge),
            Text('• Профилей: $profilesCount'),
            Text('• Упражнений: $exercisesCount'),
            const SizedBox(height: 12),
            const Text(
              'Перед восстановлением будет создана резервная копия '
              'текущих данных.',
              style: TextStyle(fontStyle: FontStyle.italic),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, false),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(dialogContext, true),
          style: TextButton.styleFrom(foregroundColor: Colors.red),
          child: const Text('Восстановить'),
        ),
      ],
    ),
  );
  return result ?? false;
}