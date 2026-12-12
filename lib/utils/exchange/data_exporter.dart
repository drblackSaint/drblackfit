import '../../repositories/app_data_store.dart';
import 'export_format.dart';
import 'payload_writer.dart';
import 'sheet_entity.dart';
import 'sheet_payload.dart';
import 'sheet_registry.dart';
import 'xlsx_writer.dart';
import 'zip_csv_writer.dart';

/// Результат экспорта: байты и число orphan-строк, которые не попали
/// в файл (они остаются в приложении/ZIP-бэкапе).
class ExportResult {
  final List<int> bytes;
  final int skippedOrphans;

  const ExportResult({required this.bytes, required this.skippedOrphans});
}

/// Собирает полный файл обмена из текущего состояния [AppDataStore].
///
/// Схема работы:
///  1. Обходит [SheetRegistry.entities] (порядок реестра).
///  2. Для каждой сущности зовёт `getEntries(store)` → `toRows(entry, ctx)`.
///  3. Превращает `List<String>` (порядок = `headers`) в
///     `Map<String, String>` для [SheetPayload].
///  4. Передаёт готовый payload в [PayloadWriter] выбранного формата.
///
/// Экспорт **не валидирует** данные — источник истины в БД уже
/// валиден после `_cleanupOrphanedReferences`. Смысл `toRows` — уметь
/// сериализовать любое состояние модели; валидация входа — PR4.
///
/// `writerFactory` — DI-точка для тестов (например, чтобы подложить
/// мок-писатель и проверить, что payload собран правильно без
/// реального кодирования ZIP/XLSX).
class DataExporter {
  final SheetRegistry registry;
  final PayloadWriter Function(ExportFormat) _writerFactory;

  DataExporter({
    required this.registry,
    PayloadWriter Function(ExportFormat)? writerFactory,
  }) : _writerFactory = writerFactory ?? _defaultWriterFactory;

  static PayloadWriter _defaultWriterFactory(ExportFormat format) {
    switch (format) {
      case ExportFormat.zipCsv:
        return ZipCsvWriter();
      case ExportFormat.xlsx:
        return XlsxWriter();
    }
  }

  /// Байты выбранного формата (совместимость со старыми вызовами).
  Future<List<int>> exportAll(AppDataStore store, ExportFormat format) async =>
      (await exportAllResult(store, format)).bytes;

  /// Сериализует данные активного профиля и возвращает также число
  /// orphan-строк, которые не вошли в файл (чтобы export не ломал import).
  Future<ExportResult> exportAllResult(
    AppDataStore store,
    ExportFormat format,
  ) async {
    final ctx = _buildContext(store);
    final payload = SheetPayload();
    final knownExerciseIds = ctx.exerciseNames.keys.toSet();
    var skippedOrphans = 0;

    for (final entity in registry.entities) {
      final rows = <Map<String, String>>[];
      final headers = entity.headers;
      final exerciseIdx = headers.indexOf('exercise_id');
      for (final entry in entity.getEntries(store)) {
        final rawRows = entity.toRows(entry, ctx);
        for (final rawRow in rawRows) {
          if (exerciseIdx >= 0 && exerciseIdx < rawRow.length) {
            final id = int.tryParse(rawRow[exerciseIdx]);
            if (id != null && id > 0 && !knownExerciseIds.contains(id)) {
              skippedOrphans++;
              continue;
            }
          }
          final map = <String, String>{};
          for (var i = 0; i < headers.length; i++) {
            map[headers[i]] = i < rawRow.length ? rawRow[i] : '';
          }
          rows.add(map);
        }
      }
      payload.putSection(entity.sectionName, rows);
    }

    final bytes = await _writerFactory(format).write(payload);
    return ExportResult(bytes: bytes, skippedOrphans: skippedOrphans);
  }

  SheetResolveContext _buildContext(AppDataStore store) {
    final profile = store.currentProfile;
    return SheetResolveContext(
      exerciseNames: {for (final e in store.exercises) e.id: e.name},
      categoryNames: {for (final c in store.categories) c.id: c.name},
      dayCategoryNames: {for (final c in store.dayCategories) c.id: c.name},
      measurementCategoryNames: {
        for (final c in store.measurementCategories) c.id: c.name,
      },
      profileNames: {for (final p in store.profiles) p.id: p.name},
      // Для экспорта `WorkoutSheet` берёт `category` из этих карт
      // (exercise → categoryId → categoryName), а на импорте они
      // нужны для cardio-валлидации (A–E §2.2).
      exerciseIdToCategoryId: {
        for (final e in store.exercises) e.id: e.categoryId,
      },
      categoryIdToCardio: {
        for (final c in store.categories) c.id: c.cardio == 1,
      },
      currentProfileId: store.currentProfileId,
      currentProfileName: profile?.name ?? '',
    );
  }
}
