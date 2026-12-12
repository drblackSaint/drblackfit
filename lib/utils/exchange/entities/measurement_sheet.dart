import '../../../data/measurement_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `measurements` — записи измерений.
/// CSV: `id; date; measurement_category_id; category; value; comment; profile`.
///
/// FK `measurement_category_id` участвует в матчинге/валидации;
/// `category` — только для читаемости (на импорте игнорируется).
class MeasurementSheet extends SheetEntity<MeasurementEntry> {
  @override
  String get sectionName => 'measurements';

  @override
  int get importOrder => 50;

  @override
  List<String> get headers => const [
        'id',
        'date',
        'measurement_category_id',
        'category',
        'value',
        'comment',
        'profile',
      ];

  @override
  List<MeasurementEntry> getEntries(AppDataStore store) => store.measurements;

  @override
  List<String> toRow(MeasurementEntry entry, SheetResolveContext ctx) => [
        csvFormatInt(entry.id),
        csvFormatDate(entry.date),
        csvFormatInt(entry.categoryId),
        ctx.measurementCategoryNames[entry.categoryId] ?? '',
        csvFormatDouble(entry.value),
        entry.comment ?? '',
        ctx.currentProfileName,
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
      final date = csvParseDate(row['date'], field: 'date');
      if (date == null) {
        errors.add(ImportError.error(
          sectionName, 'date: обязательное поле', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    try {
      final catId = csvParseInt(
        row['measurement_category_id'],
        field: 'measurement_category_id',
      );
      if (catId == null || catId <= 0) {
        errors.add(ImportError.error(
          sectionName,
          'measurement_category_id: должен быть > 0',
          rowNumber: rowNumber,
        ));
      } else if (!ctx.dbMeasurementCategoryIds.contains(catId) &&
          !ctx.fileMeasurementCategoryIds.contains(catId)) {
        errors.add(ImportError.error(
          sectionName,
          'measurement_category_id=$catId не найдена (ни в БД, ни в файле)',
          rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    try {
      final v = csvParseDouble(row['value'], field: 'value');
      if (v != null && v < 0) {
        errors.add(ImportError.error(
          sectionName, 'value: отрицательное значение', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    final profile = row['profile']?.trim() ?? '';
    if (profile.isNotEmpty && profile != ctx.currentProfileName) {
      errors.add(ImportError.error(
        sectionName,
        'profile="$profile" не соответствует активному '
        '"${ctx.currentProfileName}"',
        rowNumber: rowNumber,
      ));
    }

    return errors;
  }

  @override
  MeasurementEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    final comment = row['comment']?.trim() ?? '';
    // Создание с нуля из CSV (не копия существующего объекта) — конструктор.
    return MeasurementEntry(
      id: csvParseInt(row['id'], field: 'id') ?? 0,
      profileId: ctx.currentProfileId > 0 ? ctx.currentProfileId : -1,
      categoryId:
          csvParseInt(row['measurement_category_id'], field: 'measurement_category_id')!,
      value: csvParseDouble(row['value'], field: 'value') ?? 0.0,
      date: csvParseDate(row['date'], field: 'date')!,
      comment: comment.isEmpty ? null : comment,
    );
  }
}