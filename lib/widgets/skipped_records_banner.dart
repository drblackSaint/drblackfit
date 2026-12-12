// lib/widgets/skipped_records_banner.dart
import 'package:material_ui/material_ui.dart';
import '../theme/app_colors.dart';
import '../utils/pluralize.dart';

/// Баннер «часть записей не прочитана при загрузке» в журнале.
///
/// Появляется, если `AppDataStore.hasSkippedRecords` (у какого-то
/// `DataManager` `skippedCount > 0`). Файл при этом валиден и не
/// карантинится: часть записей не удалось разобрать, и первое же
/// сохранение затрёт их — поэтому баннер non-dismissible (крестика нет),
/// а тап открывает `showSkippedRecordsDialog` с путём снимка «до».
///
/// Живёт до `reloadAll()`/рестарта: `skippedCount` — счётчик последней
/// загрузки, внутри сессии не сбрасывается.
class SkippedRecordsBanner extends StatelessWidget {
  /// Сколько записей не прочитано (суммарно по файлам).
  final int count;

  /// Тап по баннеру — открывает `showSkippedRecordsDialog`.
  final VoidCallback onTap;

  const SkippedRecordsBanner({
    super.key,
    required this.count,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final n = count.abs();
    final noun = pluralRu(n, 'запись', 'записи', 'записей');
    // «1 запись не прочитана» / «2 записи не прочитаны» /
    // «5 записей не прочитано».
    final verb = pluralRu(n, 'не прочитана', 'не прочитаны', 'не прочитано');
    final pronoun = pluralRu(n, 'без неё', 'без них', 'без них');
    final text = count <= 0
        ? 'Часть записей не прочитана при запуске.'
        : '$n $noun $verb при запуске. '
            'При сохранении файл будет перезаписан $pronoun.';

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
                  Icons.report_gmailerrorred,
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
