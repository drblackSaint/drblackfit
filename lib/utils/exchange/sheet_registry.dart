import '../../data/base_entry.dart';
import 'entities/category_sheet.dart';
import 'entities/day_category_sheet.dart';
import 'entities/exercise_sheet.dart';
import 'entities/measurement_category_sheet.dart';
import 'entities/profile_sheet.dart';
import 'sheet_entity.dart';
import 'entities/measurement_sheet.dart';
import 'entities/training_day_sheet.dart';
import 'entities/workout_sheet.dart';

/// Реестр секций файла обмена.
///
/// Хранит [SheetEntity] в стабильном порядке и предоставляет выборки
/// по имени и по [SheetEntity.importOrder] (топологический порядок
/// применения при импорте).
///
/// В PR3.1 — 5 простых сущностей: справочники, упражнения, профиль
/// (export-only). В PR3.2 добавятся `workouts`, `measurements`,
/// `trainingdays`.
class SheetRegistry {
  final List<SheetEntity<BaseEntry>> _entities;

  const SheetRegistry(this._entities);

  /// Стандартный набор сущностей (то, что реально участвует в обмене).
  factory SheetRegistry.standard() => SheetRegistry([
        CategorySheet(),
        DayCategorySheet(),
        MeasurementCategorySheet(),
        ExerciseSheet(),
        ProfileSheet(),
        TrainingDaySheet(),
        WorkoutSheet(),
        MeasurementSheet(),
      ]);

  /// Пустой реестр. Используется в тестах, где важно проверить
  /// поведение с «нет секций».
  factory SheetRegistry.empty() => SheetRegistry(const []);

  List<SheetEntity<BaseEntry>> get entities =>
      List.unmodifiable(_entities);

  SheetEntity<BaseEntry>? bySection(String sectionName) {
    for (final entity in _entities) {
      if (entity.sectionName == sectionName) return entity;
    }
    return null;
  }

  /// Секции, отсортированные по [SheetEntity.importOrder] —
  /// порядок применения в `DataImporter.applyImport` (PR4).
  List<SheetEntity<BaseEntry>> get inImportOrder {
    final sorted = List<SheetEntity<BaseEntry>>.from(_entities);
    sorted.sort((a, b) => a.importOrder.compareTo(b.importOrder));
    return List.unmodifiable(sorted);
  }
}