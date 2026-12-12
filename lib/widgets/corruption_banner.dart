// lib/widgets/corruption_banner.dart
import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';

/// Баннер «есть повреждённые файлы» в журнале тренировок.
///
/// Появляется, если `store.corruptionCache` непуст: есть main- или
/// pending-карантин, pending без corrupt-файлов (иначе recovery-UI
/// недостижим — диалог открывается только из баннера) или «карантин без
/// копии» (`mainQuarantined`, файлы удалены). Не dismissible через
/// крестик — только через разрешение в диалоге (восстановление /
/// удаление / отказ). Иначе UX-ловушка: пользователь закрыл баннер и
/// больше не узнает о проблеме.
///
/// Виджет stateless — вся логика работы с состоянием вынесена наружу.
class CorruptionBanner extends StatelessWidget {
  /// Сколько файлов карантина всего (main + pending). `0` — либо
  /// pending без файлов, либо «карантин без копии» (fallback-текст).
  final int count;

  /// Есть ли несохранённые изменения (pending) у какого-либо base.
  /// Влияет только на текст при `count == 0`.
  final bool hasPending;

  /// Тап по баннеру — открывает `showCorruptionDialog` (PR 5.2).
  final VoidCallback onTap;

  const CorruptionBanner({
    super.key,
    required this.count,
    this.hasPending = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    // Три состояния текста:
    //  * count > 0 — файлы карантина (плюрализация «1 файл» / «N файлов»);
    //  * count == 0 && hasPending — несохранённые изменения после порчи;
    //  * count == 0 && !hasPending — «карантин без копии» / defensive
    //    fallback (вызывающий не должен показывать баннер при пустом
    //    кэше, но текст не должен падать).
    final String text;
    if (count > 0) {
      text = count == 1
          ? '1 файл повреждён. Нажмите, чтобы восстановить.'
          : '$count файлов повреждено. Нажмите, чтобы восстановить.';
    } else if (hasPending) {
      text = 'Есть несохранённые изменения (pending). '
          'Нажмите, чтобы разрешить.';
    } else {
      text = 'Есть повреждённые файлы';
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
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
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.warning_amber_rounded,
                  color: colors.warningText,
                  size: 20,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  text,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.warningText,
                    height: 1.35,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              Icon(
                Icons.chevron_right,
                color: colors.warningText,
                size: 20,
              ),
            ],
          ),
        ),
      ),
    );
  }
}