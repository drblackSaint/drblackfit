import '../../../data/measurement_category_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `measurement_categories` — категории измерений.
/// CSV: `id; name; target_value`.
class MeasurementCategorySheet
    extends SheetEntity<MeasurementCategoryEntry> {
  @override
  String get sectionName => 'measurement_categories';

  @override
  int get importOrder => 10;

  @override
  List<String> get headers => const ['id', 'name', 'target_value'];

  @override
  List<MeasurementCategoryEntry> getEntries(AppDataStore store) =>
      store.measurementCategories;

  @override
  List<String> toRow(
    MeasurementCategoryEntry entry,
    SheetResolveContext ctx,
  ) =>
      [
        csvFormatInt(entry.id),
        entry.name,
        csvFormatDouble(entry.targetValue),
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
    try {
      final target = csvParseDouble(row['target_value'], field: 'target_value');
      if (target != null && target < 0) {
        errors.add(ImportError.error(
          sectionName,
          'target_value: отрицательное значение',
          rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
    return errors;
  }

  @override
  MeasurementCategoryEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    return MeasurementCategoryEntry(
      id: csvParseInt(row['id'], field: 'id') ?? 0,
      name: row['name']?.trim() ?? '',
      targetValue: csvParseDouble(row['target_value'], field: 'target_value') ?? 0.0,
    );
  }
}