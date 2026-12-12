import '../../../data/exercise_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `exercises` — упражнения.
/// CSV: `id; name; category_id; category`.
///
/// FK `category_id` участвует в матчинге/валидации; колонка `category`
/// (имя категории) — только для читаемости, на импорте игнорируется.
class ExerciseSheet extends SheetEntity<ExerciseEntry> {
  @override
  String get sectionName => 'exercises';

  @override
  int get importOrder => 20;

  @override
  List<String> get headers =>
      const ['id', 'name', 'category_id', 'category'];

  @override
  List<ExerciseEntry> getEntries(AppDataStore store) => store.exercises;

  @override
  List<String> toRow(ExerciseEntry entry, SheetResolveContext ctx) => [
        csvFormatInt(entry.id),
        entry.name,
        csvFormatInt(entry.categoryId),
        ctx.categoryNames[entry.categoryId] ?? '',
      ];

  @override
  List<ImportError> validateRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    final errors = <ImportError>[];
    try {
      final id = csvParseInt(row['id'], field: 'id');
      if (id != null && id < 0) {
        errors.add(ImportError.error(
          sectionName, 'id: отрицательное значение', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    final name = row['name']?.trim() ?? '';
    if (name.isEmpty) {
      errors.add(ImportError.error(
        sectionName, 'name: обязательное поле', rowNumber: rowNumber,
      ));
    }

    try {
      final categoryId =
          csvParseInt(row['category_id'], field: 'category_id') ?? 0;
      if (categoryId < 0) {
        errors.add(ImportError.error(
          sectionName, 'category_id: отрицательное значение',
          rowNumber: rowNumber,
        ));
      } else if (categoryId > 0 &&
          !ctx.dbCategoryIds.contains(categoryId) &&
          !ctx.fileCategoryIds.contains(categoryId)) {
        errors.add(ImportError.error(
          sectionName,
          'category_id=$categoryId не найдена (ни в БД, ни в файле)',
          rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
    return errors;
  }

  @override
  ExerciseEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    return ExerciseEntry(
      id: csvParseInt(row['id'], field: 'id') ?? 0,
      name: row['name']?.trim() ?? '',
      categoryId: csvParseInt(row['category_id'], field: 'category_id') ?? 0,
    );
  }
}