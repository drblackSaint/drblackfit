import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/entities/category_sheet.dart';
import 'package:drblackfit/utils/exchange/entities/exercise_sheet.dart';
import 'package:drblackfit/utils/exchange/entities/measurement_sheet.dart';
import 'package:drblackfit/utils/exchange/entities/profile_sheet.dart';
import 'package:drblackfit/utils/exchange/entities/training_day_sheet.dart';
import 'package:drblackfit/utils/exchange/entities/workout_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';

void main() {
  group('SheetRegistry.standard', () {
    test('содержит 8 секций', () {
      final registry = SheetRegistry.standard();
      expect(registry.entities, hasLength(8));
    });

    test('bySection находит по имени (все 8)', () {
      final registry = SheetRegistry.standard();
      expect(registry.bySection('categories'), isA<CategorySheet>());
      expect(registry.bySection('exercises'), isA<ExerciseSheet>());
      expect(registry.bySection('profiles'), isA<ProfileSheet>());
      expect(registry.bySection('trainingdays'), isA<TrainingDaySheet>());
      expect(registry.bySection('workouts'), isA<WorkoutSheet>());
      expect(registry.bySection('measurements'), isA<MeasurementSheet>());
    });

    test('bySection для несуществующей → null', () {
      final registry = SheetRegistry.standard();
      expect(registry.bySection('unknown'), isNull);
    });

    test('inImportOrder: категории → упражнения → профиль', () {
      final registry = SheetRegistry.standard();
      final ordered = registry.inImportOrder;
      final names = ordered.map((e) => e.sectionName).toList();
      final idxCategories = names.indexOf('categories');
      final idxExercises = names.indexOf('exercises');
      final idxProfiles = names.indexOf('profiles');
      expect(idxCategories, lessThan(idxExercises));
      expect(idxExercises, lessThan(idxProfiles));
    });

    test(
        'inImportOrder: полный порядок справочники → упражнения → '
        'профиль → дни → журнал → измерения', () {
      final registry = SheetRegistry.standard();
      final names =
          registry.inImportOrder.map((e) => e.sectionName).toList();
      // Все три справочника — раньше упражнений.
      final idxCat = names.indexOf('categories');
      final idxDayCat = names.indexOf('day_categories');
      final idxMeasCat = names.indexOf('measurement_categories');
      final idxEx = names.indexOf('exercises');
      final idxProf = names.indexOf('profiles');
      final idxDays = names.indexOf('trainingdays');
      final idxWork = names.indexOf('workouts');
      final idxMeas = names.indexOf('measurements');
      expect(idxCat, lessThan(idxEx));
      expect(idxDayCat, lessThan(idxEx));
      expect(idxMeasCat, lessThan(idxEx));
      expect(idxEx, lessThan(idxProf));
      expect(idxProf, lessThan(idxDays));
      expect(idxDays, lessThan(idxWork));
      expect(idxWork, lessThan(idxMeas));
    });

    test('entities возвращает unmodifiable', () {
      final registry = SheetRegistry.standard();
      expect(
        () => registry.entities.add(CategorySheet()),
        throwsUnsupportedError,
      );
    });
  });

  group('SheetRegistry.empty', () {
    test('пустой', () {
      final registry = SheetRegistry.empty();
      expect(registry.entities, isEmpty);
      expect(registry.inImportOrder, isEmpty);
    });
  });
}