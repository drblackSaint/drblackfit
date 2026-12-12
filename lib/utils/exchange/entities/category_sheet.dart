import '../../../data/category_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `categories` — категории упражнений.
/// CSV: `id; name; cardio`.
class CategorySheet extends SheetEntity<CategoryEntry> {
  @override
  String get sectionName => 'categories';

  @override
  int get importOrder => 10;

  @override
  List<String> get headers => const ['id', 'name', 'cardio'];

  @override
  List<CategoryEntry> getEntries(AppDataStore store) => store.categories;

  @override
  List<String> toRow(CategoryEntry entry, SheetResolveContext ctx) => [
        csvFormatInt(entry.id),
        entry.name,
        csvFormatBool(entry.cardio == 1),
      ];

  @override
  List<ImportError> validateRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    final errors = <ImportError>[];
    final id = _tryParseInt(row['id'], 'id', rowNumber, errors);
    if (id != null && id < 0) {
      errors.add(ImportError.error(
        sectionName, 'id: отрицательное значение', rowNumber: rowNumber,
      ));
    }
    final name = row['name']?.trim() ?? '';
    if (name.isEmpty) {
      errors.add(ImportError.error(
        sectionName, 'name: обязательное поле', rowNumber: rowNumber,
      ));
    }
    // cardio опционален: пустая ячейка = false.
    try {
      csvParseBool(row['cardio'], field: 'cardio');
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
    return errors;
  }

  @override
  CategoryEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    return CategoryEntry(
      id: csvParseInt(row['id'], field: 'id') ?? 0,
      name: row['name']?.trim() ?? '',
      cardio: (csvParseBool(row['cardio'], field: 'cardio') ?? false) ? 1 : 0,
    );
  }

  int? _tryParseInt(
    String? raw,
    String field,
    int rowNumber,
    List<ImportError> errors,
  ) {
    try {
      return csvParseInt(raw, field: field);
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
      return null;
    }
  }
}