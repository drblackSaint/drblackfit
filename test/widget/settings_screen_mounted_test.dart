import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/base_entry.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/entity_repository.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/settings_screen.dart';

/// Обёртка над `EntityRepository`, добавляющая задержку перед операцией.
/// Нужна в тесте размонтирования: создаёт окно между `await` в
/// production-коде и продолжением после него.
class _DelayedRepository<T extends BaseEntry> implements EntityRepository<T> {
  final EntityRepository<T> _inner;
  final Duration delay;

  _DelayedRepository(this._inner, this.delay);

  @override
  Future<void> init() => _inner.init();

  @override
  List<T> getAllEntries() => _inner.getAllEntries();

  @override
  Future<int> addEntry(T entry) async {
    await Future.delayed(delay);
    return _inner.addEntry(entry);
  }

  @override
  Future<void> insertEntry(T entry) async {
    await Future.delayed(delay);
    return _inner.insertEntry(entry);
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    await Future.delayed(delay);
    return _inner.updateEntry(id, entry);
  }

  @override
  Future<void> deleteEntry(int id) async {
    await Future.delayed(delay);
    return _inner.deleteEntry(id);
  }

  @override
  Future<List<int>> addAll(List<T> entries) async {
    await Future.delayed(delay);
    return _inner.addAll(entries);
  }

  @override
  Future<void> insertAll(List<dynamic> entries) async {
    await Future<void>.delayed(delay);
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {
    await Future<void>.delayed(delay);
  }

  @override
  Future<void> deleteAll(List<int> ids) async {
    await Future.delayed(delay);
    return _inner.deleteAll(ids);
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_mounted_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// Store с реальными менеджерами, кроме `settings`, который обёрнут
  /// в [_DelayedRepository]. `init()` не зовём — `persistChanges = false`
  /// делает `_saveData` no-op, данные не нужны.
  AppDataStore buildStoreWithDelayedSettings(Duration delay) {
    return AppDataStore.withManagers(
      exerciseManager: DataManager<ExerciseEntry>(
        kExercisesFileName,
        ExerciseEntry.fromMap,
      ),
      categoryManager: DataManager<CategoryEntry>(
        kCategoriesFileName,
        CategoryEntry.fromMap,
      ),
      trainingDayManager: DataManager<TrainingDayEntry>(
        kTrainingDayFileName,
        TrainingDayEntry.fromMap,
      ),
      workoutManager: DataManager<WorkoutEntry>(
        kWorkoutsFileName,
        WorkoutEntry.fromMap,
      ),
      settingsManager: _DelayedRepository<SettingsEntry>(
        DataManager<SettingsEntry>(kSettingsFileName, SettingsEntry.fromMap),
        delay,
      ),
      measurementCategoryManager: DataManager<MeasurementCategoryEntry>(
        kMeasurementCategoriesFileName,
        MeasurementCategoryEntry.fromMap,
      ),
      measurementManager: DataManager<MeasurementEntry>(
        kMeasurementsFileName,
        MeasurementEntry.fromMap,
      ),
      dayCategoryManager: DataManager<DayCategoryEntry>(
        kDayCategoriesFileName,
        DayCategoryEntry.fromMap,
      ),
      profileManager: DataManager<ProfileEntry>(
        kProfilesFileName,
        ProfileEntry.fromMap,
      ),
      appStateManager: DataManager<AppState>(
        kAppStateFileName,
        AppState.fromMap,
      ),
      // B5: без активного профиля `patchSettings` бросил бы
      // `RepositoryNotReadyException` до обращения к delayed-менеджеру,
      // и тест перестал бы проверять setState-after-dispose.
      initialProfileId: 1,
    );
  }

  testWidgets(
    'SettingsScreen: размонтирование во время patchSettings не вызывает '
    'setState after dispose',
    (tester) async {
      final store = buildStoreWithDelayedSettings(
        const Duration(milliseconds: 200),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<AppDataStore>.value(
          value: store,
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Поле «Вес» по умолчанию пустое — ввод запускает debounce-запись.
      await tester.enterText(
        find.ancestor(
          of: find.text('Вес (кг)'),
          matching: find.byType(TextFormField),
        ),
        '70',
      );
      await tester.pump();
      // Даём debounce сработать: `patchSettings` уходит в delayed-репозиторий
      // и остаётся in-flight.
      await tester.pump(
        const Duration(milliseconds: kSettingsSaveDebounceMs + 50),
      );
      // Ещё одна правка, пока запись в полёте: создаёт pending и таймер.
      await tester.enterText(
        find.ancestor(
          of: find.text('Рост (см)'),
          matching: find.byType(TextFormField),
        ),
        '180',
      );
      await tester.pump();

      // Размонтируем экран до завершения сохранения.
      await tester.pumpWidget(Container());
      // Даём задержке истечь: хвост `_flush` не должен стартовать вторую
      // запись и не должен звать setState после dispose.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();

      expect(
        tester.takeException(),
        isNull,
        reason: 'После dispose не должно быть setState-after-dispose',
      );
    },
  );
}
