import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';

/// Обучающая плашка в начале журнала тренировок.
///
/// Появляется при первом использовании (у профиля нет выполненных тренировок
/// и флаги подсказок не установлены). Скрывается автоматически, когда
/// пользователь попробует оба жеста, либо по нажатию крестика.
///
/// Виджет stateless — вся логика работы с состоянием вынесена наружу.
class WorkoutTipsBanner extends StatelessWidget {
  /// Вызывается при нажатии крестика. Родитель должен скрыть плашку.
  final VoidCallback onDismiss;

  const WorkoutTipsBanner({
    super.key,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
      decoration: BoxDecoration(
        color: colors.tipsBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colors.tipsBorder),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              Icons.info_outline,
              color: colors.tipsIconColor,
              size: 20,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Дважды коснитесь карточки, чтобы отметить тренировку '
              'выполненной. Долгое нажатие откроет меню действий.',
              style: TextStyle(
                fontSize: 12,
                color: colors.tipsText,
                height: 1.35,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: onDismiss,
            tooltip: 'Скрыть подсказку',
            color: colors.tipsCloseColor,
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}