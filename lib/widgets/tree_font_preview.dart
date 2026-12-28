import 'package:material_ui/material_ui.dart';

import '../data/tree_font_sizes.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Мини-журнал, иллюстрирующий роли размеров шрифта в настройках.
///
/// Типографика строк совпадает с журналом тренировок (`WorkoutTable`):
/// базовые стили ролей берутся из [JournalTextStyles] — единого источника
/// для журнала и превью. Состав строк повторяет реальный журнал:
/// год → месяц → день → подпись дня → заголовок группы упражнений →
/// сводка группы → заголовок карточки (имя bold + ` — категория` обычным) →
/// данные карточки (жирный вес, inline 🏆).
///
/// Размеры берутся из [sizes], а **не** из темы: экран настроек правит
/// локальную копию, а тема ещё хранит сохранённые значения.
///
/// Все тексты без `maxLines` и с `softWrap: true`: при максимуме (32 px) и
/// системном `textScaler` макет переносится, а не обрезается.
class TreeFontPreview extends StatelessWidget {
  const TreeFontPreview({super.key, required this.sizes});

  final TreeFontSizes sizes;

  @override
  Widget build(BuildContext context) {
    final styles = JournalTextStyles(
      typo: AppTypography(sizes),
      textTheme: Theme.of(context).textTheme,
    );
    final colors = AppColors.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final muted = colorScheme.onSurface.withAlpha(140);

    Widget line(
      String text,
      TextStyle style, {
      required Key key,
      double indent = 0,
    }) {
      return Padding(
        padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
        child: Text(text, key: key, style: style, softWrap: true),
      );
    }

    Widget richLine(
      TextSpan span,
      TextStyle style, {
      required Key key,
      double indent = 0,
    }) {
      return Padding(
        padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
        child: Text.rich(span, style: style, key: key, softWrap: true),
      );
    }

    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            line(
              '2026',
              styles.yearTitle,
              key: const Key('fontPreviewYear'),
            ),
            line(
              'ЯНВАРЬ (3 дн.)',
              styles.monthTitle,
              key: const Key('fontPreviewMonth'),
              indent: 8,
            ),
            line(
              '15 января 2026, ср.',
              styles.dayTitle,
              key: const Key('fontPreviewDay'),
              indent: 16,
            ),
            richLine(
              TextSpan(
                children: [
                  TextSpan(
                    text: '✅ Выполнено 2 из 2',
                    style: TextStyle(color: colors.successText),
                  ),
                  TextSpan(
                    text: '  ·  Тоннаж: 1200 кг',
                    style: TextStyle(color: muted),
                  ),
                ],
              ),
              styles.daySubtitle,
              key: const Key('fontPreviewDaySubtitle'),
              indent: 16,
            ),
            line(
              'Жим штанги лёжа · 2 записи',
              styles.groupTitle,
              key: const Key('fontPreviewGroupTitle'),
              indent: 24,
            ),
            richLine(
              TextSpan(
                children: [
                  TextSpan(
                    text: '✅ Выполнено',
                    style: TextStyle(color: colors.successText),
                  ),
                  TextSpan(text: ' · 80 кг', style: TextStyle(color: muted)),
                ],
              ),
              styles.entryMeta,
              key: const Key('fontPreviewEntryMeta'),
              indent: 24,
            ),
            richLine(
              TextSpan(
                style: styles.cardTitle,
                children: [
                  TextSpan(
                    text: 'Жим штанги лёжа',
                    style: styles.cardTitleName,
                  ),
                  const TextSpan(text: ' — Грудь'),
                ],
              ),
              styles.cardTitle,
              key: const Key('fontPreviewEntryTitle'),
              indent: 24,
            ),
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 2, bottom: 2),
              child: RichText(
                key: const Key('fontPreviewEntryDetails'),
                textScaler: MediaQuery.textScalerOf(context),
                text: TextSpan(
                  style: styles.entryDetails,
                  children: [
                    const TextSpan(text: '3×10  |  '),
                    const TextSpan(
                      text: '80 кг',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const TextSpan(
                      text:
                          '  |  1ПМ: 100.00  |  5ПМ: 83.33  |  Тоннаж: 1200.0 кг',
                    ),
                    TextSpan(text: ' 🏆', style: styles.entryEmphasis),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
