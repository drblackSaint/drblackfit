import 'package:material_ui/material_ui.dart';

import '../data/tree_font_sizes.dart';
import '../theme/app_typography.dart';

/// Мини-дерево, иллюстрирующее роли размеров шрифта в настройках.
///
/// Это **не** копия журнала 1:1, а макет уровней: год → месяц → день →
/// подпись дня → карточка → данные. Строки `entryMeta`/`entryEmphasis`
/// показаны как иллюстрация ролей (в журнале меты нет, а акцент — только
/// 🏆). Данные реальные (`'Жим штанги лёжа'` — дефолтное упражнение),
/// чтобы макет не учил несуществующим записям.
///
/// Размеры берутся из [sizes], а **не** из темы: экран настроек правит
/// локальную копию, а тема ещё хранит сохранённые значения. Геттеры
/// [AppTypography] — `double`, поэтому их можно передавать в
/// `TextStyle.fontSize` напрямую (int-геттеры `TreeFontSizes` — нельзя).
///
/// Все тексты без `maxLines` и с `softWrap: true`: при максимуме
/// (32 px) и системном `textScaler` макет переносится, а не обрезается.
class TreeFontPreview extends StatelessWidget {
  const TreeFontPreview({super.key, required this.sizes});

  final TreeFontSizes sizes;

  @override
  Widget build(BuildContext context) {
    final typo = AppTypography(sizes);
    final muted = Theme.of(context).colorScheme.onSurface.withAlpha(150);

    Widget line(
      String text,
      TextStyle style, {
      required Key key,
      double indent = 0,
    }) {
      return Padding(
        padding: EdgeInsets.only(left: indent, top: 2, bottom: 2),
        child: Text(
          text,
          key: key,
          style: style,
          softWrap: true,
        ),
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
              TextStyle(fontSize: typo.year, fontWeight: FontWeight.bold),
              key: const Key('fontPreviewYear'),
            ),
            line(
              'ЯНВАРЬ (3 дн.)',
              TextStyle(fontSize: typo.month, fontWeight: FontWeight.w600),
              key: const Key('fontPreviewMonth'),
              indent: 8,
            ),
            line(
              '15 января 2026, ср.',
              TextStyle(fontSize: typo.day, fontWeight: FontWeight.w500),
              key: const Key('fontPreviewDay'),
              indent: 16,
            ),
            line(
              '✅ Выполнено · Тоннаж: 1200 кг',
              TextStyle(fontSize: typo.daySubtitle),
              key: const Key('fontPreviewDaySubtitle'),
              indent: 16,
            ),
            line(
              'Жим штанги лёжа',
              TextStyle(fontSize: typo.entryTitle),
              key: const Key('fontPreviewEntryTitle'),
              indent: 24,
            ),
            line(
              '3×10 | 80 кг | 1ПМ 100.0',
              TextStyle(fontSize: typo.entryDetails),
              key: const Key('fontPreviewEntryDetails'),
              indent: 32,
            ),
            line(
              'Категория: Грудь',
              TextStyle(fontSize: typo.entryMeta, color: muted),
              key: const Key('fontPreviewEntryMeta'),
              indent: 32,
            ),
            line(
              '🏆 Рекорд тонажа',
              TextStyle(fontSize: typo.entryEmphasis),
              key: const Key('fontPreviewEntryEmphasis'),
              indent: 32,
            ),
          ],
        ),
      ),
    );
  }
}
