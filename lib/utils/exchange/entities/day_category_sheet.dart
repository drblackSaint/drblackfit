import '../../../data/day_category_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `day_categories` — категории тренировочных дней.
/// CSV: `id; name`.
class DayCategorySheet extends SheetEntity<DayCategoryEntry> {
  @override
  String get sectionName => 'day_categories';

  @override
  int get importOrder => 10;

  @override
  List<String> get headers => const ['id', 'name'];

  @override
  List<DayCategoryEntry> getEntries(AppDataStore store) => store.dayCategories;

  @override
  List<String> toRow(DayCategoryEntry entry, SheetResolveContext ctx) => [
        csvFormatInt(entry.id),
        entry.name,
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
    // name опционален по модели (`asStringOr(..., '')`), пусто — валидно.
    return errors;
  }

  @override
  DayCategoryEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    return DayCategoryEntry(
      id: csvParseInt(row['id'], field: 'id') ?? 0,
      name: row['name']?.trim() ?? '',
    );
  }
}