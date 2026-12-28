import 'dart:io';
import 'dart:convert';
import 'package:intl/intl.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:flutter/services.dart';
import 'package:drblackfit/utils/icon_picker.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/workout_grouping.dart';

import '../support/store_fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_test_');
    DataManager.directoryProvider = () async => tempDir;

    // Мокаем path_provider для корректной работы icon_picker
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'getApplicationDocumentsDirectory') {
          return tempDir.path;
        }
        return null;
      },
    );

    // Заполняем кэш пути к иконкам
    await initIconPicker();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'), 
      null,
    );

    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// Хелпер для PlannedExercise: конструктор требует weight,
  /// а в тестах каскадов он нам не важен.
  PlannedExercise pe(
    int exerciseId, {
    int sets = 3,
    int reps = 10,
    double weight = 0.0,
  }) =>
      PlannedExercise(
        id: 0,
        exerciseId: exerciseId,
        sets: sets,
        reps: reps,
        weight: weight,
      );

  // Создаёт store и, при необходимости, предзаполняет файлы данными
  // до init(). Удобно для проверки миграции.
  Future<AppDataStore> bootstrap({
    Map<String, String> preFiles = const {},
    Map<String, List<int>> preBytes = const {},
  }) async {
    for (final entry in preFiles.entries) {
      final f = File('${tempDir.path}/${entry.key}');
      await f.writeAsString(entry.value);
    }
    for (final entry in preBytes.entries) {
      final f = File('${tempDir.path}/${entry.key}');
      await f.writeAsBytes(entry.value);
    }
    return AppDataStore.createForTesting();
  }

  // ==================== Первый запуск ====================

  group('первый запуск', () {
    test('создаётся дефолтный профиль «Основной»', () async {
      final store = await bootstrap();

      expect(store.profiles.length, 1);
      expect(store.profiles.first.name, 'Основной');
      expect(store.currentProfileId, store.profiles.first.id);
      expect(store.currentProfile, isNotNull);
    });

    test('создаются дефолтные упражнения, категории и категории измерений',
        () async {
      final store = await bootstrap();

      expect(store.exercises.length, 32);
      expect(store.categories.length, 7);
      expect(
        store.categories.map((c) => c.name),
        containsAll([
          'Спина',
          'Грудь',
          'Ноги',
          'Руки',
          'Плечи',
          'Торс',
          'Все тело',
        ]),
      );
      final cardioCategory = store.categories.firstWhere(
        (c) => c.name == 'Все тело',
      );
      expect(cardioCategory.cardio, 1);
      expect(
        store.categories.where((c) => c.cardio != 0).map((c) => c.name),
        ['Все тело'],
      );
      expect(store.measurementCategories.length, 15);
      final categoryNameById = {
        for (final c in store.categories) c.id: c.name,
      };
      expect(
        categoryNameById[store.exercises
            .firstWhere((e) => e.name == 'Пресс верхний (блок)')
            .categoryId],
        'Торс',
      );
      expect(
        categoryNameById[store.exercises
            .firstWhere((e) => e.name == 'Лицевая тяга (блок)')
            .categoryId],
        'Спина',
      );
    });

    test('app_state.json содержит id дефолтного профиля', () async {
      final store = await bootstrap();
      final f = File('${tempDir.path}/app_state.json');
      expect(await f.exists(), isTrue);
      final content = await f.readAsString();
      expect(content.contains(store.currentProfileId.toString()), isTrue);
    });
  });

  // ==================== Миграция ====================

  group('миграция записей с profileId == -1', () {
    test('workout с profileId == -1 привязывается к дефолтному профилю',
        () async {
      // Файл без профиля, но с записью workout без profileId
      final store = await bootstrap(preFiles: {
        'workouts.json':
            '[{"id":1,"date":"2026-09-19","exerciseId":1,"sets":3,"reps":10,'
            '"weight":50.0,"calories":0.0,"isExtra":false,"isExec":false,'
            '"order":0,"targetWeight":0.0,"intensity":0,"duration":0,'
            '"comment":""}]',
      });

      // Профиль создан, миграция прошла
      final defaultId = store.profiles.first.id;
      final all = store.workouts; // отфильтровано по текущему профилю
      expect(all.length, 1);
      expect(all.first.profileId, defaultId);
    });

    test('training day и measurement с profileId == -1 мигрируют', () async {
      final store = await bootstrap(preFiles: {
        'trainingday.json':
            '[{"id":1,"name":"Day","exercises":[],"categoryId":0,"comment":""}]',
        'measurements.json':
            '[{"id":1,"categoryId":1,"value":80.0,"date":"2026-09-19","comment":null}]',
      });

      final defaultId = store.profiles.first.id;
      expect(store.trainingDays.length, 1);
      expect(store.trainingDays.first.profileId, defaultId);
      expect(store.measurements.length, 1);
      expect(store.measurements.first.profileId, defaultId);
    });
  });

  // ==================== Фильтрация по профилю ====================

  group('фильтрация данных по активному профилю', () {
    test('workouts разных профилей не смешиваются', () async {
      final store = await bootstrap();

      // Первый профиль — текущий
      final p1 = store.currentProfileId;

      // Добавляем workout в первый профиль
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
      ));
      expect(store.workouts.length, 1);

      // Создаём второй профиль и переключаемся
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);
      expect(store.currentProfileId, p2);
      expect(store.currentProfileId, isNot(p1));

      // Во втором профиле — пусто
      expect(store.workouts.length, 0);

      // Возвращаемся — данные на месте
      await store.switchProfile(p1);
      expect(store.workouts.length, 1);
    });

    test('settings свой у каждого профиля', () async {
      final store = await bootstrap();

      await store.patchSettings(const SettingsPatch(weight: 80.0, age: 30));
      expect(store.settings?.weight, 80.0);

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      // У второго профиля настроек нет
      expect(store.settings, isNull);

      await store.patchSettings(const SettingsPatch(weight: 60.0, age: 25));
      expect(store.settings?.weight, 60.0);

      // Возвращаемся к первому
      final p1 = store.profiles.first.id;
      await store.switchProfile(p1);
      expect(store.settings?.weight, 80.0);
    });
  });

  // ==================== Переключение профиля ====================

  group('switchProfile', () {
    test('сохраняется в app_state.json и восстанавливается после reloadAll',
        () async {
      final store = await bootstrap();
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;

      await store.switchProfile(p2);
      expect(store.currentProfileId, p2);

      await store.reloadAll();
      expect(store.currentProfileId, p2);
    });

    test('несуществующий id игнорируется', () async {
      final store = await bootstrap();
      final before = store.currentProfileId;

      await store.switchProfile(99999);
      expect(store.currentProfileId, before);
    });
  });

  // ==================== Удаление профиля ====================

  group('deleteProfile', () {
    test('запрещает удаление единственного профиля', () async {
      final store = await bootstrap();
      final onlyId = store.currentProfileId;

      expect(
        () => store.deleteProfile(onlyId),
        throwsA(isA<StateError>()),
      );
    });

    test('каскадно удаляет дни, workout-ы, измерения и настройки', () async {
      final store = await bootstrap();
      final p1 = store.currentProfileId;

      // В первом профиле создаём данные
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day1', exercises: [],
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));
      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: store.measurementCategories.first.id,
        value: 80.0, date: '2026-09-19',
      ));
      await store.patchSettings(const SettingsPatch(weight: 80.0));

      expect(store.trainingDays.length, 1);
      expect(store.workouts.length, 1);
      expect(store.measurements.length, 1);
      expect(store.settings, isNotNull);

      // Создаём второй профиль (становится «другим»)
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));

      // Удаляем второй профиль — он пуст, но проверяем что не падает
      final p2 = store.profiles.last.id;
      await store.deleteProfile(p2);
      expect(store.profiles.length, 1);

      // Активным остаётся первый
      expect(store.currentProfileId, p1);

      // Данные первого на месте
      expect(store.trainingDays.length, 1);
      expect(store.workouts.length, 1);
      expect(store.measurements.length, 1);
    });

    test('после удаления активного переключает на первый доступный', () async {
      final store = await bootstrap();
      final p1 = store.currentProfileId;

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      // Наполняем второй профиль
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));
      expect(store.workouts.length, 1);

      await store.deleteProfile(p2);

      expect(store.profiles.length, 1);
      expect(store.currentProfileId, p1);

      // Данные второго профиля удалены, первого — нет (их и не было)
      expect(store.workouts.length, 0);
    });

    test('workout-ы удалённого профиля исчезают из общего хранилища',
        () async {
      final store = await bootstrap();
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));

      await store.deleteProfile(p2);

      // Перечитываем из файла
      await store.reloadAll();
      expect(store.workouts, isEmpty);
    });

    test('несуществующий id при двух профилях → StateError с текстом, '
        'профили не меняются', () async {
      final store = await bootstrap();
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final before = store.profiles.map((p) => p.id).toList();
      expect(before, hasLength(2));

      await expectLater(
        () => store.deleteProfile(999),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Профиль 999 не найден',
          ),
        ),
      );

      expect(store.profiles.map((p) => p.id).toList(), before,
          reason: 'несуществующий id не должен менять профили');
      expect(store.profiles, hasLength(2));
    });

    test('порядок проверок: «единственный профиль» раньше поиска id',
        () async {
      final store = await bootstrap();
      final onlyId = store.profiles.single.id;

      // id заведомо несуществующий, но профиль один — сообщение о
      // количестве, а не о поиске (контракт зафиксирован).
      await expectLater(
        () => store.deleteProfile(999),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Нельзя удалить единственный профиль',
          ),
        ),
      );

      expect(store.profiles.single.id, onlyId);
    });
  });

  // ==================== Настройки ====================

  group('settings', () {
    test('patchSettings записывает в текущий профиль', () async {
      final store = await bootstrap();

      await store.patchSettings(const SettingsPatch(weight: 80.0, age: 30));
      final s = store.settings;
      expect(s, isNotNull);
      expect(s!.weight, 80.0);
      expect(s.profileId, store.currentProfileId);
    });

    test('повторный patchSettings обновляет ту же запись', () async {
      final store = await bootstrap();

      await store.patchSettings(const SettingsPatch(weight: 80.0));
      await store.patchSettings(const SettingsPatch(weight: 75.0));

      expect(store.settings?.weight, 75.0);
      // Файл settings.json содержит одну запись, а не две
      final f = File('${tempDir.path}/settings.json');
      final content = await f.readAsString();
      // Простейшая проверка: одна пара кавычек с weightKg
      final matches = 'weightKg'.allMatches(content).length;
      expect(matches, 1);
    });

    test('clearSettings удаляет только настройки текущего профиля', () async {
      final store = await bootstrap();

      // Настройки первого профиля
      await store.patchSettings(const SettingsPatch(weight: 80.0));

      // Второй профиль
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);
      await store.patchSettings(const SettingsPatch(weight: 60.0));

      // Очищаем настройки второго профиля
      await store.clearSettings();
      expect(store.settings, isNull);

      // У первого профиля настройки на месте
      final p1 = store.profiles.first.id;
      await store.switchProfile(p1);
      expect(store.settings?.weight, 80.0);
    });

    // ============ patchSettings: частичное изменение ============

    test('патч сохраняет все не указанные поля (главный регресс)', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch.fromEntry(SettingsEntry(
        id: 0,
        gender: 'male',
        age: 30,
        weight: 80.0,
        height: 180.0,
        showWeight: false,
        showSets: true,
        themeMode: 'dark',
        restDurationSeconds: 120,
        defaultSets: 5,
        defaultReps: 8,
        trackSetsProgress: true,
        autoStartRestTimer: true,
        treeFontSizes: const TreeFontSizes(day: 20),
      )));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      // Пользователь сохранил только вес — остальное обязано выжить.
      await store.patchSettings(const SettingsPatch(weight: 82.5));

      final s = store.settings!;
      expect(s.weight, 82.5);
      expect(s.gender, 'male');
      expect(s.age, 30);
      expect(s.height, 180.0);
      expect(s.showWeight, isFalse);
      expect(s.showSets, isTrue);
      expect(s.themeMode, 'dark');
      expect(s.restDurationSeconds, 120);
      expect(s.defaultSets, 5);
      expect(s.defaultReps, 8);
      expect(s.trackSetsProgress, isTrue);
      expect(s.autoStartRestTimer, isTrue);
      expect(s.treeFontSizes.day, 20);
      // tips-флаги в патч не входят — их пишут только mark*/dismiss.
      expect(s.workoutTipsDoubleTapSeen, isTrue);
      expect(s.workoutTipsLongPressSeen, isTrue);
      expect(store.workoutTipsVisible, isFalse);
    });

    test('патч создаёт запись, если её не было: дефолты + profileId',
        () async {
      final store = await bootstrap();
      expect(store.settings, isNull);

      await store.patchSettings(const SettingsPatch(weight: 70.0));

      final s = store.settings;
      expect(s, isNotNull);
      expect(s!.weight, 70.0);
      expect(s.profileId, store.currentProfileId);
      expect(s.themeMode, 'system');
      expect(s.defaultSets, 3);
      expect(s.defaultReps, 12);
      expect(s.restDurationSeconds, 90);
      expect(s.treeFontSizes, TreeFontSizes.standard);
    });

    test('пустой патч на непустом store — no-op по полям', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch.fromEntry(SettingsEntry(
        id: 0,
        weight: 80.0,
        defaultSets: 5,
        themeMode: 'dark',
        restDurationSeconds: 120,
        treeFontSizes: const TreeFontSizes(day: 20),
      )));
      final before = store.settings!.toMap()..remove('id');

      // Осознанное изменение семантики: старый частичный entry сбрасывал
      // редактируемые поля в дефолты, пустой патч — нет.
      await store.patchSettings(SettingsPatch());

      expect(store.settings!.toMap()..remove('id'), before);
    });

    test('пустой патч на пустом store создаёт запись с дефолтами', () async {
      final store = await bootstrap();
      expect(store.settings, isNull);

      await store.patchSettings(SettingsPatch());

      final s = store.settings;
      expect(s, isNotNull);
      expect(s!.profileId, store.currentProfileId);
      expect(s.themeMode, 'system');
      expect(s.defaultSets, 3);
      expect(s.defaultReps, 12);
      expect(s.weight, isNull);
    });

    test('fromEntry с default-темой ставит system (контракт полной замены)',
        () async {
      final store = await bootstrap();
      await store.patchSettings(const SettingsPatch(themeMode: 'dark'));

      // `SettingsEntry(id: 0)` — themeMode 'system': отличимо от старого
      // preserve-поведения, где тема сохранялась бы.
      await store.patchSettings(
        SettingsPatch.fromEntry(SettingsEntry(id: 0, weight: 80.0)),
      );

      expect(store.settings!.themeMode, 'system');
      expect(store.settings!.weight, 80.0);
    });

    test('clearWeight очищает только вес', () async {
      final store = await bootstrap();
      await store.patchSettings(const SettingsPatch(
        weight: 80.0,
        age: 30,
        height: 180.0,
        gender: 'male',
        defaultSets: 5,
        themeMode: 'dark',
      ));

      await store.patchSettings(const SettingsPatch(clearWeight: true));

      final s = store.settings!;
      expect(s.weight, isNull);
      expect(s.age, 30);
      expect(s.height, 180.0);
      expect(s.gender, 'male');
      expect(s.defaultSets, 5);
      expect(s.themeMode, 'dark');
    });
  });

  // ==================== Размеры шрифтов деревьев ====================

  group('treeFontSizes', () {
    test('свежий store → дефолты', () async {
      final store = await bootstrap();
      expect(store.treeFontSizes, TreeFontSizes.standard);
    });

    test('patchSettings с полной копией сохраняет размеры', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      const sizes = TreeFontSizes(
        year: 24,
        month: 22,
        day: 20,
        entryTitle: 26,
        entryDetails: 18,
      );
      await store.patchSettings(SettingsPatch(treeFontSizes: sizes));

      expect(store.settings!.treeFontSizes, sizes);
      expect(store.treeFontSizes, sizes);
    });

    test('после reloadAll значение читается с диска', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 20)),
      );

      await store.reloadAll();

      expect(store.treeFontSizes.day, 20);
    });

    test('out-of-range значения нормализуются уже в in-memory кэше',
        () async {
      // `patchSettings` не клампит `treeFontSizes` (клампятся только
      // profileId/themeMode/tips), но `DataManager.addEntry/updateEntry`
      // клонирует через `toMap/fromMap` → кламп в `TreeFontSizes.fromMap`.
      // Поэтому и кэш, и публичный геттер всегда в диапазоне ползунков:
      // иначе `Slider` упал бы на assert `min <= value <= max`.
      final store = await bootstrap();
      await store.patchSettings(
        const SettingsPatch(
          treeFontSizes: TreeFontSizes(
            year: 100,
            month: -5,
            day: 20,
            entryTitle: 0,
            entryDetails: 99,
          ),
        ),
      );

      expect(store.settings!.treeFontSizes.year, 32);
      expect(store.settings!.treeFontSizes.month, 10);
      expect(store.treeFontSizes, store.settings!.treeFontSizes);
      expect(store.treeFontSizes.year, 32);
      expect(store.treeFontSizes.month, 10);
      expect(store.treeFontSizes.day, 20);
      expect(store.treeFontSizes.entryTitle, 10);
      expect(store.treeFontSizes.entryDetails, 32);
    });

    test('fromMap клампит out-of-range из файла', () async {
      await File('${tempDir.path}/settings.json').writeAsString(
        '[{"id":1,"profileId":1,'
        '"treeFontSizes":{"year":100,"month":-5,"entryTitle":0}}]',
      );
      final store = await bootstrap();
      expect(store.settings, isNotNull, reason: 'sanity: запись прочитана');
      expect(store.settings!.treeFontSizes.year, 32);
      expect(store.settings!.treeFontSizes.month, 10);
      expect(store.settings!.treeFontSizes.entryTitle, 10);
    });

    test('clearSettings → дефолты', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(year: 30)),
      );
      expect(store.treeFontSizes.year, 30);

      await store.clearSettings();

      expect(store.settings, isNull);
      expect(store.treeFontSizes, TreeFontSizes.standard);
    });

    test('saveChartFilterState не сбрасывает размеры', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 20)),
      );

      await store.saveChartFilterState(
        showWeight: false,
        showSets: true,
        showReps: true,
        showTonnage: true,
        showOneRM: true,
        showFiveRM: true,
      );

      expect(store.treeFontSizes.day, 20);
    });

    test('saveRestDuration не сбрасывает размеры', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 20)),
      );

      await store.saveRestDuration(120);

      expect(store.treeFontSizes.day, 20);
    });

    test('markLongPressSeen не сбрасывает размеры', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 20)),
      );

      await store.markLongPressSeen();

      expect(store.treeFontSizes.day, 20);
    });

    test('частичный патч сохраняет размеры', () async {
      final store = await bootstrap();
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 20)),
      );

      await store.patchSettings(const SettingsPatch(weight: 70.0));

      expect(store.treeFontSizes.day, 20);
      expect(store.settings!.weight, 70.0);
    });

    test('второй профиль имеет свои размеры (per-profile)', () async {
      final store = await bootstrap();
      final firstId = store.currentProfileId;
      await store.patchSettings(SettingsPatch());
      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(year: 24)),
      );

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final secondId = store.profiles.last.id;
      await store.switchProfile(secondId);
      expect(store.treeFontSizes, TreeFontSizes.standard,
          reason: 'у нового профиля настроек ещё нет');

      await store.patchSettings(
        const SettingsPatch(treeFontSizes: TreeFontSizes(year: 30)),
      );
      expect(store.treeFontSizes.year, 30);

      await store.switchProfile(firstId);
      expect(store.treeFontSizes.year, 24);
    });

    test('битый treeFontSizes не роняет загрузку настроек', () async {
      await File('${tempDir.path}/settings.json').writeAsString(
        '[{"id":1,"profileId":1,"weightKg":80.0,'
        '"themeMode":"dark",'
        '"treeFontSizes":{"year":"abc","month":1e999,"day":999}}]',
      );
      final store = await bootstrap();

      expect(store.settings, isNotNull);
      // Остальные настройки целы — ради этого и делается терпимый парсинг.
      expect(store.settings!.weight, 80.0);
      expect(store.settings!.themeMode, 'dark');
      expect(store.treeFontSizes.year, 16, reason: 'битое поле → дефолт');
      expect(store.treeFontSizes.month, 14, reason: 'non-finite → дефолт');
      expect(store.treeFontSizes.day, 32, reason: 'out-of-range → кламп');
    });
  });

  // ==================== Автоподстановка profileId ====================

  group('автоподстановка profileId', () {
    test('addWorkout с profileId == -1 подставляет текущий профиль', () async {
      final store = await bootstrap();

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));

      expect(store.workouts.first.profileId, store.currentProfileId);
    });

    test('addTrainingDay с profileId == -1 подставляет текущий профиль',
        () async {
      final store = await bootstrap();
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day', exercises: [],
      ));
      expect(store.trainingDays.first.profileId, store.currentProfileId);
    });

    test('addMeasurement с profileId == -1 подставляет текущий профиль',
        () async {
      final store = await bootstrap();
      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: store.measurementCategories.first.id,
        value: 80.0, date: '2026-09-19',
      ));
      expect(store.measurements.first.profileId, store.currentProfileId);
    });
  });

    group('lastWorkoutForExercise', () {
    test('возвращает null, если истории нет', () async {
      final store = await bootstrap();
      expect(store.lastWorkoutForExercise(store.exercises.first.id), isNull);
    });

    test('возвращает единственную запись', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));
      final last = store.lastWorkoutForExercise(exerciseId);
      expect(last, isNotNull);
      expect(last!.weight, 50.0);
    });

    test('выбирает запись с максимальной датой', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 40.0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-15', exerciseId: exerciseId,
        sets: 4, reps: 8, weight: 60.0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-12', exerciseId: exerciseId,
        sets: 3, reps: 12, weight: 45.0,
      ));

      final last = store.lastWorkoutForExercise(exerciseId);
      expect(last!.date, '2026-09-15');
      expect(last.weight, 60.0);
    });

    test('при одинаковых датах выбирает запись с большим order', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 40.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 4, reps: 8, weight: 60.0, order: 5,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 2, reps: 12, weight: 30.0, order: 3,
      ));

      final last = store.lastWorkoutForExercise(exerciseId);
      expect(last!.order, 5);
      expect(last.weight, 60.0);
    });

    test('игнорирует записи другого профиля', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // Первый профиль: одна запись
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 40.0,
      ));

      // Второй профиль: другая запись с более поздней датой
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-20', exerciseId: exerciseId,
        sets: 5, reps: 5, weight: 80.0,
      ));

      // Во втором профиле — своя запись
      final last2 = store.lastWorkoutForExercise(exerciseId);
      expect(last2!.weight, 80.0);

      // В первом профиле — своя
      final p1 = store.profiles.first.id;
      await store.switchProfile(p1);
      final last1 = store.lastWorkoutForExercise(exerciseId);
      expect(last1!.weight, 40.0);
    });
  });

  group('repeatLastWorkout', () {
    test('N копий — одна запись файла и один notify', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-10', exerciseId: exerciseId,
          sets: 3, reps: 10, weight: 50.0, order: 1,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-10', exerciseId: exerciseId,
          sets: 4, reps: 8, weight: 60.0, order: 2,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-10', exerciseId: exerciseId,
          sets: 5, reps: 5, weight: 70.0, order: 3,
        ),
      ]);

      final savesBeforeCopy = DataManager.saveDataCallCount;
      final versionBeforeCopy = store.workoutsVersion;
      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );

      expect(added, 3);
      expect(DataManager.saveDataCallCount, savesBeforeCopy + 1);
      expect(store.workoutsVersion, versionBeforeCopy + 1);
    });

    test('пустой журнал — возвращает 0, ничего не добавляет', () async {
      final store = await bootstrap();
      final added = await store.repeatLastWorkout();
      expect(added, 0);
      expect(store.workouts, isEmpty);
    });

    test('одна запись — копируется с isExec = false', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: true,
      ));

      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );

      expect(added, 1);
      expect(store.workouts.length, 2);

      final copy = store.workouts.firstWhere((w) => w.date == '2026-09-19');
      expect(copy.exerciseId, exerciseId);
      expect(copy.sets, 3);
      expect(copy.reps, 10);
      expect(copy.weight, 50.0);
      expect(copy.isExec, false);
    });

    test('прогресс по подходам не копируется', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 50.0,
        completedSets: 2,
      ));

      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );

      expect(added, 1);
      // Источник не тронут, копия — с нуля.
      expect(
        store.workouts.firstWhere((w) => w.date == '2026-09-10').completedSets,
        2,
      );
      expect(
        store.workouts.firstWhere((w) => w.date == '2026-09-19').completedSets,
        0,
      );
    });

    test('несколько записей — копируются все в исходном порядке', () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex2,
        sets: 4, reps: 8, weight: 60.0, order: 2,
      ));

      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );

      expect(added, 2);
      final copies = store.workouts
          .where((w) => w.date == '2026-09-19')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));

      expect(copies.length, 2);
      expect(copies[0].exerciseId, ex1);
      expect(copies[1].exerciseId, ex2);
      expect(copies[0].order, 1);
      expect(copies[1].order, 2);
    });

    test('записи на сегодня уже есть — новые дописываются после',
        () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // Запись вчера (станет источником повтора)
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-18', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      // Записи на целевую дату
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 5, reps: 5, weight: 70.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 12, weight: 40.0, order: 2,
      ));

      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );

      expect(added, 1);
      final todayCopies = store.workouts
          .where((w) => w.date == '2026-09-19')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));

      expect(todayCopies.length, 3);
      expect(todayCopies.last.order, 3);
      expect(todayCopies.last.weight, 50.0); // значение из источника
    });

    test('повтор использует последний день, а не самый ранний', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-01', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 30.0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-15', exerciseId: exerciseId,
        sets: 5, reps: 5, weight: 80.0,
      ));

      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );
      expect(added, 1);

      final copy = store.workouts.firstWhere(
        (w) => w.date == '2026-09-19',
      );
      expect(copy.weight, 80.0); // из 15 сентября, не из 1
    });

    test('данные другого профиля не копируются', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // В первом профиле — запись
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));

      // Второй профиль — пустой
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      final added = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
      );
      expect(added, 0);
      expect(store.workouts, isEmpty);
    });

    test('копии помечаются isExec = false', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
        isExec: true,
      ));

      await store.repeatLastWorkout(targetDate: DateTime(2026, 9, 19));

      final copy = store.workouts.firstWhere((w) => w.date == '2026-09-19');
      expect(copy.isExec, false);
    });

        test('onlyIfTargetEmpty = true не добавляет копии повторно',
        () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-18', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));

      // Первый вызов — копирует.
      final first = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
        onlyIfTargetEmpty: true,
      );
      expect(first, 1);

      // Второй вызов — на целевую дату уже есть записи, ничего не делает.
      final second = await store.repeatLastWorkout(
        targetDate: DateTime(2026, 9, 19),
        onlyIfTargetEmpty: true,
      );
      expect(second, 0);

      // Итог: две записи (источник + одна копия).
      expect(
        store.workouts.where((w) => w.date == '2026-09-19').length,
        1,
      );
    });
  });

  group('repeatSelectedWorkoutsMulti', () {
    test('пустой workoutIds → 0, workoutsVersion не растёт', () async {
      final store = await bootstrap();
      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [0],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 0);
      expect(DataManager.saveDataCallCount, savesBefore);
      expect(store.workoutsVersion, versionBefore);
    });

    test('только несуществующие id → 0', () async {
      final store = await bootstrap();
      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [999],
        targetDates: [DateTime(2026, 9, 19)],
      );
      expect(added, 0);
      expect(store.workouts, isEmpty);
    });

    test('только чужие записи → 0', () async {
      final store = await bootstrap();
      final secondProfileId =
          await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final foreignId = await store.addWorkout(WorkoutEntry(
        id: 0,
        profileId: secondProfileId,
        date: '2026-09-10',
        exerciseId: 1,
        sets: 3,
        reps: 10,
        weight: 50.0,
        order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [foreignId],
        targetDates: [DateTime(2026, 9, 19)],
      );
      expect(added, 0);
      expect(store.workouts.where((w) => w.date == '2026-09-19'), isEmpty);
    });

    test('одна запись — копия с isExec = false', () async {
      final store = await bootstrap();
      final srcId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: 1, sets: 3, reps: 10, weight: 50.0,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [srcId],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 1);
      final copy = store.workouts.firstWhere((w) => w.date == '2026-09-19');
      expect(copy.exerciseId, 1);
      expect(copy.sets, 3);
      expect(copy.reps, 10);
      expect(copy.weight, 50.0);
      expect(copy.isExec, false);
    });

    test('все поля копируются, кроме id/date/order/isExec/completedSets',
        () async {
      final store = await bootstrap();
      final srcId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: 2, sets: 4, reps: 8, weight: 60.5,
        calories: 12.3, targetWeight: 70.0, intensity: 2, duration: 30,
        comment: 'тест', isExtra: true, completedSets: 3,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [srcId],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 1);
      final copy = store.workouts.firstWhere((w) => w.date == '2026-09-19');
      expect(copy.exerciseId, 2);
      expect(copy.sets, 4);
      expect(copy.reps, 8);
      expect(copy.weight, 60.5);
      expect(copy.calories, 12.3);
      expect(copy.targetWeight, 70.0);
      expect(copy.intensity, 2);
      expect(copy.duration, 30);
      expect(copy.comment, 'тест');
      expect(copy.isExtra, isTrue);
      expect(copy.completedSets, 0); // прогресс не копируется
    });

    test('исходная isExec = true → копия isExec = false', () async {
      final store = await bootstrap();
      final srcId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: 1, sets: 3, reps: 10, weight: 50.0,
        isExec: true,
      ));

      await store.repeatSelectedWorkoutsMulti(
        workoutIds: [srcId],
        targetDates: [DateTime(2026, 9, 19)],
      );

      final copy = store.workouts.firstWhere((w) => w.date == '2026-09-19');
      expect(copy.isExec, false);
    });

    test('несколько из одного дня → копии в исходном порядке на каждой дате',
        () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;

      final a = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      final b = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex2, sets: 4, reps: 8, weight: 60.0, order: 2,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [a, b],
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      expect(added, 4);
      for (final date in ['2026-09-15', '2026-09-18']) {
        final copies = store.workouts
            .where((w) => w.date == date)
            .toList()
          ..sort((x, y) => x.order.compareTo(y.order));
        expect(copies.length, 2);
        expect(copies[0].exerciseId, ex1);
        expect(copies[0].order, 1);
        expect(copies[1].exerciseId, ex2);
        expect(copies[1].order, 2);
      }
    });

    test('несколько из разных дней → хронология по (date, order) на целевой дате',
        () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-12', exerciseId: ex2, sets: 4, reps: 8, weight: 60.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [store.workouts.firstWhere((w) => w.exerciseId == ex1).id,
          store.workouts.firstWhere((w) => w.exerciseId == ex2).id],
        targetDates: [DateTime(2026, 9, 15)],
      );

      expect(added, 2);
      final copies = store.workouts
          .where((w) => w.date == '2026-09-15')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      expect(copies[0].exerciseId, ex1);
      expect(copies[0].order, 1);
      expect(copies[1].exerciseId, ex2);
      expect(copies[1].order, 2);
    });

    test('целевая дата уже занята → новые дописываются после (order продолжается)',
        () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // Запись на целевую дату уже есть.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId, sets: 5, reps: 5, weight: 70.0, order: 1,
      ));

      // Источник — запись на другой день.
      final srcId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [srcId],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 1);
      final copies = store.workouts
          .where((w) => w.date == '2026-09-19')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      expect(copies.length, 2); // исходная + копия
      expect(copies.last.order, 2); // копия дописана после существующей
    });

    test('смешанный выбор — копируется только своё', () async {
      final store = await bootstrap();
      final ownId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: 1, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [ownId, 999],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 1);
      expect(store.workouts.where((w) => w.date == '2026-09-19').length, 1);
    });

    test('несколько дат — каждая получает свою копию с независимым order',
        () async {
      final store = await bootstrap();
      final srcId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: 1, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [srcId],
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      expect(added, 2);
      final on15 = store.workouts.firstWhere((w) => w.date == '2026-09-15');
      final on18 = store.workouts.firstWhere((w) => w.date == '2026-09-18');
      expect(on15.exerciseId, 1);
      expect(on15.order, 1);
      expect(on18.exerciseId, 1);
      expect(on18.order, 1); // независимая последовательность на каждой дате
    });

    test('успешный вызов → workoutsVersion +1 (batch-семантика)', () async {
      final store = await bootstrap();
      final srcId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: 1, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [srcId],
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      expect(added, 2);
      expect(DataManager.saveDataCallCount, savesBefore + 1); // одна запись файла
      expect(store.workoutsVersion, versionBefore + 1);        // один notify
    });

    test(
        'порядок копий — по (date, order), а не по порядку хранения или workoutIds',
        () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;
      final ex3 = store.exercises[2].id;

      // Порядок хранения намеренно не хронологический: сначала поздний день,
      // затем упражнения раннего дня с order=2 раньше order=1.
      final lateId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-12', exerciseId: ex3, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));
      final secondId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex2, sets: 3, reps: 10,
        weight: 50.0, order: 2,
      ));
      final firstId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [lateId, secondId, firstId],
        targetDates: [DateTime(2026, 9, 15)],
      );

      expect(added, 3);
      final copies = store.workouts
          .where((w) => w.date == '2026-09-15')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      expect(copies.map((w) => w.order).toList(), [1, 2, 3]);
      expect(copies.map((w) => w.exerciseId).toList(), [ex1, ex2, ex3]);
    });

    test(
        'занятая дата: копии после существующих и в порядке (date, order) выбранных',
        () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;
      final ex3 = store.exercises[2].id;
      final existingEx = store.exercises[3].id;

      final existingId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: existingEx, sets: 5, reps: 5,
        weight: 70.0, order: 1,
      ));
      // Сначала поздняя дата, затем ранняя; внутри ранней order=2 раньше order=1.
      final lateId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-12', exerciseId: ex3, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));
      final secondId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex2, sets: 3, reps: 10,
        weight: 50.0, order: 2,
      ));
      final firstId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [lateId, secondId, firstId],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 3);
      final onTarget = store.workouts
          .where((w) => w.date == '2026-09-19')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      expect(onTarget.map((w) => w.order).toList(), [1, 2, 3, 4]);
      expect(
        onTarget.map((w) => w.exerciseId).toList(),
        [existingEx, ex1, ex2, ex3],
      );
      expect(onTarget[0].id, existingId, reason: 'исходная запись не меняется');
    });

    test('order копий считается только по своему профилю', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;
      final ownSourceId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));

      final secondProfileId =
          await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(secondProfileId);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId, sets: 5, reps: 5,
        weight: 70.0, order: 7,
      ));
      await store.switchProfile(store.profiles.first.id);

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [ownSourceId],
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 1);
      final ownCopy =
          store.workouts.where((w) => w.date == '2026-09-19').single;
      expect(ownCopy.order, 1,
          reason: 'order чужого профиля не сдвигает нумерацию');
      expect(ownCopy.exerciseId, exerciseId);
      final foreign = store.allWorkouts
          .where((w) => w.profileId == secondProfileId && w.date == '2026-09-19')
          .single;
      expect(foreign.order, 7, reason: 'запись другого профиля не тронута');
    });

    test(
        'targetDates не мутируется, дубликаты дат дают один комплект копий',
        () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1, sets: 3, reps: 10,
        weight: 50.0, order: 2,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex2, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));
      final ids = store.workouts.map((w) => w.id).toList();
      final dates = [
        DateTime(2026, 9, 18),
        DateTime(2026, 9, 15),
        DateTime(2026, 9, 15),
      ];

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: ids,
        targetDates: dates,
      );

      expect(
        dates,
        [DateTime(2026, 9, 18), DateTime(2026, 9, 15), DateTime(2026, 9, 15)],
        reason: 'входной список дат не должен сортироваться на месте',
      );
      expect(added, 4, reason: '2 упражнения × 2 уникальные даты');
      for (final date in ['2026-09-15', '2026-09-18']) {
        final copies = store.workouts
            .where((w) => w.date == date)
            .toList()
          ..sort((a, b) => a.order.compareTo(b.order));
        expect(copies.map((w) => w.order).toList(), [1, 2]);
        expect(copies.map((w) => w.exerciseId).toList(), [ex2, ex1]);
      }
    });
  });

  group('repeatLastWorkoutMulti', () {
    test('пустой журнал — возвращает 0, ничего не добавляет', () async {
      final store = await bootstrap();
      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 19), DateTime(2026, 9, 20)],
      );
      expect(added, 0);
      expect(store.workouts, isEmpty);
    });

    test('одна запись — копируется на каждую дату', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      expect(added, 2);
      for (final date in ['2026-09-15', '2026-09-18']) {
        final copy = store.workouts.firstWhere((w) => w.date == date);
        expect(copy.exerciseId, exerciseId);
        expect(copy.sets, 3);
        expect(copy.weight, 50.0);
        expect(copy.isExec, false);
        expect(copy.order, 1); // независимый order на каждой дате
      }
    });

    test('несколько записей из одного дня → копии в исходном порядке на каждой дате',
        () async {
      final store = await bootstrap();
      final ex1 = store.exercises[0].id;
      final ex2 = store.exercises[1].id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex1, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: ex2, sets: 4, reps: 8, weight: 60.0, order: 2,
      ));

      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      expect(added, 4);
      for (final date in ['2026-09-15', '2026-09-18']) {
        final copies = store.workouts
            .where((w) => w.date == date)
            .toList()
          ..sort((a, b) => a.order.compareTo(b.order));
        expect(copies.length, 2);
        expect(copies[0].exerciseId, ex1);
        expect(copies[0].order, 1);
        expect(copies[1].exerciseId, ex2);
        expect(copies[1].order, 2);
      }
    });

    test('целевая дата уже занята → копии дописываются после (order продолжается)',
        () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // Запись строго до целевой даты — это ИСТОЧНИК повтора (последний день до неё).
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-18', exerciseId: exerciseId, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      // Записи на саму целевую дату (копия допишется после них, order продолжается).
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId, sets: 5, reps: 5, weight: 70.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId, sets: 3, reps: 12, weight: 40.0, order: 2,
      ));

      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 19)],
      );

      // Копируется одна запись последнего дня строго до даты; копия дописывается после них.
      expect(added, 1);
      final copies = store.workouts
          .where((w) => w.date == '2026-09-19')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      expect(copies.length, 3); // исходные 2 + копия 1
      expect(copies.last.order, 3);
    });

    test('данные другого профиля не копируются', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // В первом профиле — запись.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      // Второй профиль — пустой.
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 19)],
      );
      expect(added, 0);
      expect(store.workouts, isEmpty);
    });

    test('копии помечаются isExec = false', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10, weight: 50.0, order: 1,
        isExec: true,
      ));

      await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      for (final date in ['2026-09-15', '2026-09-18']) {
        final copy = store.workouts.firstWhere((w) => w.date == date);
        expect(copy.isExec, false);
      }
    });

    test('успешный вызов → workoutsVersion +1 (batch-семантика)', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 15), DateTime(2026, 9, 18)],
      );

      expect(added, 2);
      expect(DataManager.saveDataCallCount, savesBefore + 1); // одна запись файла
      expect(store.workoutsVersion, versionBefore + 1);        // один notify
    });

    test('order копий считается только по своему профилю', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exerciseId, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));

      final secondProfileId =
          await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(secondProfileId);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId, sets: 5, reps: 5,
        weight: 70.0, order: 7,
      ));
      await store.switchProfile(store.profiles.first.id);

      final added = await store.repeatLastWorkoutMulti(
        targetDates: [DateTime(2026, 9, 19)],
      );

      expect(added, 1);
      final ownCopy =
          store.workouts.where((w) => w.date == '2026-09-19').single;
      expect(ownCopy.order, 1,
          reason: 'order чужого профиля не сдвигает нумерацию');
      final foreign = store.allWorkouts
          .where((w) => w.profileId == secondProfileId && w.date == '2026-09-19')
          .single;
      expect(foreign.order, 7, reason: 'запись другого профиля не тронута');
    });

    test('повторяющаяся целевая дата не создаёт дублей с одинаковым order',
        () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));

      final added = await store.repeatLastWorkoutMulti(targetDates: [
        DateTime(2026, 9, 15),
        DateTime(2026, 9, 15),
      ]);

      expect(added, 1);
      final copies =
          store.workouts.where((w) => w.date == '2026-09-15').toList();
      expect(copies, hasLength(1));
      expect(copies.single.order, 1);
    });
  });

  group('инвариант порядка repeat/from-day', () {
    List<WorkoutEntry> dayWorkouts(
      AppDataStore store,
      String date, {
      int? profileId,
    }) {
      final owner = profileId ?? store.currentProfileId;
      return store.allWorkouts
          .where((w) => w.profileId == owner && w.date == date)
          .toList()
        ..sort((a, b) {
          final byOrder = a.order.compareTo(b.order);
          return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
        });
    }

    /// Для дня: `order` — уникальные и непрерывные `1..N`, упражнения идут
    /// в ожидаемой последовательности (и, если задано, с ожидаемыми весами).
    void expectDay(
      AppDataStore store,
      String date,
      List<int> expectedExerciseIds, {
      List<double>? expectedWeights,
    }) {
      final entries = dayWorkouts(store, date);
      expect(
        entries.map((w) => w.order).toList(),
        List<int>.generate(entries.length, (i) => i + 1),
        reason: 'order на $date должен быть уникальным и непрерывным 1..N',
      );
      expect(
        entries.map((w) => w.exerciseId).toList(),
        expectedExerciseIds,
        reason: 'последовательность упражнений на $date',
      );
      if (expectedWeights != null) {
        expect(
          entries.map((w) => w.weight).toList(),
          expectedWeights,
          reason: 'веса записей на $date',
        );
      }
    }

    test(
        'repeatSelectedWorkoutsMulti: дубли в источнике, пустая+занятая цели и повтор даты',
        () async {
      final store = await bootstrap();
      final exA = store.exercises[0].id;
      final exB = store.exercises[1].id;
      const sourceDate = '2026-10-10';
      const emptyTarget = '2026-10-11';
      const occupiedTarget = '2026-10-12';

      // Порядок хранения не совпадает с order: B(2), A(3), A(1).
      final b2 = await store.addWorkout(WorkoutEntry(
        id: 0, date: sourceDate, exerciseId: exB, sets: 3, reps: 10,
        weight: 60.0, order: 2,
      ));
      final a3 = await store.addWorkout(WorkoutEntry(
        id: 0, date: sourceDate, exerciseId: exA, sets: 3, reps: 10,
        weight: 70.0, order: 3,
      ));
      final a1 = await store.addWorkout(WorkoutEntry(
        id: 0, date: sourceDate, exerciseId: exA, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));

      // Занятая цель: своя запись B(order 1) — копии дописываются после.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: occupiedTarget, exerciseId: exB, sets: 3, reps: 10,
        weight: 40.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [b2, a3, a1],
        targetDates: [
          DateTime(2026, 10, 12),
          DateTime(2026, 10, 11),
          DateTime(2026, 10, 12),
        ],
      );

      expect(added, 6, reason: '3 выбранных × 2 уникальные даты');
      expectDay(store, sourceDate, [exA, exB, exA],
          expectedWeights: [50.0, 60.0, 70.0]);
      expectDay(store, emptyTarget, [exA, exB, exA],
          expectedWeights: [50.0, 60.0, 70.0]);
      expectDay(store, occupiedTarget, [exB, exA, exB, exA],
          expectedWeights: [40.0, 50.0, 60.0, 70.0]);
      expect(
        store.workouts
            .where((w) => w.date == emptyTarget)
            .every((w) => !w.isExec),
        isTrue,
      );

      // Группировка по первому появлению: порядок групп и записей внутри.
      final groupsEmpty =
          groupWorkoutEntriesByExercise(dayWorkouts(store, emptyTarget));
      expect(groupsEmpty.map((g) => g.exerciseId).toList(), [exA, exB]);
      expect(groupsEmpty.first.items.map((w) => w.weight).toList(),
          [50.0, 70.0]);
      final groupsOccupied =
          groupWorkoutEntriesByExercise(dayWorkouts(store, occupiedTarget));
      expect(groupsOccupied.map((g) => g.exerciseId).toList(), [exB, exA]);
      expect(groupsOccupied.first.items.map((w) => w.weight).toList(),
          [40.0, 60.0]);
    });

    test(
        'repeatSelectedWorkoutsMulti: несколько исходных дней × пустая и занятая цели',
        () async {
      final store = await bootstrap();
      final exA = store.exercises[0].id;
      final exB = store.exercises[1].id;
      final exC = store.exercises[2].id;
      const day1 = '2026-10-01';
      const day2 = '2026-10-03';
      const emptyTarget = '2026-10-05';
      const occupiedTarget = '2026-10-06';

      // День 1: A(1), B(2); кладём B раньше A.
      final d1b = await store.addWorkout(WorkoutEntry(
        id: 0, date: day1, exerciseId: exB, sets: 3, reps: 10,
        weight: 60.0, order: 2,
      ));
      final d1a = await store.addWorkout(WorkoutEntry(
        id: 0, date: day1, exerciseId: exA, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));
      // День 2: C(1), A(2); кладём A раньше C.
      final d2a = await store.addWorkout(WorkoutEntry(
        id: 0, date: day2, exerciseId: exA, sets: 3, reps: 10,
        weight: 70.0, order: 2,
      ));
      final d2c = await store.addWorkout(WorkoutEntry(
        id: 0, date: day2, exerciseId: exC, sets: 3, reps: 10,
        weight: 80.0, order: 1,
      ));
      // Занятая цель: своя C(order 1) — копии идут после неё.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: occupiedTarget, exerciseId: exC, sets: 3, reps: 10,
        weight: 30.0, order: 1,
      ));

      final added = await store.repeatSelectedWorkoutsMulti(
        workoutIds: [d1b, d1a, d2a, d2c],
        targetDates: [DateTime(2026, 10, 6), DateTime(2026, 10, 5)],
      );

      expect(added, 8, reason: '4 выбранных × 2 даты');
      expectDay(store, day1, [exA, exB], expectedWeights: [50.0, 60.0]);
      expectDay(store, day2, [exC, exA], expectedWeights: [80.0, 70.0]);
      // Хронология источника: день 1 (A50,B60), затем день 2 (C80,A70).
      expectDay(store, emptyTarget, [exA, exB, exC, exA],
          expectedWeights: [50.0, 60.0, 80.0, 70.0]);
      expectDay(store, occupiedTarget, [exC, exA, exB, exC, exA],
          expectedWeights: [30.0, 50.0, 60.0, 80.0, 70.0]);
    });

    test(
        'repeatLastWorkoutMulti: последний день с дублями × ранняя/пустая/занятая цели',
        () async {
      final store = await bootstrap();
      final exA = store.exercises[0].id;
      final exB = store.exercises[1].id;

      // Ранний день — источник для ранней цели.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-01', exerciseId: exA, sets: 3, reps: 10,
        weight: 10.0, order: 1,
      ));
      // Последний день перед остальными целями: A(1), B(2), A(3);
      // в памяти лежит не по порядку.
      final lastB = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exB, sets: 3, reps: 10,
        weight: 60.0, order: 2,
      ));
      final lastA3 = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exA, sets: 3, reps: 10,
        weight: 70.0, order: 3,
      ));
      final lastA1 = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-10', exerciseId: exA, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));
      expect([lastB, lastA3, lastA1], everyElement(greaterThan(0)));

      // Занятая цель: своя B(order 1).
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-15', exerciseId: exB, sets: 3, reps: 10,
        weight: 40.0, order: 1,
      ));

      final added = await store.repeatLastWorkoutMulti(targetDates: [
        DateTime(2026, 9, 5),
        DateTime(2026, 9, 15),
        DateTime(2026, 9, 12),
        DateTime(2026, 8, 1), // раньше всех записей — no-op
      ]);

      // 09-05: 1 (A10); 09-12: 3 (A50,B60,A70); 09-15: 3 после B40.
      expect(added, 7);
      expect(store.workouts.where((w) => w.date == '2026-08-01'), isEmpty);
      expectDay(store, '2026-09-01', [exA], expectedWeights: [10.0]);
      expectDay(store, '2026-09-10', [exA, exB, exA],
          expectedWeights: [50.0, 60.0, 70.0]);
      expectDay(store, '2026-09-05', [exA], expectedWeights: [10.0]);
      expectDay(store, '2026-09-12', [exA, exB, exA],
          expectedWeights: [50.0, 60.0, 70.0]);
      expectDay(store, '2026-09-15', [exB, exA, exB, exA],
          expectedWeights: [40.0, 50.0, 60.0, 70.0]);
    });

    test(
        'addWorkoutsBatch (from-day): порядок позиций × пустая и занятая цели',
        () async {
      final store = await bootstrap();
      final exA = store.exercises[0].id;
      final exB = store.exercises[1].id;
      const emptyTarget = '2026-11-11';
      const occupiedTarget = '2026-11-12';
      await store.addWorkout(WorkoutEntry(
        id: 0, date: occupiedTarget, exerciseId: exB, sets: 3, reps: 10,
        weight: 40.0, order: 1,
      ));

      // Как строит WorkoutTable._showEntryDialog: даты снаружи, planned
      // внутри, у всех order: 0 — store назначает последовательно по дате.
      final planned = [(exA, 50.0), (exB, 60.0), (exA, 70.0)];
      final entries = <WorkoutEntry>[];
      for (final date in [emptyTarget, occupiedTarget]) {
        for (final (exId, weight) in planned) {
          entries.add(WorkoutEntry(
            id: 0, date: date, exerciseId: exId, sets: 3, reps: 10,
            weight: weight, order: 0,
          ));
        }
      }

      final added = await store.addWorkoutsBatch(entries);

      expect(added, 6);
      expectDay(store, emptyTarget, [exA, exB, exA],
          expectedWeights: [50.0, 60.0, 70.0]);
      expectDay(store, occupiedTarget, [exB, exA, exB, exA],
          expectedWeights: [40.0, 50.0, 60.0, 70.0]);
    });
  });

    group('workout tips', () {
    test('workoutTipsVisible == true для нового профиля без настроек', () async {
      final store = await bootstrap();
      expect(store.workoutTipsVisible, isTrue);
    });

    test('workoutTipsVisible == true при одном флаге', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      expect(store.workoutTipsVisible, isTrue);
    });

    test('workoutTipsVisible == false при обоих флагах', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();
      expect(store.workoutTipsVisible, isFalse);
    });

    test('геттер смотрит только на флаги, не на executed', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: true,
      ));
      // Флаги не установлены → геттер возвращает true.
      // Скрытие для опытных пользователей обеспечивает миграция,
      // а не сам геттер.
      expect(store.workoutTipsVisible, isTrue);
    });

    test('миграция устанавливает оба флага при наличии executed', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: true,
      ));

      // Симулируем перезапуск приложения.
      await store.reloadAll();

      expect(store.workoutTipsVisible, isFalse);
      final s = store.settings;
      expect(s, isNotNull);
      expect(s!.workoutTipsDoubleTapSeen, isTrue);
      expect(s.workoutTipsLongPressSeen, isTrue);
    });

    test('миграция не трогает профиль без executed', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: false,
      ));

      await store.reloadAll();

      // Флаги не установлены, плашка доступна.
      expect(store.workoutTipsVisible, isTrue);
    });

    test('миграция не трогает флаги, если один уже установлен', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: true,
      ));

      // Пользователь уже сделал двойной тап.
      await store.markDoubleTapSeen();
      expect(store.workoutTipsVisible, isTrue); // long press ещё нет

      await store.reloadAll();

      // Миграция не должна доставить long press флаг — это работа UI.
      expect(store.workoutTipsVisible, isTrue);
    });

    test('workoutTipsVisible == true если все записи невыполненные',
        () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-10',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: false,
      ));
      expect(store.workoutTipsVisible, isTrue);
    });

    test('markDoubleTapSeen не трогает второй флаг', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      final s = store.settings;
      expect(s, isNotNull);
      expect(s!.workoutTipsDoubleTapSeen, isTrue);
      expect(s.workoutTipsLongPressSeen, isFalse);
    });

    test('markLongPressSeen не трогает первый флаг', () async {
      final store = await bootstrap();
      await store.markLongPressSeen();
      final s = store.settings;
      expect(s!.workoutTipsDoubleTapSeen, isFalse);
      expect(s.workoutTipsLongPressSeen, isTrue);
    });

    test('dismissWorkoutTips ставит оба флага', () async {
      final store = await bootstrap();
      await store.dismissWorkoutTips();
      final s = store.settings;
      expect(s!.workoutTipsDoubleTapSeen, isTrue);
      expect(s.workoutTipsLongPressSeen, isTrue);
      expect(store.workoutTipsVisible, isFalse);
    });

    test('методы работают без предварительных настроек', () async {
      final store = await bootstrap();
      expect(store.settings, isNull);
      await store.markDoubleTapSeen();
      expect(store.settings, isNotNull);
    });

    test('флаги привязаны к профилю', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();
      expect(store.workoutTipsVisible, isFalse);

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      // У нового профиля нет настроек → плашка снова видна
      expect(store.workoutTipsVisible, isTrue);

      // Возвращаемся к первому — там флаги установлены
      final p1 = store.profiles.first.id;
      await store.switchProfile(p1);
      expect(store.workoutTipsVisible, isFalse);
    });

    test('patchSettings не затирает флаги подсказок', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      // Пользователь сохраняет настройки (например, меняет вес).
      await store.patchSettings(const SettingsPatch(weight: 80.0, age: 30));

      final s = store.settings;
      expect(s!.weight, 80.0);
      expect(s.workoutTipsDoubleTapSeen, isTrue);
      expect(s.workoutTipsLongPressSeen, isTrue);
      expect(store.workoutTipsVisible, isFalse);
    });

    test('clearSettings сбрасывает флаги подсказок', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();
      expect(store.workoutTipsVisible, isFalse);

      await store.clearSettings();
      expect(store.settings, isNull);
      expect(store.workoutTipsVisible, isTrue);
    });

    test('_migrateNegativeCaloriesIfNeeded обнуляет отрицательные, '
        'сохраняя profileId', () async {
      final store = await bootstrap();
      final profileIdBefore = store.currentProfileId;

      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-19',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        calories: -42.5,  // артефакт
      ));

      // С введением schemaVersion `init()` пропускает миграции, если
      // версия уже current. `reloadAll()` прогоняет их принудительно
      // (семантика после restore: восстановили старый файл — reloadAll
      // чинит). Раньше тест эмулировал «перезапуск» через второй
      // createForTesting, теперь это семантически некорректно.
      await store.reloadAll();

      expect(store.workouts, hasLength(1));
      expect(store.workouts.first.calories, 0.0);
      expect(store.workouts.first.profileId, profileIdBefore);

      // Повторный reloadAll — миграция идемпотентна, ничего не ломается.
      await store.reloadAll();
      expect(store.workouts, hasLength(1));
      expect(store.workouts.first.calories, 0.0);
      expect(store.workouts.first.profileId, profileIdBefore);
    });
  });

  group('saveChartFilterState', () {
    test('обновляет только флаги, не трогая defaultSets/defaultReps',
        () async {
      final store = await bootstrap();

      // Пользователь настроил нестандартные значения.
      await store.patchSettings(
        const SettingsPatch(defaultSets: 5, defaultReps: 8),
      );

      // Проверяем исходное состояние.
      expect(store.settings!.defaultSets, 5);
      expect(store.settings!.defaultReps, 8);

      // Пользователь переключил чипс на графике.
      await store.saveChartFilterState(
        showWeight: false,
        showSets: true,
        showReps: false,
        showTonnage: true,
        showOneRM: false,
        showFiveRM: false,
      );

      // defaultSets/defaultReps не изменились.
      expect(store.settings!.defaultSets, 5);
      expect(store.settings!.defaultReps, 8);
      expect(store.settings!.showSets, isTrue);
      expect(store.settings!.showTonnage, isTrue);
      expect(store.settings!.showWeight, isFalse);
    });

    test('работает, когда настроек у профиля ещё нет', () async {
      final store = await bootstrap();
      expect(store.settings, isNull);

      await store.saveChartFilterState(
        showWeight: true,
        showSets: false,
        showReps: false,
        showTonnage: false,
        showOneRM: false,
        showFiveRM: false,
      );

      expect(store.settings, isNotNull);
      expect(store.settings!.defaultSets, 3);  // дефолт
      expect(store.settings!.defaultReps, 12);
    });

    test('не сбрасывает флаги подсказок журнала', () async {
      final store = await bootstrap();
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await store.saveChartFilterState(
        showWeight: false,
        showSets: false,
        showReps: false,
        showTonnage: false,
        showOneRM: false,
        showFiveRM: false,
      );

      expect(store.settings!.workoutTipsDoubleTapSeen, isTrue);
      expect(store.settings!.workoutTipsLongPressSeen, isTrue);
    });
  });

  // ==================== Каскадные удаления ====================

  group('deleteExercise', () {
    test('удаляет упражнение из дней, журнала и справочника', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises[0].id;
      final otherExerciseId = store.exercises[1].id;

      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'Day',
        exercises: [
          pe(exerciseId),
          pe(otherExerciseId),
        ],
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: otherExerciseId,
        sets: 4, reps: 8, weight: 60.0,
      ));

      await store.deleteExercise(exerciseId);

      expect(store.exercises.any((e) => e.id == exerciseId), isFalse);
      expect(store.workouts.length, 1);
      expect(store.workouts.first.exerciseId, otherExerciseId);
      expect(store.trainingDays.length, 1);
      expect(store.trainingDays.first.exercises.length, 1);
      expect(store.trainingDays.first.exercises.first.exerciseId,
          otherExerciseId);
    });

    test('без связей — просто удаляет из справочника', () async {
      final store = await bootstrap();
      final newId = await store.addExercise(
          ExerciseEntry(id: 0, name: 'Новое'));
      final before = store.exercises.length;

      await store.deleteExercise(newId);

      expect(store.exercises.length, before - 1);
      expect(store.exercises.any((e) => e.id == newId), isFalse);
    });

    test('удаляет ссылки во всех профилях', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      // Первый профиль
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));

      // Второй профиль
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));

      await store.deleteExercise(exerciseId);

      // Ни в первом, ни во втором профиле записей с этим упражнением нет.
      await store.reloadAll();
      await store.switchProfile(store.profiles.first.id);
      expect(store.workouts, isEmpty);
      await store.switchProfile(p2);
      expect(store.workouts, isEmpty);
    });
  });

  group('deleteCategory', () {
    test('обнуляет categoryId у упражнений', () async {
      final store = await bootstrap();
      final catId = await store.addCategory(
          CategoryEntry(id: 0, name: 'Тест', cardio: 1));
      final exId = await store.addExercise(
          ExerciseEntry(id: 0, name: 'Упр', categoryId: catId));

      expect(
        store.exercises.firstWhere((e) => e.id == exId).categoryId,
        catId,
      );

      await store.deleteCategory(catId);

      expect(store.categories.any((c) => c.id == catId), isFalse);
      expect(
        store.exercises.firstWhere((e) => e.id == exId).categoryId,
        0,
      );
    });
  });

  group('deleteDayCategory', () {
    test('обнуляет categoryId, сохраняя profileId и comment', () async {
      final store = await bootstrap();
      final dcId = await store.addDayCategory(
          DayCategoryEntry(id: 0, name: 'Push'));
      final profileId = store.currentProfileId;

      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day', exercises: [],
        categoryId: dcId, comment: 'test comment',
      ));
      final dayId = store.trainingDays.first.id;

      await store.deleteDayCategory(dcId);

      expect(store.dayCategories.any((c) => c.id == dcId), isFalse);
      final day = store.trainingDays.firstWhere((d) => d.id == dayId);
      expect(day.categoryId, 0);
      expect(day.profileId, profileId);
      expect(day.comment, 'test comment');
    });
  });

  group('deleteMeasurementCategory', () {
    test('каскадно удаляет связанные измерения', () async {
      final store = await bootstrap();
      final mcId = await store.addMeasurementCategory(
          MeasurementCategoryEntry(id: 0, name: 'Бицепс'));
      final otherMcId = store.measurementCategories.first.id;

      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: mcId, value: 30.0, date: '2026-09-19',
      ));
      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: mcId, value: 31.0, date: '2026-09-20',
      ));
      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: otherMcId, value: 80.0, date: '2026-09-19',
      ));
      expect(store.measurements.length, 3);

      await store.deleteMeasurementCategory(mcId);

      expect(store.measurementCategories.any((c) => c.id == mcId), isFalse);
      expect(store.measurements.length, 1);
      expect(store.measurements.first.categoryId, otherMcId);
    });

    test('порядок каскада: deleteAll(измерения) раньше deleteEntry(категория)',
        () async {
      // Без этого теста порядок вернётся при первом рефакторинге:
      // на JSON он безвреден, на SQLite (Watchlist) — нет.
      final log = <String>[];
      final measurementRepo = RecordingRepository<MeasurementEntry>(
        entries: [
          MeasurementEntry(
              id: 10, categoryId: 1, value: 30.0, date: '2026-09-19'),
          MeasurementEntry(
              id: 11, categoryId: 1, value: 31.0, date: '2026-09-20'),
          MeasurementEntry(
              id: 12, categoryId: 2, value: 80.0, date: '2026-09-19'),
        ],
        log: log,
        label: 'measurements',
      );
      final categoryRepo = RecordingRepository<MeasurementCategoryEntry>(
        entries: [
          MeasurementCategoryEntry(id: 1, name: 'Бицепс'),
          MeasurementCategoryEntry(id: 2, name: 'Грудь'),
        ],
        log: log,
        label: 'categories',
      );
      final store = AppDataStore.withManagers(
        exerciseManager: FakeRepository<ExerciseEntry>(),
        categoryManager: FakeRepository<CategoryEntry>(),
        trainingDayManager: FakeRepository<TrainingDayEntry>(),
        workoutManager: FakeRepository<WorkoutEntry>(),
        settingsManager: FakeRepository<SettingsEntry>(),
        measurementCategoryManager: categoryRepo,
        measurementManager: measurementRepo,
        dayCategoryManager: FakeRepository<DayCategoryEntry>(),
        profileManager: FakeRepository<ProfileEntry>(
          entries: [ProfileEntry(id: 1, name: 'Основной')],
        ),
        appStateManager: FakeRepository<AppState>(),
        initialProfileId: 1,
      );
      // `withManagers` не вызывает init(): кэши наполняем явно.
      await store.refreshMeasurementCategories();
      await store.refreshMeasurements();

      await store.deleteMeasurementCategory(1);

      expect(log, contains('measurements.deleteAll(10,11)'),
          reason: 'вычислено ДО удаления категории');
      expect(
        log.indexOf('measurements.deleteAll(10,11)'),
        lessThan(log.indexOf('categories.deleteEntry(1)')),
        reason: 'категория удаляется последней (безопасно при переходе '
            'на SQLite с FK)',
      );
    });
  });

  group('deleteProfile — расширенные каскады', () {
    test('каскадно удаляет данные только удаляемого профиля', () async {
      final store = await bootstrap();
      final p1 = store.currentProfileId;

      // Данные первого профиля
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));

      // Второй профиль
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);

      // Наполняем второй профиль всеми типами сущностей
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day2', exercises: [],
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-20',
        exerciseId: store.exercises.first.id,
        sets: 5, reps: 5, weight: 80.0,
      ));
      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: store.measurementCategories.first.id,
        value: 80.0, date: '2026-09-19',
      ));
      await store.patchSettings(const SettingsPatch(weight: 80.0));

      expect(store.trainingDays.length, 1);
      expect(store.workouts.length, 1);
      expect(store.measurements.length, 1);
      expect(store.settings, isNotNull);

      await store.deleteProfile(p2);

      // Данные второго профиля удалены
      expect(store.profiles.length, 1);
      expect(store.currentProfileId, p1);
      expect(store.trainingDays, isEmpty);
      expect(store.workouts, hasLength(1)); 
      expect(store.measurements, isEmpty);
      expect(store.settings, isNull);

      // p2-workout должен исчезнуть с диска — иначе фильтр p1 его прячет
      final workoutsJson =
          await File('${tempDir.path}/workouts.json').readAsString();
      final decoded = jsonDecode(workoutsJson) as List;
      expect(decoded.length, 1,
          reason: 'p2 workout must be deleted from disk');

      expect(store.workouts.first.profileId, p1);

      // Данные первого — на месте
      await store.switchProfile(p1);
      expect(store.workouts.length, 1);
    });

    test('удаляет файл иконки профиля', () async {
      final store = await bootstrap();
      
      // Создаём подпапку icons и файл внутри неё (как в реальном приложении)
      final iconsDir = Directory('${tempDir.path}/icons');
      await iconsDir.create();
      
      final iconFile = File('${iconsDir.path}/icon_test.png');
      await iconFile.writeAsBytes([1, 2, 3]);
      expect(await iconFile.exists(), isTrue);

      await store.addProfile(ProfileEntry(
        id: 0, name: 'Второй', iconPath: iconFile.path,
      ));
      final p2 = store.profiles.last.id;

      await store.deleteProfile(p2);

      expect(await iconFile.exists(), isFalse);
    });
  });

  // ==================== Счётчики ====================

  group('countWorkoutsForExercise', () {
    test('возвращает 0, если связей нет', () async {
      final store = await bootstrap();
      expect(store.countWorkoutsForExercise(store.exercises.first.id), 0);
    });

    test('считает по всем профилям', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(store.profiles.last.id);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19', exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 50.0,
      ));

      expect(store.countWorkoutsForExercise(exerciseId), 2);
    });
  });

  group('countTrainingDaysForExercise', () {
    test('считает дни, а не вхождения', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises[0].id;
      final otherId = store.exercises[1].id;

      // День 1: два вхождения exerciseId
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day1',
        exercises: [
          pe(exerciseId),
          pe(exerciseId),
        ],
      ));
      // День 2: exerciseId + other
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day2',
        exercises: [
          pe(exerciseId),
          pe(otherId),
        ],
      ));
      // День 3: без exerciseId
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day3', exercises: [],
      ));

      expect(store.countTrainingDaysForExercise(exerciseId), 2);
    });

    test('считает по всем профилям', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;

      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day1',
        exercises: [
          pe(exerciseId),
        ],
      ));

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(store.profiles.last.id);
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day2',
        exercises: [
          pe(exerciseId),
        ],
      ));

      expect(store.countTrainingDaysForExercise(exerciseId), 2);
    });
  });

  // ==================== Восстановление после Undo ====================

  group('restore', () {
    test('restoreMeasurement сохраняет id и все поля', () async {
      final store = await bootstrap();
      final catId = store.measurementCategories.first.id;

      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: catId, value: 80.0,
        date: '2026-09-19', comment: 'test',
      ));
      final original = store.measurements.first;
      final originalId = original.id;

      await store.deleteMeasurement(originalId);
      expect(store.measurements, isEmpty);

      await store.restoreMeasurement(original);

      expect(store.measurements.length, 1);
      expect(store.measurements.first.id, originalId);
      expect(store.measurements.first.categoryId, catId);
      expect(store.measurements.first.value, 80.0);
      expect(store.measurements.first.comment, 'test');
    });

    test('restoreTrainingDay сохраняет id и вложенные exercises', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;
      final dcId = await store.addDayCategory(
          DayCategoryEntry(id: 0, name: 'Push'));

      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day',
        exercises: [
          pe(exerciseId),
        ],
        categoryId: dcId,
        comment: 'test',
      ));
      final original = store.trainingDays.first;
      final originalId = original.id;

      await store.deleteTrainingDay(originalId);
      expect(store.trainingDays, isEmpty);

      await store.restoreTrainingDay(original);

      expect(store.trainingDays.length, 1);
      final restored = store.trainingDays.first;
      expect(restored.id, originalId);
      expect(restored.name, 'Day');
      expect(restored.exercises.length, 1);
      expect(restored.exercises.first.exerciseId, exerciseId);
      expect(restored.categoryId, dcId);
      expect(restored.comment, 'test');
      expect(restored.profileId, store.currentProfileId);
    });

    test('deleteMeasurement удаляет запись', () async {
      final store = await bootstrap();
      await store.addMeasurement(MeasurementEntry(
        id: 0, categoryId: store.measurementCategories.first.id,
        value: 80.0, date: '2026-09-19',
      ));
      expect(store.measurements.length, 1);

      await store.deleteMeasurement(store.measurements.first.id);
      expect(store.measurements, isEmpty);
    });

    test('restoreWorkout сохраняет id и прогресс по подходам (Undo)',
        () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        completedSets: 2,
      ));
      final original = store.workouts.first;
      final originalId = original.id;

      await store.deleteWorkout(originalId);
      expect(store.workouts, isEmpty);

      await store.restoreWorkout(original);

      expect(store.workouts.length, 1);
      final restored = store.workouts.single;
      expect(restored.id, originalId);
      expect(restored.completedSets, 2);
      expect(restored.isExec, isFalse);
      expect(restored.sets, 3);
    });
  });

  // ==================== Batch: DataManager ====================

  group('DataManager.addAll/updateAll/deleteAll', () {
    test('addAll назначает последовательные id и делает одну запись', () async {
      final dm = DataManager<WorkoutEntry>('t_addall.json', WorkoutEntry.fromMap);
      await dm.init();
      final savesBefore = DataManager.saveDataCallCount;

      final ids = await dm.addAll([
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 1,
            sets: 3, reps: 10, weight: 50.0),
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 2,
            sets: 3, reps: 10, weight: 50.0),
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 3,
            sets: 3, reps: 10, weight: 50.0),
      ]);

      expect(ids, [1, 2, 3]);
      expect(dm.getAllEntries().length, 3);
      expect(DataManager.saveDataCallCount, savesBefore + 1,
          reason: 'batch addAll must write file once, not per entry');
    });

    test('addAll([]) — no-op, без записи', () async {
      final dm = DataManager<WorkoutEntry>('t_addall_empty.json', WorkoutEntry.fromMap);
      await dm.init();
      final savesBefore = DataManager.saveDataCallCount;

      final ids = await dm.addAll([]);

      expect(ids, isEmpty);
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('updateAll обновляет и пишет один раз', () async {
      final dm = DataManager<WorkoutEntry>('t_updateall.json', WorkoutEntry.fromMap);
      await dm.init();
      final ids = await dm.addAll([
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 1,
            sets: 3, reps: 10, weight: 50.0),
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 2,
            sets: 3, reps: 10, weight: 50.0),
      ]);
      final savesBefore = DataManager.saveDataCallCount;

      await dm.updateAll({
        ids[0]: WorkoutEntry(
            id: ids[0], date: '2026-09-19', exerciseId: 1,
            sets: 5, reps: 5, weight: 80.0),
        ids[1]: WorkoutEntry(
            id: ids[1], date: '2026-09-19', exerciseId: 2,
            sets: 4, reps: 8, weight: 60.0),
      });

      expect(dm.getAllEntries()[0].weight, 80.0);
      expect(dm.getAllEntries()[1].weight, 60.0);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });

    test('updateAll c несуществующими id — пропускает, без записи', () async {
      final dm = DataManager<WorkoutEntry>('t_updateall_missing.json', WorkoutEntry.fromMap);
      await dm.init();
      final savesBefore = DataManager.saveDataCallCount;

      await dm.updateAll({
        999: WorkoutEntry(
            id: 999, date: '2026-09-19', exerciseId: 1,
            sets: 3, reps: 10, weight: 50.0),
      });

      expect(dm.getAllEntries(), isEmpty);
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('deleteAll удаляет и пишет один раз', () async {
      final dm = DataManager<WorkoutEntry>('t_deleteall.json', WorkoutEntry.fromMap);
      await dm.init();
      final ids = await dm.addAll([
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 1,
            sets: 3, reps: 10, weight: 50.0),
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 2,
            sets: 3, reps: 10, weight: 50.0),
        WorkoutEntry(
            id: 0, date: '2026-09-19', exerciseId: 3,
            sets: 3, reps: 10, weight: 50.0),
      ]);
      final savesBefore = DataManager.saveDataCallCount;

      await dm.deleteAll([ids[0], ids[2]]);

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries()[0].id, ids[1]);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });

    test('deleteAll([]) — no-op, без записи', () async {
      final dm = DataManager<WorkoutEntry>('t_deleteall_empty.json', WorkoutEntry.fromMap);
      await dm.init();
      final savesBefore = DataManager.saveDataCallCount;

      await dm.deleteAll([]);

      expect(DataManager.saveDataCallCount, savesBefore);
    });
  });

  // ==================== Batch: AppDataStore ====================

  group('bulkDeleteWorkouts', () {
    test('удаляет все записи и вызывает notifyListeners один раз', () async {
      final store = await bootstrap();
      for (int i = 0; i < 5; i++) {
        await store.addWorkout(WorkoutEntry(
          id: 0, date: '2026-09-${10 + i}',
          exerciseId: store.exercises.first.id,
          sets: 3, reps: 10, weight: 50.0, order: i + 1,
        ));
      }
      final ids = store.workouts.map((w) => w.id).toList();
      expect(ids.length, 5);

      int listenerCalls = 0;
      void listener() => listenerCalls++;
      store.addListener(listener);

      await store.bulkDeleteWorkouts(ids);

      expect(store.workouts, isEmpty);
      expect(listenerCalls, 1,
          reason: 'bulk delete must notify once, not N times');

      store.removeListener(listener);
    });

    test('пустой список — no-op, без notifyListeners', () async {
      final store = await bootstrap();
      int listenerCalls = 0;
      void listener() => listenerCalls++;
      store.addListener(listener);

      await store.bulkDeleteWorkouts([]);

      expect(listenerCalls, 0);
      store.removeListener(listener);
    });

    test('ошибка _saveData — память, кэш, версия и диск не меняются',
        () async {
      final store = await bootstrap();
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[0].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[1].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
      ]);
      final before = store.workouts.map((w) => w.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/workouts.json')
          .readAsString();
      final versionBefore = store.workoutsVersion;
      final blocker = Directory('${tempDir.path}/workouts.json.tmp');
      await blocker.create();
      try {
        await expectLater(
          store.bulkDeleteWorkouts(store.workouts.map((w) => w.id).toList()),
          throwsA(isA<RepositoryIoException>()),
        );
      } finally {
        await blocker.delete(recursive: true);
      }

      expect(store.workouts.map((w) => w.toMap()).toList(), before);
      expect(store.workoutsVersion, versionBefore);
      expect(
        await File('${tempDir.path}/workouts.json').readAsString(),
        beforeDisk,
      );

      // После снятия блокировки store сохраняет работоспособность.
      await store.deleteWorkout(store.workouts.first.id);
      expect(store.workouts.length, 1);
    });
  });

  group('bulkDeleteMeasurements', () {
    test('удаляет все записи и вызывает notifyListeners один раз', () async {
      final store = await bootstrap();
      for (int i = 0; i < 3; i++) {
        await store.addMeasurement(MeasurementEntry(
          id: 0, categoryId: store.measurementCategories.first.id,
          value: 80.0 + i, date: '2026-09-1$i',
        ));
      }
      final ids = store.measurements.map((m) => m.id).toList();

      int listenerCalls = 0;
      void listener() => listenerCalls++;
      store.addListener(listener);

      await store.bulkDeleteMeasurements(ids);

      expect(store.measurements, isEmpty);
      expect(listenerCalls, 1);
      store.removeListener(listener);
    });
  });

  group('bulkDeleteTrainingDays', () {
    test('удаляет все записи и вызывает notifyListeners один раз', () async {
      final store = await bootstrap();
      for (int i = 0; i < 3; i++) {
        await store.addTrainingDay(TrainingDayEntry(
          id: 0, name: 'Day$i', exercises: [],
        ));
      }
      final ids = store.trainingDays.map((d) => d.id).toList();

      int listenerCalls = 0;
      void listener() => listenerCalls++;
      store.addListener(listener);

      await store.bulkDeleteTrainingDays(ids);

      expect(store.trainingDays, isEmpty);
      expect(listenerCalls, 1);
      store.removeListener(listener);
    });
  });

  // ==================== Первый запуск: батчинг записей ====================

  group('первый запуск — батчинг', () {
    test('пишет в файлы < 10 раз (было ~44)', () async {
      await bootstrap();
      // До рефакторинга: 7 + 32 + 15 + 1 + 1 = 56 записей.
      // После: ~5–6 (по одной на файл + app_state).
      expect(DataManager.saveDataCallCount, lessThan(10),
          reason: 'first launch must batch writes, not per-entry');
    });
  });

  // ==================== Версии ====================

  group('счётчики версий', () {
    test('addWorkout инкрементирует workoutsVersion', () async {
      final store = await bootstrap();
      final before = store.workoutsVersion;
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));
      expect(store.workoutsVersion, before + 1);
    });

    test('bulkDeleteWorkouts инкрементирует workoutsVersion один раз',
        () async {
      final store = await bootstrap();
      for (int i = 0; i < 3; i++) {
        await store.addWorkout(WorkoutEntry(
          id: 0, date: '2026-09-1$i',
          exerciseId: store.exercises.first.id,
          sets: 3, reps: 10, weight: 50.0, order: i + 1,
        ));
      }
      final before = store.workoutsVersion;
      final ids = store.workouts.map((w) => w.id).toList();
      await store.bulkDeleteWorkouts(ids);
      expect(store.workoutsVersion, before + 1,
          reason: 'bulk delete must notify once, not per entry');
    });

    test('switchProfile не инкрементирует workoutsVersion', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0,
      ));
      final before = store.workoutsVersion;

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(store.profiles.last.id);

      // workouts не менялись — версия та же, прогресс-экран пропустит
      // пересчёт.
      expect(store.workoutsVersion, before);
    });

    test('patchSettings инкрементирует settingsVersion', () async {
      final store = await bootstrap();
      final before = store.settingsVersion;
      await store.patchSettings(const SettingsPatch(weight: 80.0));
      expect(store.settingsVersion, before + 1);
    });

    test('reloadAll инкрементирует все версии', () async {
      final store = await bootstrap();
      final snapshots = {
        'workouts': store.workoutsVersion,
        'exercises': store.exercisesVersion,
        'categories': store.categoriesVersion,
        'settings': store.settingsVersion,
      };

      await store.reloadAll();

      expect(store.workoutsVersion, greaterThan(snapshots['workouts']!));
      expect(store.exercisesVersion, greaterThan(snapshots['exercises']!));
      expect(store.categoriesVersion, greaterThan(snapshots['categories']!));
      expect(store.settingsVersion, greaterThan(snapshots['settings']!));
    });
  });

  // ==================== Миграция order ====================

  group('_migrateOldOrdersIfNeeded', () {
    test('приводит order к 1..N в пределах (profileId, date)', () async {
      final store = await bootstrap();
      // Добавляем записи с order = 0 (старый формат).
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[1].id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-20',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));

      await store.reloadAll();

      final sept19 = store.workouts
          .where((w) => w.date == '2026-09-19')
          .toList()
        ..sort((a, b) => a.order.compareTo(b.order));
      final sept20 = store.workouts
          .where((w) => w.date == '2026-09-20')
          .toList();

      expect(sept19.map((w) => w.order), [1, 2]);
      expect(sept20.single.order, 1);
    });

    test('идемпотентна — повторный reloadAll не меняет order', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises.first.id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));

      await store.reloadAll();
      final order1 = store.workouts.single.order;

      await store.reloadAll();
      expect(store.workouts.single.order, order1);
    });

    test('разные профили — независимые нумерации', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(store.profiles.last.id);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[1].id,
        sets: 3, reps: 10, weight: 50.0, order: 0,
      ));

      await store.reloadAll();

      // Профиль 1: 1 запись, order = 1.
      await store.switchProfile(store.profiles.first.id);
      expect(store.workouts.single.order, 1);

      // Профиль 2: 2 записи, order = 1, 2.
      await store.switchProfile(store.profiles.last.id);
      final orders = store.workouts.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2]);
    });
  });

  // ==================== schemaVersion ====================

  group('schemaVersion', () {
    test('первый init выставляет currentSchemaVersion', () async {
      final store = await bootstrap();
      // Не читаем app_state.json напрямую: тест не должен зависеть
      // от файловой системы больше, чем нужно. `schemaVersion` —
      // публичный геттер, показывает то же значение.
      expect(store.schemaVersion, AppState.currentSchemaVersion);
    });

    test('старый app_state без schemaVersion — миграции прогоняются, '
        'schemaVersion обновляется', () async {
      // Имитируем файл старой версии: schemaVersion нет.
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1}]',
        'workouts.json':
            '[{"id":1,"profileId":1,"date":"2026-09-19","exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
            '"isExtra":false,"isExec":false,"order":0,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      });

      // Миграция _migrateOldOrdersIfNeeded сработала: order = 1.
      expect(store.workouts.single.order, 1);

      // schemaVersion обновилась.
      final content =
          await File('${tempDir.path}/app_state.json').readAsString();
      final decoded =
          (jsonDecode(content) as List).first as Map<String, dynamic>;
      expect(decoded['schemaVersion'], AppState.currentSchemaVersion);
    });

    test('повторный init пропускает миграции', () async {
      // Первый прогон — миграции, запись.
      final store1 = await bootstrap();
      // Испортим order на диске в обход DataManager, чтобы имитировать
      // «некорректные данные, которые миграция должна была бы починить».
      // При пропуске миграций order останется 0.
      final workoutsFile = File('${tempDir.path}/workouts.json');
      await workoutsFile.writeAsString(
        '[{"id":1,"profileId":${store1.currentProfileId},'
        '"date":"2026-09-19","exerciseId":${store1.exercises.first.id},'
        '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
        '"isExtra":false,"isExec":false,"order":0,'
        '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      );

      // Второй init — schemaVersion уже current, миграции пропускаются.
      final store2 = await AppDataStore.createForTesting();
      expect(store2.workouts.single.order, 0,
          reason: 'init must skip migrations when schemaVersion == current');
    });

    test('reloadAll прогоняет миграции force, даже если current', () async {
      final store = await bootstrap();
      expect(store.workouts, isEmpty);

      // Портим order в обход DataManager.
      await File('${tempDir.path}/workouts.json').writeAsString(
        '[{"id":1,"profileId":${store.currentProfileId},'
        '"date":"2026-09-19","exerciseId":${store.exercises.first.id},'
        '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
        '"isExtra":false,"isExec":false,"order":0,'
        '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      );

      await store.reloadAll();
      expect(store.workouts.single.order, 1,
          reason: 'reloadAll must force migrations (restore safety)');
    });

    // ---- P3-1: future schemaVersion не понижается ----

    const futureWorkout = '[{"id":1,"profileId":1,"date":"2026-09-19",'
        '"exerciseId":1,"sets":3,"reps":10,"weight":50.0,'
        '"calories":0.0,"isExtra":false,"isExec":false,"order":0,'
        '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]';

    Map<String, String> futurePreFiles(int futureVersion) => {
          'app_state.json':
              '[{"id":1,"currentProfileId":1,"schemaVersion":$futureVersion}]',
          // Непустые профили обязательны: иначе _populateIfNeeded создаст
          // дефолтный профиль и перезапишет app_state (тест упал бы не
          // по той причине).
          'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
          'workouts.json': futureWorkout,
        };

    test('A: future schemaVersion → миграции пропущены, order не тронут, '
        'версия и app_state сохранены', () async {
      final futureVersion = AppState.currentSchemaVersion + 1;
      final store = await bootstrap(preFiles: futurePreFiles(futureVersion));

      expect(store.schemaVersion, futureVersion);
      expect(store.workouts.single.order, 0,
          reason: 'миграция order не должна запускаться');

      final content =
          await File('${tempDir.path}/app_state.json').readAsString();
      final decoded =
          (jsonDecode(content) as List).first as Map<String, dynamic>;
      expect(decoded['schemaVersion'], futureVersion,
          reason: 'метка версии не понижается');
    });

    test('B: future schemaVersion + reloadAll (force) → миграции '
        'пропущены, версия 2', () async {
      final futureVersion = AppState.currentSchemaVersion + 1;
      final store = await bootstrap(preFiles: futurePreFiles(futureVersion));

      await store.reloadAll();

      expect(store.schemaVersion, futureVersion);
      expect(store.workouts.single.order, 0);
      final content =
          await File('${tempDir.path}/app_state.json').readAsString();
      final decoded =
          (jsonDecode(content) as List).first as Map<String, dynamic>;
      expect(decoded['schemaVersion'], futureVersion);
    });
  });

    // ==================== DataManager._loadData — устойчивость ====================

  group('DataManager._loadData — устойчивость', () {
    test('битая запись пропускается, skippedCount считает', () async {
      await File('${tempDir.path}/skip.json').writeAsString(
        '[{"id":1,"profileId":1,"date":"2026-09-19","exerciseId":1,'
        '"sets":3,"reps":10,"weight":50.0},'
        '{"id":2,"profileId":1,"exerciseId":1,'
        '"sets":3,"reps":10,"weight":50.0}]', // без date
      );

      final dm = DataManager<WorkoutEntry>(
        'skip.json',
        WorkoutEntry.fromMap,
      );
      await dm.init();

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.id, 1);
      expect(dm.skippedCount, 1);
    });

    test('sets="3" (числовая строка) парсится, не пропускается', () async {
      await File('${tempDir.path}/str.json').writeAsString(
        '[{"id":1,"profileId":1,"date":"2026-09-19","exerciseId":1,'
        '"sets":"3","reps":"10","weight":"50.5"}]',
      );

      final dm = DataManager<WorkoutEntry>(
        'str.json',
        WorkoutEntry.fromMap,
      );
      await dm.init();

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.sets, 3);
      expect(dm.getAllEntries().first.weight, 50.5);
      expect(dm.skippedCount, 0);
    });
  });

    // ==================== устойчивость fromMap (интеграция) ====================

  group('устойчивость fromMap (интеграция)', () {
    test('workout без date пропускается, остальные загружаются', () async {
      final store = await bootstrap(preFiles: {
        'workouts.json':
            '[{"id":1,"profileId":1,"date":"2026-09-19","exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0},'
            '{"id":2,"profileId":1,"exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0}]',
      });

      expect(store.workouts.length, 1);
      expect(store.workouts.first.id, 1);
    });

    test('workout с date="garbage" пропускается', () async {
      final store = await bootstrap(preFiles: {
        'workouts.json':
            '[{"id":1,"profileId":1,"date":"garbage","exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0}]',
      });

      expect(store.workouts, isEmpty);
    });

    test('trainingday с одним битым PlannedExercise сохраняет день',
        () async {
      final store = await bootstrap(preFiles: {
        'trainingday.json':
            '[{"id":1,"profileId":1,"name":"Day","categoryId":0,"comment":"",'
            '"exercises":['
            '{"exerciseId":1,"sets":3,"reps":10,"weight":50.0,"position":0},'
            '"garbage"'
            ']}]',
      });

      expect(store.trainingDays.length, 1);
      expect(store.trainingDays.first.exercises.length, 1);
      expect(store.trainingDays.first.exercises.first.exerciseId, 1);
    });
  });

    group('patchSettings — сохранение themeMode', () {
    test('частичный патч (без themeMode) не затирает тему', () async {
      final store = await AppDataStore.createForTesting();

      // Пользователь выбрал «Тёмную» и сохранил.
      await store.patchSettings(const SettingsPatch(
        themeMode: 'dark',
        weight: 80,
        defaultSets: 3,
        defaultReps: 10,
      ));
      expect(store.settings!.themeMode, 'dark');

      // Другой код меняет только вес — без themeMode в патче.
      await store.patchSettings(const SettingsPatch(weight: 85));

      // Тема должна сохраниться, а не сброситься на 'system'.
      expect(store.settings!.themeMode, 'dark');
      expect(store.settings!.weight, 85);
    });

    test('явное переключение темы через SettingsScreen-путь работает',
        () async {
      final store = await AppDataStore.createForTesting();

      await store.patchSettings(const SettingsPatch(
        themeMode: 'dark',
        weight: 80,
        defaultSets: 3,
        defaultReps: 10,
      ));
      expect(store.settings!.themeMode, 'dark');

      // Production-сценарий: SettingsScreen собирает `SettingsPatch`
      // из полей формы и передаёт `themeMode: 'system'` явно — выбор
      // «Системная» применяется без preserve-флагов.
      await store.patchSettings(const SettingsPatch(themeMode: 'system'));

      // Пользователь явно выбрал «Системную» — она и должна сохраниться.
      expect(store.settings!.themeMode, 'system');
    });
  });

  group('patchSettings — immutability', () {
    test('themeMode применяется, когда записи ещё нет', () async {
      final store = await AppDataStore.createForTesting();
      await store.patchSettings(const SettingsPatch(themeMode: 'dark'));
      expect(store.settings!.themeMode, 'dark');
    });

    test('явный themeMode «system» применяется', () async {
      final store = await AppDataStore.createForTesting();
      await store.patchSettings(const SettingsPatch(themeMode: 'dark'));
      await store.patchSettings(
        const SettingsPatch(themeMode: 'system', weight: 80.0),
      );
      expect(store.settings!.themeMode, 'system');
      expect(store.settings!.weight, 80.0);
    });

    test('полный seed + частичный патч сохраняет все поля', () async {
      final store = await AppDataStore.createForTesting();
      await store.patchSettings(SettingsPatch.fromEntry(SettingsEntry(
        id: 0,
        gender: 'male',
        age: 30,
        weight: 80.0,
        height: 180.0,
        themeMode: 'dark',
        restDurationSeconds: 120,
        defaultSets: 3,
        defaultReps: 12,
      )));
      await store.patchSettings(const SettingsPatch(weight: 85.0));
      expect(store.settings!.gender, 'male');
      expect(store.settings!.age, 30);
      expect(store.settings!.weight, 85.0);
      expect(store.settings!.height, 180.0);
      expect(store.settings!.themeMode, 'dark');
      expect(store.settings!.restDurationSeconds, 120);
    });
  });

    group('addProfile / addWorkout возвращают id', () {
    test('addProfile возвращает id созданного профиля', () async {
      final store = await AppDataStore.createForTesting();
      final id = await store.addProfile(ProfileEntry(id: 0, name: 'Тестовый'));
      expect(id, greaterThan(0));
      expect(
        store.profiles.any((p) => p.id == id && p.name == 'Тестовый'),
        isTrue,
      );
    });

    test('addWorkout возвращает id созданной записи', () async {
      final store = await AppDataStore.createForTesting();
      final id = await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-10-20',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50,
      ));
      expect(id, greaterThan(0));
      expect(store.workouts.any((w) => w.id == id), isTrue);
    });
  });

    // ═══════════════════════════════════════════════════════════════
  // repeatSelectedWorkouts
  // ═══════════════════════════════════════════════════════════════
  group('repeatSelectedWorkouts', () {
    late AppDataStore store;
    late Directory tempDir;

    setUpAll(() async {
      // Идемпотентно: если внешний setUpAll уже вызвал — повторный
      // вызов не ломает.
      await initializeDateFormatting('ru', null);
    });

    setUp(() async {
      DataManager.saveDataCallCount = 0;
      DataManager.persistChanges = false;
      tempDir = await Directory.systemTemp
          .createTemp('drblackfit_repeat_selected_');
      DataManager.directoryProvider = () async => tempDir;
      store = await AppDataStore.createForTesting();
    });

    tearDown(() async {
      DataManager.persistChanges = true;
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    /// Хелпер: добавить запись журнала с явными полями.
    /// `profileId == -1` → `addWorkout` подставит `currentProfileId`.
    Future<int> seed({
      required String date,
      required int order,
      int exerciseId = 1,
      bool isExec = false,
      int profileId = -1,
      int sets = 3,
      int reps = 10,
      double weight = 50.0,
      double calories = 0.0,
      double targetWeight = 0.0,
      int intensity = 0,
      int duration = 0,
      String comment = '',
      bool isExtra = false,
      int completedSets = 0,
    }) =>
        store.addWorkout(WorkoutEntry(
          id: 0,
          profileId: profileId,
          date: date,
          exerciseId: exerciseId,
          sets: sets,
          reps: reps,
          weight: weight,
          calories: calories,
          isExtra: isExtra,
          isExec: isExec,
          order: order,
          completedSets: completedSets,
          targetWeight: targetWeight,
          intensity: intensity,
          duration: duration,
          comment: comment,
        ));

    /// Копии (все записи текущего профиля) на указанную дату,
    /// отсортированные по `order`.
    List<WorkoutEntry> copiesOn(String date) =>
        store.workouts.where((w) => w.date == date).toList()
          ..sort((a, b) => a.order.compareTo(b.order));

    test('D13: N копий — одна запись файла и один notify', () async {
      DataManager.persistChanges = true;
      try {
        final srcIds = <int>[];
        for (var i = 0; i < 3; i++) {
          srcIds.add(await seed(
            date: '2026-01-01', order: i + 1, exerciseId: i + 1,
          ));
        }
        final savesBefore = DataManager.saveDataCallCount;
        final versionBefore = store.workoutsVersion;

        final added = await store.repeatSelectedWorkouts(
          srcIds,
          targetDate: DateTime(2026, 2, 1),
        );

        expect(added, 3);
        expect(DataManager.saveDataCallCount, savesBefore + 1);
        expect(store.workoutsVersion, versionBefore + 1);
      } finally {
        DataManager.persistChanges = false;
      }
    });

    // ── Группа A — граничные (no-op) ────────────────────────────

    test('A1: пустой workoutIds → 0, workoutsVersion не растёт',
        () async {
      final before = store.workoutsVersion;
      expect(await store.repeatSelectedWorkouts([]), 0);
      expect(store.workoutsVersion, before);
    });

    test('A2: только несуществующие id → 0, workoutsVersion не растёт',
        () async {
      final before = store.workoutsVersion;
      expect(await store.repeatSelectedWorkouts([9999, 10000]), 0);
      expect(store.workoutsVersion, before);
    });

    test('A3: только чужие записи → 0', () async {
      final secondProfileId =
          await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final foreignId = await store.addWorkout(WorkoutEntry(
        id: 0,
        profileId: secondProfileId,
        date: '2026-01-01',
        exerciseId: 1,
        sets: 3,
        reps: 10,
        weight: 50.0,
        order: 1,
      ));

      expect(
        await store.repeatSelectedWorkouts(
          [foreignId],
          targetDate: DateTime(2026, 2, 1),
        ),
        0,
      );
    });

    // ── Группа B — базовая копия ────────────────────────────────

    test(
        'B4: один выделенный, сегодня пусто → 1 копия, '
        'isExec=false, order=1', () async {
      final srcId = await seed(
        date: '2026-01-01',
        order: 1,
        exerciseId: 1,
        isExec: true,
      );

      final added = await store.repeatSelectedWorkouts(
        [srcId],
        targetDate: DateTime(2026, 1, 2),
      );

      expect(added, 1);
      final copies = copiesOn('2026-01-02');
      expect(copies.length, 1);
      expect(copies.first.isExec, isFalse);
      expect(copies.first.order, 1);
      expect(copies.first.profileId, store.currentProfileId);
      expect(copies.first.exerciseId, 1);
    });

    test('B5: все поля копируются, кроме id/date/order/isExec/completedSets',
        () async {
      final srcId = await seed(
        date: '2026-01-01',
        order: 1,
        exerciseId: 2,
        sets: 4,
        reps: 8,
        weight: 60.5,
        calories: 12.3,
        targetWeight: 70.0,
        intensity: 2,
        duration: 30,
        comment: 'тест',
        isExtra: true,
        isExec: true,
        completedSets: 3,
      );
      final src = store.workouts.firstWhere((w) => w.id == srcId);

      await store.repeatSelectedWorkouts(
        [srcId],
        targetDate: DateTime(2026, 1, 2),
      );
      final copy = copiesOn('2026-01-02').first;

      Map<String, dynamic> strip(WorkoutEntry w) => w.toMap()
        ..remove('id')
        ..remove('date')
        ..remove('order')
        ..remove('isExec')
        ..remove('completedSets');

      expect(strip(copy), equals(strip(src)));
      // Прогресс по подходам у копии сброшен (R1 плана).
      expect(copy.completedSets, 0);
      expect(src.completedSets, 3);
    });

    test('B6: исходная isExec=true → копия isExec=false', () async {
      final srcId =
          await seed(date: '2026-01-01', order: 1, isExec: true);

      await store.repeatSelectedWorkouts(
        [srcId],
        targetDate: DateTime(2026, 1, 2),
      );
      expect(copiesOn('2026-01-02').first.isExec, isFalse);
    });

    // ── Группа C — порядок и продолжение order ──────────────────

    test('C7: несколько из одного дня → копии в исходном порядке order',
        () async {
      final id1 = await seed(date: '2026-01-01', order: 1, exerciseId: 1);
      final id2 = await seed(date: '2026-01-01', order: 2, exerciseId: 2);
      final id3 = await seed(date: '2026-01-01', order: 3, exerciseId: 3);

      await store.repeatSelectedWorkouts(
        [id3, id1, id2], // намеренно перемешано
        targetDate: DateTime(2026, 2, 1),
      );

      final copies = copiesOn('2026-02-01');
      expect(copies.length, 3);
      expect(copies[0].exerciseId, 1);
      expect(copies[1].exerciseId, 2);
      expect(copies[2].exerciseId, 3);
      expect(copies[0].order, 1);
      expect(copies[1].order, 2);
      expect(copies[2].order, 3);
    });

    test('C8: несколько из разных дней → хронология по (date, order)',
        () async {
      final lateId =
          await seed(date: '2026-03-01', order: 1, exerciseId: 1);
      final earlyId =
          await seed(date: '2026-01-01', order: 5, exerciseId: 2);

      await store.repeatSelectedWorkouts(
        [lateId, earlyId], // намеренно в обратном порядке
        targetDate: DateTime(2026, 4, 1),
      );

      final copies = copiesOn('2026-04-01');
      expect(copies.length, 2);
      expect(copies[0].exerciseId, 2); // из 2026-01-01
      expect(copies[1].exerciseId, 1); // из 2026-03-01
      expect(copies[0].order, 1);
      expect(copies[1].order, 2);
    });

    test('C9: сегодня уже есть записи → order продолжается с max+1',
        () async {
      await seed(date: '2026-04-01', order: 1, exerciseId: 1);
      await seed(date: '2026-04-01', order: 5, exerciseId: 2); // max = 5
      final srcId =
          await seed(date: '2026-03-01', order: 1, exerciseId: 3);

      await store.repeatSelectedWorkouts(
        [srcId],
        targetDate: DateTime(2026, 4, 1),
      );

      final copy =
          copiesOn('2026-04-01').firstWhere((w) => w.exerciseId == 3);
      expect(copy.order, 6);
    });

    // ── Группа D — изоляция и побочные эффекты ──────────────────

    test('D10: смешанный выбор — копируется только своё', () async {
      final ownId =
          await seed(date: '2026-01-01', order: 1, exerciseId: 1);

      final secondProfileId =
          await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final foreignId = await store.addWorkout(WorkoutEntry(
        id: 0,
        profileId: secondProfileId,
        date: '2026-01-01',
        exerciseId: 1,
        sets: 3,
        reps: 10,
        weight: 50.0,
        order: 1,
      ));

      final added = await store.repeatSelectedWorkouts(
        [ownId, foreignId, 9999],
        targetDate: DateTime(2026, 2, 1),
      );
      expect(added, 1);
      expect(copiesOn('2026-02-01').length, 1);
    });

    test(
        'D11: явный targetDate → копии на указанную дату, '
        'не на сегодня', () async {
      final srcId = await seed(date: '2026-01-01', order: 1);

      // Дата заведомо в прошлом — исключаем коллизию, если тест
      // запускается ровно 2020-05-15.
      final target = DateTime(2020, 5, 15);
      await store.repeatSelectedWorkouts(
        [srcId],
        targetDate: target,
      );

      expect(copiesOn('2020-05-15').length, 1);

      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      expect(copiesOn(today).length, 0);
    });

    test('D12: успешный вызов → workoutsVersion +1 (batch-семантика)',
        () async {
      final srcId = await seed(date: '2026-01-01', order: 1);

      final before = store.workoutsVersion;
      await store.repeatSelectedWorkouts(
        [srcId],
        targetDate: DateTime(2026, 2, 1),
      );

      expect(store.workoutsVersion, before + 1);
    });
  });

    // ==================== _reportOrphanedReferences ====================
  //
  // Метод вызывается в конце init()/reloadAll(). Работает по полным
  // спискам (_trainingDays/_workouts — все профили). Удаляет workout-и
  // с несуществующим exerciseId, вычищает PlannedExercise из дней,
  // сохраняя сам день (comment/categoryId/profileId) и используя batch
  // (updateAll/deleteAll). Если изменений нет — early return без
  // _loadAll().

  group('_reportOrphanedReferences', () {
    /// Сериализует WorkoutEntry в JSON-строку.
    String wkJson({
      required int id,
      required int exerciseId,
      int profileId = 1,
      String date = '2026-09-19',
      int order = 1,
      double weight = 50.0,
      bool isExec = false,
    }) =>
        jsonEncode({
          'id': id,
          'profileId': profileId,
          'date': date,
          'exerciseId': exerciseId,
          'sets': 3,
          'reps': 10,
          'weight': weight,
          'calories': 0.0,
          'isExtra': false,
          'isExec': isExec,
          'order': order,
          'targetWeight': 0.0,
          'intensity': 0,
          'duration': 0,
          'comment': '',
        });

    /// Сериализует TrainingDayEntry в JSON-строку.
    String dayJson({
      required int id,
      required List<int> exerciseIds,
      int profileId = 1,
      String name = 'Day',
      int categoryId = 0,
      String comment = '',
    }) =>
        jsonEncode({
          'id': id,
          'profileId': profileId,
          'name': name,
          'exercises': [
            for (var i = 0; i < exerciseIds.length; i++)
              {
                'id': 0,
                'exerciseId': exerciseIds[i],
                'sets': 3,
                'reps': 10,
                'weight': 50.0,
                'position': i + 1,
                'targetWeight': 0.0,
                'intensity': 0,
                'duration': 0,
              }
          ],
          'categoryId': categoryId,
          'comment': comment,
        });

    /// preFiles с двумя упражнениями (id=1, id=2), одной категорией
    /// и schemaVersion=1 в app_state — миграции в init() пропускаются.
    Map<String, String> cleanPreFiles({
      required String workoutsJson,
      String trainingDayJsonStr = '[]',
      String profilesJson =
          '[{"id":1,"name":"Основной","iconPath":null}]',
    }) =>
        {
          'app_state.json':
              '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
          'profiles.json': profilesJson,
          'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
          'exercises.json': '['
              '{"id":1,"name":"Жим","categoryId":1},'
              '{"id":2,"name":"Присед","categoryId":1}'
              ']',
          'workouts.json': workoutsJson,
          'trainingday.json': trainingDayJsonStr,
        };

    test('workout с несуществующим exerciseId остаётся, отчёт', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson:
            '[${wkJson(id: 1, exerciseId: 1)},'
            '${wkJson(id: 2, exerciseId: 9999, order: 2)}]',
      ));

      expect(store.workouts.length, 2);
      expect(store.workouts.first.id, 1);
      expect(store.pendingOrphanNotice?.workoutsOrphaned, 1);
    });

    test('валидные workout-ы не трогаются', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson:
            '[${wkJson(id: 1, exerciseId: 1, weight: 55.0)},'
            '${wkJson(id: 2, exerciseId: 2, weight: 75.0, order: 2)}]',
      ));

      expect(store.workouts.length, 2);
      expect(
        store.workouts.firstWhere((w) => w.id == 1).weight,
        55.0,
      );
      expect(
        store.workouts.firstWhere((w) => w.id == 2).weight,
        75.0,
      );
    });

    test(
        'training day: orphan PlannedExercise остаётся, '
        'comment/categoryId/profileId сохранены', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[]',
        trainingDayJsonStr:
            '[${dayJson(id: 1, exerciseIds: [1, 9999],
                categoryId: 5, comment: 'тест')}]',
      ));

      expect(store.trainingDays.length, 1);
      final day = store.trainingDays.first;
      expect(day.id, 1);
      expect(day.exercises.length, 2);
      expect(day.exercises.first.exerciseId, 1);
      expect(day.categoryId, 5);
      expect(day.comment, 'тест');
      expect(day.profileId, 1);
      expect(store.pendingOrphanNotice?.plannedOrphaned, 1);
    });

    test('training day: все упражнения сиротские — день остаётся', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[]',
        trainingDayJsonStr:
            '[${dayJson(id: 1, exerciseIds: [9999, 8888],
                comment: 'остался')}]',
      ));

      expect(store.trainingDays.length, 1);
      expect(store.trainingDays.first.exercises.length, 2);
      expect(store.trainingDays.first.comment, 'остался');
    });

    test('все данные валидны — ничего не меняется', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson:
            '[${wkJson(id: 1, exerciseId: 1)},'
            '${wkJson(id: 2, exerciseId: 2, order: 2)}]',
        trainingDayJsonStr:
            '[${dayJson(id: 1, exerciseIds: [1, 2])}]',
      ));

      expect(store.workouts.length, 2);
      expect(store.trainingDays.length, 1);
      expect(store.trainingDays.first.exercises.length, 2);
    });

    test('идемпотентно: повторный reloadAll не меняет состояние',
        () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson:
            '[${wkJson(id: 1, exerciseId: 1)},'
            '${wkJson(id: 2, exerciseId: 9999, order: 2)}]',
        trainingDayJsonStr:
            '[${dayJson(id: 1, exerciseIds: [1, 8888])}]',
      ));

      // После init: все записи на месте.
      expect(store.workouts.length, 2);
      expect(store.trainingDays.first.exercises.length, 2);

      // Второй прогон — тоже без удалений.
      await store.reloadAll();

      expect(store.workouts.length, 2);
      expect(store.trainingDays.first.exercises.length, 2);
    });

    test(
        'мультипрофиль: орфан в одном профиле остаётся, '
        'валидная в другом — сохранена', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        profilesJson:
            '[{"id":1,"name":"A","iconPath":null},'
            '{"id":2,"name":"B","iconPath":null}]',
        workoutsJson:
            '[${wkJson(id: 1, exerciseId: 1, profileId: 1)},'
            '${wkJson(id: 2, exerciseId: 9999, profileId: 1, order: 2)},'
            '${wkJson(id: 3, exerciseId: 1, profileId: 2)}]',
      ));

      // Профиль A: обе записи на месте.
      expect(store.workouts.length, 2);

      // Профиль B: валидный id=3 не тронут.
      await store.switchProfile(2);
      expect(store.workouts.length, 1);
      expect(store.workouts.first.id, 3);
      expect(store.workouts.first.profileId, 2);
    });

    test(
        'batch: reloadAll не пишет ничего, состояние не меняется', () async {
      // 1. Стартовый bootstrap с валидным workout.
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[${wkJson(id: 1, exerciseId: 1)}]',
      ));

      // 2. Подкладываем в файлы сирот: 3 workout-а и 1 день с 2 орфанами.
      await File('${tempDir.path}/workouts.json').writeAsString(
        '[${wkJson(id: 1, exerciseId: 1)},'
        '${wkJson(id: 2, exerciseId: 9999, order: 2)},'
        '${wkJson(id: 3, exerciseId: 8888, order: 3)},'
        '${wkJson(id: 4, exerciseId: 7777, order: 4)}]',
      );
      await File('${tempDir.path}/trainingday.json').writeAsString(
        '[${dayJson(id: 1, exerciseIds: [1, 9999, 8888])}]',
      );

      DataManager.saveDataCallCount = 0;
      await store.reloadAll();

      expect(DataManager.saveDataCallCount, 0,
          reason: 'orphan-отчёт больше не пишет: только отчёт');
      expect(store.workouts.length, 4);
      expect(store.trainingDays.first.exercises.length, 3);
    });

    test(
        'cleanup не удаляет workout-ы, если упражнение было '
        'удалено до, но уже пересоздано', () async {
      // Гарантия: cleanup смотрит на текущий _exercises, а не на историю.
      // Создаём store с упражнениями id=1,2 и workout-ом на exerciseId=2.
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[${wkJson(id: 1, exerciseId: 2)}]',
      ));

      expect(store.workouts.length, 1);
      expect(store.workouts.first.exerciseId, 2);
    });

    test('pre-skip marker блокирует дефолты и не перепривязывает workouts',
        () async {
      final files = cleanPreFiles(
        workoutsJson: '[${wkJson(id: 1, exerciseId: 1)}]',
      );
      files['exercises.json'] = '[]';
      files['exercises.pre-skip-save-2026-01-01T10-00-00.json'] = '[]';

      final store = await bootstrap(preFiles: files);

      expect(store.exercises, isEmpty,
          reason: 'marker lossy-save запрещает создавать дефолты');
      expect(store.workouts, hasLength(1));
      expect(store.workouts.first.exerciseId, 1);
    });

    test('pre-skip marker → orphan-отчёт deferred даже без орфанов',
        () async {
      final files = cleanPreFiles(workoutsJson: '[]');
      files['exercises.json'] = '[]';
      files['exercises.pre-skip-save-2026-01-01T10-00-00.json'] = '[]';

      final store = await bootstrap(preFiles: files);

      final notice = store.pendingOrphanNotice;
      expect(notice, isNotNull);
      expect(notice!.deferred, isTrue);
      expect(notice.totalOrphaned, 0);
      expect(notice.isEmpty, isFalse);
    });

    // --- T11: отчёт об orphan-ссылках ---

    test('отчёт: посчитаны удалённые workout и planned-упражнения',
        () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson:
            '[${wkJson(id: 1, exerciseId: 1)},'
            '${wkJson(id: 2, exerciseId: 9999, order: 2)}]',
        trainingDayJsonStr:
            '[${dayJson(id: 1, exerciseIds: [1, 9999, 8888])}]',
      ));

      final notice = store.pendingOrphanNotice;
      expect(notice, isNotNull);
      expect(notice!.workoutsOrphaned, 1);
      expect(notice.plannedOrphaned, 2);
      expect(notice.daysAffected, 1);
      expect(notice.isEmpty, isFalse);
      expect(notice.totalOrphaned, 3);
    });

    test('отчёт одноразовый: acknowledge сбрасывает его', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[${wkJson(id: 1, exerciseId: 9999)}]',
      ));
      expect(store.pendingOrphanNotice, isNotNull);

      store.acknowledgeOrphanNotice();
      expect(store.pendingOrphanNotice, isNull);

      // Повторный reloadAll без орфанов не воскрешает отчёт.
      await store.reloadAll();
      expect(store.pendingOrphanNotice, isNull);
    });

    test('orphan-notice теряется только после acknowledge + reloadAll с теми же орфанами',
        () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[${wkJson(id: 1, exerciseId: 9999)}]',
      ));

      // Без acknowledge notice живёт через reloadAll: dedup (строка 1064) не
      // трогает _notice, если отчёт тот же.
      expect(store.pendingOrphanNotice, isNotNull);
      await store.reloadAll();
      expect(store.pendingOrphanNotice, isNotNull,
          reason: 'без acknowledge dedup не сбрасывает _notice');

      // acknowledge обнуляет _notice, но оставляет ключ дедупа. reloadAll с теми
      // же орфанами → тот же отчёт → setOrphanNotice пропускается (1064) → notice
      // остаётся null, хотя орфан всё ещё на диске. Это By-design: после
      // подтверждения notice не «прилипает» к данным между перезагрузками.
      store.acknowledgeOrphanNotice();
      expect(store.pendingOrphanNotice, isNull);
      await store.reloadAll();
      expect(store.pendingOrphanNotice, isNull);
    });

    test('без орфанов отчёта нет', () async {
      final store = await bootstrap(preFiles: cleanPreFiles(
        workoutsJson: '[${wkJson(id: 1, exerciseId: 1)}]',
        trainingDayJsonStr: '[${dayJson(id: 1, exerciseIds: [1, 2])}]',
      ));

      expect(store.pendingOrphanNotice, isNull);
    });
  });
  
  group('saveRestDuration', () {
    test('сохраняет в текущий профиль', () async {
      final store = await bootstrap();
      await store.saveRestDuration(120);
      expect(store.settings, isNotNull);
      expect(store.settings!.restDurationSeconds, 120);
      expect(store.settings!.profileId, store.currentProfileId);
    });

    test('создаёт запись настроек, если её не было', () async {
      final store = await bootstrap();
      expect(store.settings, isNull);
      await store.saveRestDuration(60);
      expect(store.settings!.restDurationSeconds, 60);
      // Остальные поля — из дефолтов конструктора.
      expect(store.settings!.defaultSets, 3);
      expect(store.settings!.defaultReps, 12);
      expect(store.settings!.themeMode, 'system');
    });

    test('не затирает остальные поля', () async {
      final store = await bootstrap();
      await store.patchSettings(const SettingsPatch(
        weight: 80.0,
        defaultSets: 5,
        defaultReps: 8,
        themeMode: 'dark',
      ));
      await store.saveRestDuration(180);
      expect(store.settings!.restDurationSeconds, 180);
      expect(store.settings!.weight, 80.0);
      expect(store.settings!.defaultSets, 5);
      expect(store.settings!.defaultReps, 8);
      expect(store.settings!.themeMode, 'dark');
    });

    test('повторный вызов обновляет ту же запись', () async {
      final store = await bootstrap();
      await store.saveRestDuration(60);
      await store.saveRestDuration(120);
      expect(store.settings!.restDurationSeconds, 120);
      // В файле settings.json ровно одна запись.
      final content =
          await File('${tempDir.path}/settings.json').readAsString();
      expect('restDurationSeconds'.allMatches(content).length, 1);
    });

    test('patchSettings не сбрасывает restDurationSeconds', () async {
      final store = await bootstrap();
      await store.saveRestDuration(180);
      expect(store.settings!.restDurationSeconds, 180);

      // Пользователь сохраняет настройки из SettingsScreen —
      // экран шлёт явный `SettingsPatch` только с полями формы.
      await store.patchSettings(const SettingsPatch(weight: 85.0));

      expect(store.settings!.restDurationSeconds, 180);
      expect(store.settings!.weight, 85.0);
    });
  });  

  group('addWorkoutsBatch', () {
    test('пустой список — no-op: 0, без записи и без notify', () async {
      final store = await bootstrap();
      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      final added = await store.addWorkoutsBatch([]);

      expect(added, 0);
      expect(DataManager.saveDataCallCount, savesBefore);
      expect(store.workoutsVersion, versionBefore);
    });

    test('N записей — одна запись файла, один notify, id последовательные',
        () async {
      final store = await bootstrap();
      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      final added = await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[0].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[1].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[2].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
      ]);

      expect(added, 3);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
      expect(store.workoutsVersion, versionBefore + 1);
      expect(store.workouts.length, 3);
      final ids = store.workouts.map((w) => w.id).toList()..sort();
      expect(ids, [1, 2, 3]);
    });

    test('order == 0 — последовательные [1, 2, 3]', () async {
      final store = await bootstrap();
      await store.addWorkoutsBatch([
        for (var i = 0; i < 3; i++)
          WorkoutEntry(
            id: 0, date: '2026-09-19',
            exerciseId: store.exercises[i].id,
            sets: 3, reps: 10, weight: 50.0,
          ),
      ]);
      final orders = store.workouts.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2, 3]);
    });

    test('явный order соблюдается; неявный продолжает после max', () async {
      final store = await bootstrap();
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[0].id,
          sets: 3, reps: 10, weight: 50.0, order: 5,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[1].id,
          sets: 3, reps: 10, weight: 50.0, // order == 0
        ),
      ]);
      final orders = store.workouts.map((w) => w.order).toList()..sort();
      expect(orders, [5, 6]);
    });

    test('profileId == -1 заменяется на currentProfileId', () async {
      final store = await bootstrap();
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises.first.id,
          sets: 3, reps: 10, weight: 50.0,
          profileId: -1,
        ),
      ]);
      expect(store.workouts.single.profileId, store.currentProfileId);
    });

    test('разные даты — независимые последовательности [1, 2] и [1]',
        () async {
      final store = await bootstrap();
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[0].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[1].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-20',
          exerciseId: store.exercises[0].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
      ]);
      final sept19 = store.workouts
          .where((w) => w.date == '2026-09-19')
          .map((w) => w.order)
          .toList()
        ..sort();
      final sept20 = store.workouts
          .where((w) => w.date == '2026-09-20')
          .map((w) => w.order)
          .toList();
      expect(sept19, [1, 2]);
      expect(sept20, [1]);
    });

    test('ошибка _saveData — batch не попадает в кэш и на диск', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      final before = store.workouts.map((w) => w.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/workouts.json')
          .readAsString();
      final versionBefore = store.workoutsVersion;
      final blocker = Directory('${tempDir.path}/workouts.json.tmp');
      await blocker.create();
      try {
        await expectLater(
          store.addWorkoutsBatch([
            WorkoutEntry(
              id: 0, date: '2026-09-19',
              exerciseId: store.exercises[1].id,
              sets: 3, reps: 10, weight: 60.0,
            ),
            WorkoutEntry(
              id: 0, date: '2026-09-19',
              exerciseId: store.exercises[2].id,
              sets: 3, reps: 10, weight: 70.0, order: 1,
            ),
          ]),
          throwsA(isA<RepositoryIoException>()),
        );
      } finally {
        await blocker.delete(recursive: true);
      }

      expect(store.workouts.map((w) => w.toMap()).toList(), before);
      expect(store.workoutsVersion, versionBefore);
      expect(
        await File('${tempDir.path}/workouts.json').readAsString(),
        beforeDisk,
      );

      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[1].id,
          sets: 3, reps: 10, weight: 80.0,
        ),
      ]);
      expect(store.workouts.last.order, 2);
    });
  });

  group('order: защита от коллизий', () {
    test('addWorkout: занятый явный order получает max+1', () async {
      final store = await bootstrap();
      final first = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      final second = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[1].id,
        sets: 3, reps: 10, weight: 60.0, order: 1,
      ));

      expect(store.workouts.firstWhere((w) => w.id == first).order, 1);
      expect(store.workouts.firstWhere((w) => w.id == second).order, 2);
    });

    test('addWorkoutsBatch: коллизии с БД и внутри batch обходятся', () async {
      final store = await bootstrap();
      final ex = store.exercises;
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[0].id,
          sets: 3, reps: 10, weight: 50.0, order: 1,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[1].id,
          sets: 3, reps: 10, weight: 60.0, order: 2,
        ),
      ]);
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[0].id,
          sets: 3, reps: 10, weight: 61.0, order: 1,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[1].id,
          sets: 3, reps: 10, weight: 62.0, order: 2,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[2].id,
          sets: 3, reps: 10, weight: 63.0, order: 5,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[0].id,
          sets: 3, reps: 10, weight: 64.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19', exerciseId: ex[1].id,
          sets: 3, reps: 10, weight: 65.0, order: 5,
        ),
      ]);

      final byWeight = {
        for (final w in store.workouts) w.weight: w.order,
      };
      expect(byWeight, {
        50.0: 1,
        60.0: 2,
        61.0: 3,
        62.0: 4,
        63.0: 5,
        64.0: 6,
        65.0: 7,
      });
      final orders = store.workouts.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2, 3, 4, 5, 6, 7]);
    });

    test('restoreWorkout: занятый order получает следующий свободный',
        () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[1].id,
        sets: 3, reps: 10, weight: 60.0, order: 2, completedSets: 2,
      ));
      final deleted = store.workouts.firstWhere((w) => w.order == 2);
      await store.deleteWorkout(deleted.id);

      // За время окна Undo слот order=2 успели занять новой записью.
      final newcomerId = await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[2].id,
        sets: 3, reps: 10, weight: 70.0,
      ));

      await store.restoreWorkout(deleted);

      final restored = store.workouts.firstWhere((w) => w.id == deleted.id);
      expect(restored.order, 3);
      expect(restored.weight, 60.0);
      expect(restored.completedSets, 2);
      expect(
        store.workouts.firstWhere((w) => w.id == newcomerId).order,
        2,
      );
      final orders = store.workouts.map((w) => w.order).toList()..sort();
      expect(orders, [1, 2, 3]);
    });

    test('restoreWorkout: свободный order сохраняется', () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[1].id,
        sets: 3, reps: 10, weight: 60.0, order: 2,
      ));
      final deleted = store.workouts.firstWhere((w) => w.order == 1);
      await store.deleteWorkout(deleted.id);

      await store.restoreWorkout(deleted);

      final restored = store.workouts.firstWhere((w) => w.id == deleted.id);
      expect(restored.order, 1);
      expect(store.workouts.map((w) => w.order).toList()..sort(), [1, 2]);
    });
  });

  group('updateWorkoutsBatch', () {
    test('пустой map — no-op: без записи и без notify', () async {
      final store = await bootstrap();
      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      await store.updateWorkoutsBatch({});

      expect(DataManager.saveDataCallCount, savesBefore);
      expect(store.workoutsVersion, versionBefore);
    });

    test('N обновлений — одна запись, один notify, поля обновлены',
        () async {
      final store = await bootstrap();
      await store.addWorkoutsBatch([
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[0].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
        WorkoutEntry(
          id: 0, date: '2026-09-19',
          exerciseId: store.exercises[1].id,
          sets: 3, reps: 10, weight: 50.0,
        ),
      ]);
      final entries = store.workouts.toList();
      final savesBefore = DataManager.saveDataCallCount;
      final versionBefore = store.workoutsVersion;

      final updates = <int, WorkoutEntry>{};
      for (final w in entries) {
        updates[w.id] = WorkoutEntry(
          id: w.id,
          date: w.date,
          exerciseId: w.exerciseId,
          sets: 5, reps: 5, weight: 80.0,
          order: w.order,
        );
      }
      await store.updateWorkoutsBatch(updates);

      expect(DataManager.saveDataCallCount, savesBefore + 1);
      expect(store.workoutsVersion, versionBefore + 1);
      expect(store.workouts.every((w) => w.sets == 5), isTrue);
      expect(store.workouts.every((w) => w.weight == 80.0), isTrue);
    });

    test('ошибка _saveData — обновления не попадают в кэш и на диск',
        () async {
      final store = await bootstrap();
      await store.addWorkout(WorkoutEntry(
        id: 0, date: '2026-09-19',
        exerciseId: store.exercises[0].id,
        sets: 3, reps: 10, weight: 50.0, order: 1,
      ));
      final original = store.workouts.single;
      final before = store.workouts.map((w) => w.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/workouts.json')
          .readAsString();
      final versionBefore = store.workoutsVersion;
      final blocker = Directory('${tempDir.path}/workouts.json.tmp');
      await blocker.create();
      try {
        await expectLater(
          store.updateWorkoutsBatch({
            original.id: WorkoutEntry(
              id: original.id, date: original.date,
              exerciseId: original.exerciseId,
              sets: 5, reps: 5, weight: 80.0, order: original.order,
            ),
          }),
          throwsA(isA<RepositoryIoException>()),
        );
      } finally {
        await blocker.delete(recursive: true);
      }

      expect(store.workouts.map((w) => w.toMap()).toList(), before);
      expect(store.workoutsVersion, versionBefore);
      expect(
        await File('${tempDir.path}/workouts.json').readAsString(),
        beforeDisk,
      );
    });
  });

  // ==================== _populateIfNeeded при карантине ====================

  group('_populateIfNeeded при карантине', () {
    test('карантин categories → дефолтные категории не создаются', () async {
      final store = await bootstrap(preFiles: {
        'categories.json': 'not json',
      });
      expect(store.categories, isEmpty);
    });

    test('карантин categories → дефолтные упражнения не создаются '
        '(cross-dependency)', () async {
      final store = await bootstrap(preFiles: {
        'categories.json': 'not json',
      });
      expect(store.exercises, isEmpty,
          reason: 'exercises зависят от categories: categoryId: 0 '
              'сломал бы FK');
    });

    test('карантин exercises → дефолтные упражнения не создаются, '
        'категории создаются', () async {
      final store = await bootstrap(preFiles: {
        'exercises.json': 'not json',
      });
      expect(store.exercises, isEmpty);
      expect(store.categories.isNotEmpty, isTrue,
          reason: 'categories не в карантине — дефолты должны создаться');
    });

    test('карантин measurement_categories → дефолтные категории '
        'измерений не создаются', () async {
      final store = await bootstrap(preFiles: {
        'measurement_categories.json': 'not json',
      });
      expect(store.measurementCategories, isEmpty);
    });

    test('карантин profiles → дефолтный профиль не создаётся, '
        '_currentProfileId = 0', () async {
      final store = await bootstrap(preFiles: {
        'profiles.json': 'not json',
      });
      expect(store.profiles, isEmpty);
      expect(store.currentProfileId, 0);
    });
  });

  // ==================== _ensureProfileAvailable ====================

  group('_ensureProfileAvailable при карантине profiles', () {
    Future<AppDataStore> bootstrapQuarantinedProfiles() => bootstrap(
          preFiles: {'profiles.json': 'not json'},
        );

    test('addWorkout бросает RepositoryQuarantinedException', () async {
      final store = await bootstrapQuarantinedProfiles();
      expect(
        () => store.addWorkout(WorkoutEntry(
          id: 0,
          date: '2026-11-03',
          exerciseId: 1,
          sets: 3,
          reps: 10,
          weight: 50.0,
        )),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('addMeasurement бросает RepositoryQuarantinedException', () async {
      final store = await bootstrapQuarantinedProfiles();
      expect(
        () => store.addMeasurement(MeasurementEntry(
          id: 0,
          categoryId: 1,
          value: 80.0,
          date: '2026-11-03',
        )),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('addTrainingDay бросает RepositoryQuarantinedException', () async {
      final store = await bootstrapQuarantinedProfiles();
      expect(
        () => store.addTrainingDay(TrainingDayEntry(
          id: 0,
          name: 'Day',
          exercises: const [],
        )),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('addWorkoutsBatch бросает RepositoryQuarantinedException', () async {
      final store = await bootstrapQuarantinedProfiles();
      expect(
        () => store.addWorkoutsBatch([
          WorkoutEntry(
            id: 0,
            date: '2026-11-03',
            exerciseId: 1,
            sets: 3,
            reps: 10,
            weight: 50.0,
          ),
        ]),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('patchSettings бросает RepositoryQuarantinedException', () async {
      final store = await bootstrapQuarantinedProfiles();
      expect(
        () => store.patchSettings(const SettingsPatch(weight: 80.0)),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
    });

    test('при здоровых profiles addWorkout работает (sanity)', () async {
      final store = await bootstrap();
      final id = await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-11-03',
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
      ));
      expect(id, greaterThan(0));
    });
  });

  // ==================== _reportOrphanedReferences при incomplete-менеджерах ====================

  group('_reportOrphanedReferences при incomplete-менеджерах', () {
    test('карантин exercises → workouts НЕ удаляются (ключевой)',
        () async {
      // workouts.json содержит валидные ссылки на exerciseId: 1.
      // exercises.json — битый, _exercises пуст. Без skip cleanup
      // посчитал бы все workouts orphaned и удалил.
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'exercises.json': 'not json',
        'workouts.json':
            '[{"id":1,"profileId":1,"date":"2026-11-03","exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
            '"isExtra":false,"isExec":false,"order":1,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      });

      // DataManager держит _workouts нетронутыми; store._workouts
      // заполнился при _loadAll ДО cleanup. После skip — на месте.
      expect(store.workouts.length, 1);
      expect(store.workouts.first.exerciseId, 1);

      // Файл workouts.json на диске тоже не перезаписан.
      final content = await File('${tempDir.path}/workouts.json')
          .readAsString();
      expect(content.contains('"exerciseId":1'), isTrue);
    });

    test('карантин workouts → orphan-cleanup пропущен, дни не тронуты',
        () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json':
            '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json': 'not json',
        'trainingday.json':
            '[{"id":1,"profileId":1,"name":"Day","categoryId":0,'
            '"comment":"",'
            '"exercises":[{"id":0,"exerciseId":1,"sets":3,"reps":10,'
            '"weight":50.0,"position":1}]}]',
      });

      // exercises здоровы, exerciseId: 1 существует. Cleanup не нужен.
      // Но даже если бы был — не должен трогать trainingday.
      expect(store.trainingDays.length, 1);
      expect(store.trainingDays.first.exercises.length, 1);
    });

    test('карантин trainingday → orphan-cleanup пропущен, workouts '
        'не тронуты', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json':
            '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json':
            '[{"id":1,"profileId":1,"date":"2026-11-03","exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
            '"isExtra":false,"isExec":false,"order":1,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
        'trainingday.json': 'not json',
      });

      expect(store.workouts.length, 1);
    });

    test('при здоровых файлах orphan-запись остаётся (sanity)', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json':
            '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json':
            '[{"id":1,"profileId":1,"date":"2026-11-03","exerciseId":1,'
            '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
            '"isExtra":false,"isExec":false,"order":1,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""},'
            '{"id":2,"profileId":1,"date":"2026-11-03","exerciseId":999,'
            '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
            '"isExtra":false,"isExec":false,"order":2,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      });

      // exerciseId: 999 — orphan, но больше не удаляется.
      expect(store.workouts.length, 2);
      expect(store.pendingOrphanNotice?.workoutsOrphaned, 1);
    });

    test('карантин measurements → deferred=true (влияет на '
        'categoryOrphaned)', () async {
      final store = await bootstrap(preFiles: {
        'measurements.json': 'not json',
      });
      expect(store.pendingOrphanNotice, isNotNull);
      expect(store.pendingOrphanNotice!.deferred, isTrue);
    });

    test('карантин measurement_categories → deferred=true', () async {
      final store = await bootstrap(preFiles: {
        'measurement_categories.json': 'not json',
      });
      expect(store.pendingOrphanNotice, isNotNull);
      expect(store.pendingOrphanNotice!.deferred, isTrue);
    });

    test('карантин day_categories → deferred=true', () async {
      final store = await bootstrap(preFiles: {
        'day_categories.json': 'not json',
      });
      expect(store.pendingOrphanNotice, isNotNull);
      expect(store.pendingOrphanNotice!.deferred, isTrue);
    });

    test('карантин settings не входит в deferred', () async {
      final store = await bootstrap(preFiles: {
        'settings.json': 'not json',
      });
      // settings не участвует в orphan-подсчёте: deferred=false, орфанов
      // нет → отчёт не создаётся.
      expect(store.pendingOrphanNotice, isNull);
    });
  });

  // ==================== refreshCorruptionInfo ====================

  group('refreshCorruptionInfo', () {
    test('после init cache уже заполнен (пустой), hasAnyPendingRecovery '
        'false', () async {
      final store = await bootstrap();
      // init вызывает _refreshCorruptionInfoSilent в конце.
      expect(store.corruptionCache, isNotNull);
      expect(store.corruptionCache, isEmpty);
      expect(store.hasAnyPendingRecovery, isFalse);

      await store.refreshCorruptionInfo();

      expect(store.corruptionCache, isEmpty);
      expect(store.hasAnyPendingRecovery, isFalse);
    });

    test('карантин workouts → одна запись, base=workouts, '
        'isReferenceTable=false', () async {
      final store = await bootstrap(preFiles: {
        'workouts.json': 'not json',
      });
      await store.refreshCorruptionInfo();

      expect(store.corruptionCache, hasLength(1));
      final info = store.corruptionCache!.single;
      expect(info.base, 'workouts');
      expect(info.corruptFiles, hasLength(1));
      expect(info.hasPending, isFalse);
      expect(info.wasQuarantined, isTrue);
      expect(info.isReferenceTable, isFalse);
      expect(store.hasAnyPendingRecovery, isFalse);
    });

    test('карантин settings → isReferenceTable=true', () async {
      final store = await bootstrap(preFiles: {
        'settings.json': 'not json',
      });
      await store.refreshCorruptionInfo();

      expect(store.corruptionCache, hasLength(1));
      final info = store.corruptionCache!.single;
      expect(info.base, 'settings');
      expect(info.isReferenceTable, isTrue);
    });

    test('карантин profiles + pending → hasPending=true, '
        'hasAnyPendingRecovery=true', () async {
      final store = await bootstrap(preFiles: {
        'profiles.json': 'not json',
        'profiles.json.recovery-pending.json':
            '[{"id":1,"name":"Recovered"}]',
      });
      await store.refreshCorruptionInfo();

      expect(store.corruptionCache, hasLength(1));
      final info = store.corruptionCache!.single;
      expect(info.base, 'profiles');
      expect(info.hasPending, isTrue);
      expect(info.wasQuarantined, isTrue);
      expect(info.isReferenceTable, isTrue);
      expect(store.hasAnyPendingRecovery, isTrue);
    });

    test('corruptionVersion инкрементится при каждом вызове', () async {
      final store = await bootstrap();
      final v0 = store.corruptionVersion;

      await store.refreshCorruptionInfo();
      expect(store.corruptionVersion, v0 + 1);

      await store.refreshCorruptionInfo();
      expect(store.corruptionVersion, v0 + 2);
    });

    test('refreshCorruptionInfo уведомляет слушателей', () async {
      final store = await bootstrap();
      int calls = 0;
      void listener() => calls++;
      store.addListener(listener);

      await store.refreshCorruptionInfo();

      expect(calls, 1);
      store.removeListener(listener);
    });

    test('app_state не попадает в cache', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json': 'not json',
      });
      await store.refreshCorruptionInfo();

      expect(store.corruptionCache, isEmpty,
          reason: 'app_state не показываем в UI');
    });
  });

  // ==================== skippedRecords ====================

  group('skippedRecords', () {
    test('собирается по base и суммируется в порядке kCorruptionBases',
        () async {
      final store = await bootstrap(preFiles: {
        'measurements.json': '["garbage"]',
        'day_categories.json': '["garbage"]',
      });

      expect(store.skippedRecords.map((i) => i.base).toList(),
          ['measurements', 'day_categories']);
      expect(store.skippedRecords.map((i) => i.count).toList(), [1, 1]);
      expect(store.totalSkippedRecords, 2);
      expect(store.hasSkippedRecords, isTrue);
      // Карантина нет — corruptionCache пуст.
      expect(store.corruptionCache, isEmpty);
    });

    test('hasSkippedRecords == false после reloadAll на чистом наборе',
        () async {
      final store = await bootstrap();
      expect(store.hasSkippedRecords, isFalse);

      await store.reloadAll();

      expect(store.hasSkippedRecords, isFalse);
      expect(store.totalSkippedRecords, 0);
    });

    test('после первого сохранения refreshCorruptionInfo() даёт '
        'непустой snapshotPath', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json': '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json': '[{"id":1,"profileId":1,"date":"2026-11-04",'
            '"exerciseId":1,"sets":3,"reps":10,"weight":50.0},"garbage"]',
      });
      expect(store.skippedRecords.single.base, 'workouts');
      expect(store.skippedRecords.single.count, 1);

      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-11-04',
        exerciseId: 1,
        sets: 3,
        reps: 10,
        weight: 60.0,
      ));
      await store.refreshCorruptionInfo();

      final path = store.skippedRecords.single.snapshotPath;
      expect(path, isNotNull);
      expect(path, contains('workouts.pre-skip-save-'));
      expect(await File(path!).exists(), isTrue);
    });
  });

  // ==================== recovery wrappers ====================

  group('recovery wrappers', () {
    test('applyRecovery с неизвестным base → failure', () async {
      final store = await bootstrap();
      final result = await store.applyRecovery(
        'unknown',
        File('${tempDir.path}/x.corrupt-2026-01-01T10-00-00.json'),
        const [],
      );
      expect(result.success, isFalse);
      expect(result.error, contains('Неизвестный base'));
    });

    test('dismissQuarantine с неизвестным base → no-op', () async {
      final store = await bootstrap();
      // Не бросает, ничего не делает.
      await store.dismissQuarantine('unknown');
    });

    test('deleteCorruptFile через store удаляет файл и обновляет кэш',
        () async {
      final file = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
      );
      await file.writeAsString('x');

      final store = await bootstrap();
      expect(store.corruptionCache, hasLength(1));
      expect(store.corruptionCache!.single.base, 'workouts');

      await store.deleteCorruptFile('workouts', file);

      expect(await file.exists(), isFalse);
      expect(store.corruptionCache, isEmpty);
    });

    test('после init с карантином corruptionCache заполнен', () async {
      final store = await bootstrap(preFiles: {
        'workouts.json': 'not json',
      });
      expect(store.corruptionCache, isNotNull);
      expect(store.corruptionCache, hasLength(1));
      expect(store.corruptionCache!.single.base, 'workouts');
      expect(store.corruptionCache!.single.wasQuarantined, isTrue);
    });
  });

  // ==================== hasAnyPendingRecovery ====================

  group('hasAnyPendingRecovery', () {
    test('false без pending', () async {
      final store = await bootstrap();
      expect(store.hasAnyPendingRecovery, isFalse);
    });

    test('true при pending в файле (до init)', () async {
      final store = await bootstrap(preFiles: {
        'workouts.json': 'not json',
        'workouts.json.recovery-pending.json': '[{"id":1}]',
      });
      expect(store.hasAnyPendingRecovery, isTrue);
    });

    test('обновляется после addWorkout при карантине: '
        'было false → стало true', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":1}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json': '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json': 'not json',
      });
      // Пока pending нет — false.
      expect(store.hasAnyPendingRecovery, isFalse);

      // addWorkout при _wasQuarantined пишет в pending.
      // `_mutate` сообщает об этом PendingWriteException<int>: запись
      // успешна (результат — id), но файл ушёл в pending.
      await expectLater(
        () => store.addWorkout(WorkoutEntry(
          id: 0,
          date: '2026-11-04',
          exerciseId: 1,
          sets: 3,
          reps: 10,
          weight: 50.0,
        )),
        throwsA(isA<PendingWriteException<int>>()),
      );

      // hasAnyPendingRecovery опрашивает менеджеры напрямую,
      // не через устаревший _corruptionCache.
      expect(store.hasAnyPendingRecovery, isTrue);
    });
  });

  // ==================== tryRecoverCorrupt (обёртка) ====================

  group('AppDataStore.tryRecoverCorrupt', () {
    test('известный base → RecoveryAttempt с записями', () async {
      final corrupt = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
      );
      await corrupt.writeAsString(
        '[{"id":1,"profileId":1,"date":"2026-11-04","exerciseId":1,'
        '"sets":3,"reps":10,"weight":50.0,"calories":0.0,'
        '"isExtra":false,"isExec":false,"order":1,'
        '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
      );
      final store = await bootstrap();

      final a = await store.tryRecoverCorrupt('workouts', corrupt);

      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.strategy, 'as-is');
    });

    test('неизвестный base → failure, не бросает', () async {
      final store = await bootstrap();
      final a = await store.tryRecoverCorrupt(
        'unknown',
        File('${tempDir.path}/x.corrupt-2026-01-01T10-00-00.json'),
      );
      expect(a.success, isFalse);
      expect(a.error, contains('Неизвестный base'));
    });
  });

  // ==================== P1-2: карантин без копии / «Очистить все» ==========

  group('P1-2: main-карантин, видимость и «Очистить все»', () {
    List<File> mainCopies(String base) => tempDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path
            .split(RegExp(r'[\\/]'))
            .last
            .startsWith('$base.corrupt-'))
        .toList();

    /// Эмуляция `_CorruptionDialogState._clearAll` (та же семантика:
    /// каждый base отдельно, ошибки собираются, обработка продолжается).
    Future<List<String>> clearAll(AppDataStore store) async {
      final errors = <String>[];
      for (final info in [...?store.corruptionCache]) {
        try {
          for (final file in info.corruptFiles) {
            await store.deleteCorruptFile(info.base, file.file);
          }
          if (info.hasPending) {
            await store.dismissQuarantine(info.base);
          }
        } catch (e) {
          errors.add('${info.base}.json: $e');
        }
      }
      return errors;
    }

    test('H: restart без разрешения → дефолты не созданы, '
        'app_state не перезаписан, копия одна', () async {
      final store1 = await bootstrap(preFiles: {
        'profiles.json': 'not json',
      });

      expect(store1.profiles, isEmpty);
      expect(store1.canMutate, isFalse);
      expect(
        store1.corruptionCache!.any((i) => i.base == 'profiles'),
        isTrue,
      );
      final appStateFile = File('${tempDir.path}/app_state.json');
      final appStateBytes =
          await appStateFile.exists() ? await appStateFile.readAsString() : null;
      expect(mainCopies('profiles'), hasLength(1));

      final store2 = await bootstrap();

      expect(
        store2.profiles,
        isEmpty,
        reason: 'дефолтный «Основной» не должен создаваться при карантине',
      );
      expect(store2.canMutate, isFalse);
      expect(
        store2.corruptionCache!.any((i) => i.base == 'profiles'),
        isTrue,
      );
      expect(
        await File('${tempDir.path}/app_state.json').exists(),
        appStateBytes != null,
        reason: 'второй запуск не создаёт/не перезаписывает app_state',
      );
      if (appStateBytes != null) {
        expect(
          await File('${tempDir.path}/app_state.json').readAsString(),
          appStateBytes,
        );
      }
      expect(mainCopies('profiles'), hasLength(1));
    });

    test('P: карантин без копии виден в кэше', () async {
      await File('${tempDir.path}/profiles.json').writeAsString('not json');
      final store = await bootstrap();
      final info = store.corruptionCache!
          .firstWhere((i) => i.base == 'profiles');
      expect(info.mainQuarantined, isTrue);

      await expectLater(
        () => store.deleteCorruptFile(
          'profiles',
          info.corruptFiles.single.file,
        ),
        throwsA(isA<RepositoryDeleteRefusedException>()),
      );

      final after = store.corruptionCache!
          .firstWhere((i) => i.base == 'profiles');
      expect(after.corruptFiles, hasLength(1));
      expect(after.hasPending, isFalse);
      expect(after.mainQuarantined, isTrue,
          reason: 'карантин не разрешён — состояние остаётся видимым');
      expect(mainCopies('profiles'), hasLength(1));
    });

    test('Q: «Очистить все» — leaf разрешается, reference остаётся',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      await File('${tempDir.path}/profiles.json').writeAsString('not json');
      final store = await bootstrap();
      expect(mainCopies('workouts'), hasLength(1));
      expect(mainCopies('profiles'), hasLength(1));

      final errors = await clearAll(store);

      expect(errors, hasLength(1));
      expect(errors.single, contains('profiles'));
      // leaf: main перезаписан текущими (пустыми) entries, копия сохранена.
      expect(
        await File('${tempDir.path}/workouts.json').readAsString(),
        '[]',
      );
      expect(mainCopies('workouts'), isEmpty);
      // reference: main не изменён, последняя копия не удалена.
      expect(
        await File('${tempDir.path}/profiles.json').readAsString(),
        'not json',
      );
      expect(mainCopies('profiles'), hasLength(1));
      final profilesInfo = store.corruptionCache!
          .firstWhere((i) => i.base == 'profiles');
      expect(profilesInfo.mainQuarantined, isTrue);
      expect(
        store.corruptionCache!.any((i) => i.base == 'workouts'),
        isFalse,
      );
    });

    test('R: «Очистить все» — частичный сбой не мешает остальным',
        () async {
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      await File('${tempDir.path}/measurements.json')
          .writeAsString('not json');
      // Инъекция сбоя: temp-цель для workouts занята директорией →
      // dismiss-on-delete упадёт с RepositoryIoException.
      await Directory('${tempDir.path}/workouts.json.tmp').create();
      final store = await bootstrap();

      final errors = await clearAll(store);

      expect(errors, hasLength(1));
      expect(errors.single, contains('workouts'));
      // Сбойная база: копия на месте, карантин не разрешён.
      final workoutsInfo = store.corruptionCache!
          .firstWhere((i) => i.base == 'workouts');
      expect(workoutsInfo.corruptFiles, hasLength(1));
      expect(workoutsInfo.mainQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/workouts.json').readAsString(),
        'not json',
      );
      // Остальные базы обработаны.
      expect(
        store.corruptionCache!.any((i) => i.base == 'measurements'),
        isFalse,
      );
      expect(
        await File('${tempDir.path}/measurements.json').readAsString(),
        '[]',
      );
    });
  });

  // ==================== P2-3: hasBackupWorthyData ====================

  group('hasBackupWorthyData', () {
    WorkoutEntry workoutFor(int exerciseId) => WorkoutEntry(
          id: 0,
          date: '2026-10-29',
          exerciseId: exerciseId,
          sets: 3,
          reps: 8,
          weight: 50,
        );

    test('A: свежий bootstrap → false', () async {
      final store = await bootstrap();
      expect(store.hasBackupWorthyData, isFalse);
    });

    test('B: только тренировка → true', () async {
      final store = await bootstrap();
      await store.addWorkout(workoutFor(store.exercises.first.id));
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('C: только измерение / только день → true', () async {
      final withMeasurement = await bootstrap();
      await withMeasurement.addMeasurement(MeasurementEntry(
        id: 0,
        categoryId: withMeasurement.measurementCategories.first.id,
        value: 80.0,
        date: '2026-10-29',
      ));
      expect(withMeasurement.hasBackupWorthyData, isTrue);

      final withDay = await bootstrap();
      await withDay.addTrainingDay(
        TrainingDayEntry(id: 0, name: 'Day', exercises: []),
      );
      expect(withDay.hasBackupWorthyData, isTrue);
    });

    test('D: только patchSettings → true', () async {
      final store = await bootstrap();
      await store.patchSettings(const SettingsPatch(weight: 80.0));
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('E: переименованный профиль → true', () async {
      final store = await bootstrap();
      final profile = store.profiles.first;
      await store.updateProfile(
        profile.id,
        profile.copyWith(name: 'Мой профиль'),
      );
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('F: профиль с иконкой → true', () async {
      final store = await bootstrap();
      final profile = store.profiles.first;
      await store.updateProfile(
        profile.id,
        profile.copyWith(iconPath: 'icon_test.png'),
      );
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('G: второй профиль → true', () async {
      final store = await bootstrap();
      await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('H: добавленное упражнение / переименованная категория / '
        'cardio / удалённая категория / категория измерений → true',
        () async {
      final addedExercise = await bootstrap();
      await addedExercise.addExercise(ExerciseEntry(
        id: 0,
        name: 'Новое упражнение',
        categoryId: addedExercise.categories.first.id,
      ));
      expect(addedExercise.hasBackupWorthyData, isTrue);

      final renamedCategory = await bootstrap();
      final cat = renamedCategory.categories.first;
      await renamedCategory.updateCategory(
        cat.id,
        CategoryEntry(id: cat.id, name: 'Другое имя', cardio: cat.cardio),
      );
      expect(renamedCategory.hasBackupWorthyData, isTrue);

      final cardio = await bootstrap();
      final c2 = cardio.categories.first;
      await cardio.updateCategory(
        c2.id,
        CategoryEntry(id: c2.id, name: c2.name, cardio: 1),
      );
      expect(cardio.hasBackupWorthyData, isTrue);

      final removedCategory = await bootstrap();
      await removedCategory.deleteCategory(removedCategory.categories.first.id);
      expect(removedCategory.hasBackupWorthyData, isTrue);

      final measurementCategory = await bootstrap();
      final mc = measurementCategory.measurementCategories.first;
      await measurementCategory.updateMeasurementCategory(
        mc.id,
        MeasurementCategoryEntry(
          id: mc.id,
          name: mc.name,
          targetValue: 42.0,
        ),
      );
      expect(measurementCategory.hasBackupWorthyData, isTrue);
    });

    test('I: добавленная day-категория → true', () async {
      final store = await bootstrap();
      await store.addDayCategory(DayCategoryEntry(id: 0, name: 'День'));
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('J: изменения откатаны → false', () async {
      final store = await bootstrap();
      final exerciseId = store.exercises.first.id;
      // Тренировка — добавлена и удалена.
      await store.addWorkout(workoutFor(exerciseId));
      await store.bulkDeleteWorkouts([store.workouts.first.id]);
      // Настройки — записаны и очищены.
      await store.patchSettings(const SettingsPatch(weight: 80.0));
      await store.clearSettings();
      // Второй профиль — добавлен и удалён.
      await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
      final second = store.profiles.firstWhere((p) => p.name == 'Second');
      await store.deleteProfile(second.id);

      expect(store.workouts, isEmpty);
      expect(store.allSettings, isEmpty);
      expect(store.profiles, hasLength(1));
      expect(store.hasBackupWorthyData, isFalse);
    });

    test('K: смена exercise.categoryId на другую существующую категорию '
        '(имя не менялось) → true', () async {
      final store = await bootstrap();
      final exercise = store.exercises.first; // «Пулловер…» → Спина
      final otherCategory = store.categories.firstWhere(
        (c) => c.name != 'Спина',
      );
      await store.updateExercise(
        exercise.id,
        exercise.copyWith(categoryId: otherCategory.id),
      );
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('L: guard — defaultExerciseCategoryMap покрывает все '
        'defaultExerciseNames, values ⊆ defaultCategoryNames', () {
      expect(
        defaultExerciseCategoryMap.length,
        defaultExerciseNames.length,
      );
      for (final name in defaultExerciseNames) {
        expect(
          defaultExerciseCategoryMap.containsKey(name),
          isTrue,
          reason: 'нет дефолтной категории для «$name»',
        );
      }
      final categoryNames = defaultCategoryNames.toSet();
      for (final value in defaultExerciseCategoryMap.values) {
        expect(
          categoryNames.contains(value),
          isTrue,
          reason: '«$value» нет среди defaultCategoryNames',
        );
      }
      for (final name in defaultCardioCategoryNames) {
        expect(
          categoryNames.contains(name),
          isTrue,
          reason: 'cardio-категория «$name» отсутствует среди дефолтов',
        );
      }
    });

    test('M: карантин → true (restore не должен затирать битый main '
        'без авто-бэкапа)', () async {
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      final store = await bootstrap();
      expect(store.corruptionCache, isNotEmpty);
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('M2: pending без записей → true', () async {
      await File('${tempDir.path}/workouts.json')
          .writeAsString('[{"id":1,"profileId":1,"date":"2026-10-29",'
              '"exerciseId":1,"sets":3,"reps":8,"weight":50.0}]');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString('[]');
      final store = await bootstrap();
      expect(store.hasAnyPendingRecovery, isTrue);
      expect(store.workouts, isEmpty);
      expect(store.hasBackupWorthyData, isTrue);
    });

    test('N: настройки только у неактивного профиля → true', () async {
      await File('${tempDir.path}/settings.json').writeAsString(
        '[{"id":1,"profileId":999,"weightKg":80.0}]',
      );
      final store = await bootstrap();
      expect(store.profiles, hasLength(1));
      expect(store.settings, isNull, reason: 'у активного профиля нет настроек');
      expect(store.allSettings, isNotEmpty);
      expect(store.hasBackupWorthyData, isTrue);
    });
  });

  // ==================== P2-3: seam restoreHadData ====================

  group('BackupManager.restoreHadData (seam)', () {
    test('свежий store → false', () async {
      final store = await bootstrap();
      expect(BackupManager.restoreHadData(store), isFalse);
    });

    test('только настройки → true', () async {
      final store = await bootstrap();
      await store.patchSettings(const SettingsPatch(weight: 80.0));
      expect(BackupManager.restoreHadData(store), isTrue);
    });
  });

  // ==================== T-1: update* справочников ====================

  group('update reference tables', () {
    test('A: updateExercise меняет name/categoryId, пишет файл, '
        'инкрементит exercisesVersion', () async {
      final store = await bootstrap();
      final exercise = store.exercises.first;
      final otherCategory =
          store.categories.firstWhere((c) => c.name != 'Спина');
      final version = store.exercisesVersion;

      await store.updateExercise(
        exercise.id,
        exercise.copyWith(
          name: 'Переименовано',
          categoryId: otherCategory.id,
        ),
      );

      expect(store.exercisesVersion, version + 1);
      final updated =
          store.exercises.firstWhere((e) => e.id == exercise.id);
      expect(updated.name, 'Переименовано');
      expect(updated.categoryId, otherCategory.id);
      final raw =
          await File('${tempDir.path}/exercises.json').readAsString();
      expect(raw, contains('Переименовано'));
    });

    test('B: updateCategory (name, cardio) → обновлено, '
        'categoriesVersion++', () async {
      final store = await bootstrap();
      final category = store.categories.first;
      final version = store.categoriesVersion;

      await store.updateCategory(
        category.id,
        CategoryEntry(id: category.id, name: 'Новая', cardio: 1),
      );

      expect(store.categoriesVersion, version + 1);
      final updated =
          store.categories.firstWhere((c) => c.id == category.id);
      expect(updated.name, 'Новая');
      expect(updated.cardio, 1);
      expect(
        await File('${tempDir.path}/categories.json').readAsString(),
        contains('Новая'),
      );
    });

    test('C: updateDayCategory → обновлено', () async {
      final store = await bootstrap();
      final id = await store.addDayCategory(
        DayCategoryEntry(id: 0, name: 'Старое'),
      );

      await store.updateDayCategory(id, DayCategoryEntry(id: id, name: 'Новое'));

      expect(store.dayCategories.firstWhere((c) => c.id == id).name, 'Новое');
      expect(
        await File('${tempDir.path}/day_categories.json').readAsString(),
        contains('Новое'),
      );
    });

    test('D: updateMeasurementCategory (name, targetValue) → обновлено',
        () async {
      final store = await bootstrap();
      final category = store.measurementCategories.first;

      await store.updateMeasurementCategory(
        category.id,
        MeasurementCategoryEntry(
          id: category.id,
          name: 'Новая категория',
          targetValue: 42.0,
        ),
      );

      final updated = store.measurementCategories
          .firstWhere((c) => c.id == category.id);
      expect(updated.name, 'Новая категория');
      expect(updated.targetValue, 42.0);
      expect(
        await File('${tempDir.path}/measurement_categories.json')
            .readAsString(),
        contains('Новая категория'),
      );
    });

    test('E: pending-переход при карантине exercises.json '
        '(валидный main + битый pending)', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json': '[{"id":1,"currentProfileId":1,'
            '"schemaVersion":${AppState.currentSchemaVersion}}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'exercises.json': '[{"id":1,"name":"Жим","categoryId":0}]',
        'exercises.json.recovery-pending.json': 'not json',
      });
      expect(store.exercises, hasLength(1));
      expect(store.hasAnyPendingRecovery, isFalse,
          reason: 'битый pending переименован');

      await expectLater(
        () => store.updateExercise(
          1,
          ExerciseEntry(id: 1, name: 'Жим2', categoryId: 0),
        ),
        throwsA(isA<PendingWriteExceptionVoid>()),
      );

      expect(store.hasAnyPendingRecovery, isTrue);
      expect(store.exercises.single.name, 'Жим2',
          reason: 'изменение в памяти применилось');
    });
  });

  // ==================== T-1: refresh* ====================

  group('refresh*', () {
    test('refreshCategories: внешнее изменение → список, версия, notify',
        () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.categoriesVersion;
      final before = store.categories.length;

      await store.categoriesRepository.addAll(
        <CategoryEntry>[CategoryEntry(id: 0, name: 'Внешняя')],
      );
      expect(store.categories.length, before, reason: 'кэш ещё старый');

      await store.refreshCategories();

      expect(store.categories.length, before + 1);
      expect(store.categories.last.name, 'Внешняя');
      expect(store.categoriesVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshExercises', () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.exercisesVersion;
      final before = store.exercises.length;

      await store.exercisesRepository.addAll(
        <ExerciseEntry>[ExerciseEntry(id: 0, name: 'Внешнее', categoryId: 0)],
      );
      expect(store.exercises.length, before);

      await store.refreshExercises();

      expect(store.exercises.length, before + 1);
      expect(store.exercisesVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshTrainingDays', () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.trainingDaysVersion;

      await store.trainingDaysRepository.addAll(<TrainingDayEntry>[
        TrainingDayEntry(
          id: 0,
          profileId: store.currentProfileId,
          name: 'Внешний день',
          exercises: [],
        ),
      ]);
      expect(store.trainingDays, isEmpty);

      await store.refreshTrainingDays();

      expect(store.trainingDays.single.name, 'Внешний день');
      expect(store.trainingDaysVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshWorkouts', () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.workoutsVersion;

      await store.workoutsRepository.addAll(<WorkoutEntry>[
        WorkoutEntry(
          id: 0,
          profileId: store.currentProfileId,
          date: '2026-10-29',
          exerciseId: store.exercises.first.id,
          sets: 3,
          reps: 8,
          weight: 50,
        ),
      ]);
      expect(store.workouts, isEmpty);

      await store.refreshWorkouts();

      expect(store.workouts, hasLength(1));
      expect(store.workoutsVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshMeasurements', () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.measurementsVersion;

      await store.measurementsRepository.addAll(<MeasurementEntry>[
        MeasurementEntry(
          id: 0,
          profileId: store.currentProfileId,
          categoryId: store.measurementCategories.first.id,
          value: 80.0,
          date: '2026-10-29',
        ),
      ]);
      expect(store.measurements, isEmpty);

      await store.refreshMeasurements();

      expect(store.measurements, hasLength(1));
      expect(store.measurementsVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshMeasurementCategories', () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.measurementCategoriesVersion;
      final before = store.measurementCategories.length;

      await store.measurementCategoriesRepository.addAll(
        <MeasurementCategoryEntry>[
          MeasurementCategoryEntry(id: 0, name: 'Внешняя'),
        ],
      );
      expect(store.measurementCategories.length, before);

      await store.refreshMeasurementCategories();

      expect(store.measurementCategories.length, before + 1);
      expect(store.measurementCategoriesVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshDayCategories', () async {
      final store = await bootstrap();
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.dayCategoriesVersion;

      await store.dayCategoriesRepository.addAll(
        <DayCategoryEntry>[DayCategoryEntry(id: 0, name: 'Внешняя')],
      );
      expect(store.dayCategories, isEmpty);

      await store.refreshDayCategories();

      expect(store.dayCategories.single.name, 'Внешняя');
      expect(store.dayCategoriesVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshProfiles', () async {
      final store = await bootstrap();
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.profilesVersion;
      final before = store.profiles.length;

      await store.refreshProfiles();

      expect(store.profiles.length, before);
      expect(store.profilesVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });

    test('refreshSettings: список из менеджера, версия, notify', () async {
      final store = await bootstrap();
      await store.patchSettings(const SettingsPatch(weight: 80.0));
      var notified = 0;
      store.addListener(() => notified++);
      final version = store.settingsVersion;

      await store.refreshSettings();

      expect(store.settings, isNotNull);
      expect(store.settingsVersion, version + 1);
      expect(notified, greaterThanOrEqualTo(1));
    });
  });

  // ==================== exerciseIsCardioMap / isExerciseCardio ====================

  group('exerciseIsCardioMap / isExerciseCardio', () {
    test('карта заполняется при инициализации', () async {
      final store = await bootstrap();
      expect(store.exerciseIsCardioMap, isNotEmpty);
    });

    test('isExerciseCardio возвращает true для cardio-категории', () async {
      final store = await bootstrap();
      // Своя категория и упражнение: дефолтные данные не гарантируют,
      // что в кардио-категории есть упражнение.
      final cardioCategoryId = await store.addCategory(
        CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
      );
      final exerciseId = await store.addExercise(
        ExerciseEntry(id: 0, name: 'Бег', categoryId: cardioCategoryId),
      );

      expect(store.isExerciseCardio(exerciseId), isTrue);
    });

    test('isExerciseCardio возвращает false для силовой категории', () async {
      final store = await bootstrap();
      final strengthCategoryId = await store.addCategory(
        CategoryEntry(id: 0, name: 'Силовая', cardio: 0),
      );
      final exerciseId = await store.addExercise(
        ExerciseEntry(id: 0, name: 'Жим', categoryId: strengthCategoryId),
      );

      expect(store.isExerciseCardio(exerciseId), isFalse);
    });

    test('isExerciseCardio с несуществующим упражнением → false', () async {
      final store = await bootstrap();
      expect(store.isExerciseCardio(999), isFalse);
    });
  });

  // ==================== Откат каскадов ====================

  group('каскад: откат при сбое', () {
    /// Store на in-memory репозиториях с настоящими batch-операциями.
    /// Кэш заполняется публичными `refresh*`: `init()` пересоздал бы
    /// менеджеры и потерял внедрённые фейки.
    Future<AppDataStore> buildStore({
      required StatefulRepository<TrainingDayEntry> trainingDays,
      required StatefulRepository<WorkoutEntry> workouts,
      required StatefulRepository<MeasurementEntry> measurements,
      required StatefulRepository<SettingsEntry> settings,
      required StatefulRepository<ProfileEntry> profiles,
      StatefulRepository<AppState>? appState,
      StatefulRepository<ExerciseEntry>? exercises,
      StatefulRepository<CategoryEntry>? categories,
      StatefulRepository<MeasurementCategoryEntry>? measurementCategories,
      StatefulRepository<DayCategoryEntry>? dayCategories,
      int initialProfileId = 1,
    }) async {
      final store = AppDataStore.withManagers(
        exerciseManager: exercises ?? StatefulRepository<ExerciseEntry>(),
        categoryManager: categories ?? StatefulRepository<CategoryEntry>(),
        trainingDayManager: trainingDays,
        workoutManager: workouts,
        settingsManager: settings,
        measurementCategoryManager: measurementCategories ??
            StatefulRepository<MeasurementCategoryEntry>(),
        measurementManager: measurements,
        dayCategoryManager: dayCategories ?? StatefulRepository<DayCategoryEntry>(),
        profileManager: profiles,
        appStateManager: appState ?? StatefulRepository<AppState>(),
        initialProfileId: initialProfileId,
      );
      await store.refreshProfiles();
      await store.refreshTrainingDays();
      await store.refreshWorkouts();
      await store.refreshMeasurements();
      await store.refreshSettings();
      await store.refreshExercises();
      await store.refreshCategories();
      await store.refreshMeasurementCategories();
      await store.refreshDayCategories();
      return store;
    }

    WorkoutEntry workout(int id, {int exerciseId = 1}) => WorkoutEntry(
          id: id,
          profileId: 1,
          date: '2026-01-0$id',
          exerciseId: exerciseId,
          sets: 3,
          reps: 10,
          weight: 10.0,
        );

    test('deleteProfile: сбой workouts → менеджеры и кэш возвращены', () async {
      final trainingDays = StatefulRepository<TrainingDayEntry>(entries: [
        TrainingDayEntry(id: 1, profileId: 1, name: 'd1', exercises: const []),
        TrainingDayEntry(id: 2, profileId: 2, name: 'd2', exercises: const []),
      ]);
      final workouts = StatefulRepository<WorkoutEntry>(
        entries: [workout(1), workout(2)],
        failOnWrite: 1,
      );
      final measurements = StatefulRepository<MeasurementEntry>(entries: [
        MeasurementEntry(
          id: 1,
          profileId: 1,
          categoryId: 1,
          value: 70.0,
          date: '2026-01-01',
        ),
      ]);
      final settings = StatefulRepository<SettingsEntry>(entries: [
        SettingsEntry(id: 1, profileId: 1),
        SettingsEntry(id: 2, profileId: 2),
      ]);
      final profiles = StatefulRepository<ProfileEntry>(entries: [
        ProfileEntry(id: 1, name: 'A'),
        ProfileEntry(id: 2, name: 'B'),
      ]);

      final store = await buildStore(
        trainingDays: trainingDays,
        workouts: workouts,
        measurements: measurements,
        settings: settings,
        profiles: profiles,
      );

      await expectLater(
        store.deleteProfile(1),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(store.profiles.map((p) => p.id), unorderedEquals([1, 2]));
      expect(store.trainingDays.map((d) => d.id), unorderedEquals([1]));
      expect(store.workouts.map((w) => w.id), unorderedEquals([1, 2]));
      expect(store.measurements, hasLength(1));
      expect(store.settings, isNotNull);
      expect(store.currentProfileId, 1);
      expect(trainingDays.getAllEntries(), hasLength(2));
      expect(workouts.getAllEntries(), hasLength(2));
    });

    test('deleteProfile: сбой _saveAppState → профиль и иконка на месте',
        () async {
      final iconsDir = Directory('${tempDir.path}/icons');
      await iconsDir.create(recursive: true);
      final icon = File('${iconsDir.path}/ava.png');
      await icon.writeAsBytes([1, 2, 3]);

      final trainingDays = StatefulRepository<TrainingDayEntry>(entries: [
        TrainingDayEntry(id: 1, profileId: 1, name: 'd1', exercises: const []),
      ]);
      final workouts = StatefulRepository<WorkoutEntry>(entries: [workout(1)]);
      final measurements = StatefulRepository<MeasurementEntry>();
      final settings = StatefulRepository<SettingsEntry>(entries: [
        SettingsEntry(id: 1, profileId: 1),
      ]);
      final profiles = StatefulRepository<ProfileEntry>(entries: [
        ProfileEntry(id: 1, name: 'A', iconPath: 'ava.png'),
        ProfileEntry(id: 2, name: 'B'),
      ]);
      final appState = StatefulRepository<AppState>(
        entries: [
          AppState(
            id: 1,
            currentProfileId: 1,
            schemaVersion: AppState.currentSchemaVersion,
          ),
        ],
        failOnWrite: 1,
      );

      final store = await buildStore(
        trainingDays: trainingDays,
        workouts: workouts,
        measurements: measurements,
        settings: settings,
        profiles: profiles,
        appState: appState,
      );

      await expectLater(
        store.deleteProfile(1),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(store.profiles.map((p) => p.id), unorderedEquals([1, 2]));
      expect(store.currentProfileId, 1);
      expect(store.workouts, hasLength(1));
      expect(await icon.exists(), isTrue);
    });

    test('deleteExercise: сбой workouts → дни и упражнения восстановлены',
        () async {
      final exercises = StatefulRepository<ExerciseEntry>(entries: [
        ExerciseEntry(id: 5, name: 'e5', categoryId: 1),
        ExerciseEntry(id: 6, name: 'e6', categoryId: 1),
      ]);
      final trainingDays = StatefulRepository<TrainingDayEntry>(entries: [
        TrainingDayEntry(
          id: 1,
          profileId: 1,
          name: 'd1',
          exercises: [
            PlannedExercise(
              id: 0,
              exerciseId: 5,
              sets: 3,
              reps: 10,
              weight: 10.0,
            ),
            PlannedExercise(
              id: 0,
              exerciseId: 6,
              sets: 3,
              reps: 10,
              weight: 10.0,
            ),
          ],
        ),
      ]);
      final workouts = StatefulRepository<WorkoutEntry>(
        entries: [workout(1, exerciseId: 5), workout(2, exerciseId: 6)],
        failOnWrite: 1,
      );

      final store = await buildStore(
        trainingDays: trainingDays,
        workouts: workouts,
        measurements: StatefulRepository<MeasurementEntry>(),
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        exercises: exercises,
      );

      await expectLater(
        store.deleteExercise(5),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(store.exercises.map((e) => e.id), unorderedEquals([5, 6]));
      expect(store.workouts, hasLength(2));
      expect(
        store.trainingDays.single.exercises.map((e) => e.exerciseId),
        unorderedEquals([5, 6]),
      );
      // Кэш store при сбое до refresh* ещё пред-op, поэтому проверяем
      // и менеджеры — источник истины для отката.
      expect(exercises.getAllEntries(), hasLength(2));
      expect(
        trainingDays
            .getAllEntries()
            .single
            .exercises
            .map((e) => e.exerciseId),
        unorderedEquals([5, 6]),
      );
      expect(workouts.getAllEntries(), hasLength(2));
    });

    test('deleteCategory: сбой categories → упражнения восстановлены',
        () async {
      final exercises = StatefulRepository<ExerciseEntry>(entries: [
        ExerciseEntry(id: 1, name: 'e1', categoryId: 7),
      ]);
      final categories = StatefulRepository<CategoryEntry>(
        entries: [CategoryEntry(id: 7, name: 'cat7')],
        failOnWrite: 1,
      );

      final store = await buildStore(
        trainingDays: StatefulRepository<TrainingDayEntry>(),
        workouts: StatefulRepository<WorkoutEntry>(),
        measurements: StatefulRepository<MeasurementEntry>(),
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        exercises: exercises,
        categories: categories,
      );

      await expectLater(
        store.deleteCategory(7),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(store.categories.map((c) => c.id), contains(7));
      expect(store.exercises.single.categoryId, 7);
      expect(categories.getAllEntries().map((c) => c.id), contains(7));
      expect(exercises.getAllEntries().single.categoryId, 7);
    });

    test(
        'deleteMeasurementCategory: сбой категории → измерения восстановлены',
        () async {
      final measurements = StatefulRepository<MeasurementEntry>(entries: [
        MeasurementEntry(
          id: 1,
          profileId: 1,
          categoryId: 7,
          value: 70.0,
          date: '2026-01-01',
        ),
      ]);
      final measurementCategories =
          StatefulRepository<MeasurementCategoryEntry>(
        entries: [MeasurementCategoryEntry(id: 7, name: 'm7')],
        failOnWrite: 1,
      );

      final store = await buildStore(
        trainingDays: StatefulRepository<TrainingDayEntry>(),
        workouts: StatefulRepository<WorkoutEntry>(),
        measurements: measurements,
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        measurementCategories: measurementCategories,
      );

      await expectLater(
        store.deleteMeasurementCategory(7),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(store.measurementCategories.map((c) => c.id), contains(7));
      expect(store.measurements, hasLength(1));
      expect(
        measurementCategories.getAllEntries().map((c) => c.id),
        contains(7),
      );
      expect(measurements.getAllEntries(), hasLength(1));
    });

    test('deleteDayCategory: сбой удаления категории → дни восстановлены',
        () async {
      final trainingDays = StatefulRepository<TrainingDayEntry>(entries: [
        TrainingDayEntry(
          id: 1,
          profileId: 1,
          name: 'd1',
          exercises: const [],
          categoryId: 7,
          comment: 'keep me',
        ),
        TrainingDayEntry(
          id: 2,
          profileId: 2,
          name: 'd2',
          exercises: const [],
          categoryId: 8,
          comment: 'other',
        ),
      ]);
      final dayCategories = StatefulRepository<DayCategoryEntry>(
        entries: [DayCategoryEntry(id: 7, name: 'c7')],
        failOnWrite: 1,
      );
      final store = await buildStore(
        trainingDays: trainingDays,
        workouts: StatefulRepository<WorkoutEntry>(),
        measurements: StatefulRepository<MeasurementEntry>(),
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        dayCategories: dayCategories,
      );
      final versionsBefore = store.trainingDaysVersion;
      final dayVersionsBefore = store.dayCategoriesVersion;

      await expectLater(
        store.deleteDayCategory(7),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(dayCategories.getAllEntries().map((c) => c.id), contains(7));
      expect(store.dayCategories.map((c) => c.id), contains(7));
      final restored = trainingDays.getAllEntries().firstWhere((d) => d.id == 1);
      expect(restored.categoryId, 7);
      expect(restored.profileId, 1);
      expect(restored.comment, 'keep me');
      final cached = store.trainingDays.firstWhere((d) => d.id == 1);
      expect(cached.categoryId, 7);
      expect(cached.comment, 'keep me');
      expect(store.trainingDaysVersion, greaterThan(versionsBefore));
      expect(store.dayCategoriesVersion, greaterThan(dayVersionsBefore));
    });

    test('deleteDayCategory: сбой updateAll дней → категория не удалена',
        () async {
      final trainingDays = StatefulRepository<TrainingDayEntry>(
        entries: [
          TrainingDayEntry(
            id: 1,
            profileId: 1,
            name: 'd1',
            exercises: const [],
            categoryId: 7,
            comment: 'c',
          ),
        ],
        failOnWrite: 1,
      );
      final dayCategories = StatefulRepository<DayCategoryEntry>(
        entries: [DayCategoryEntry(id: 7, name: 'c7')],
      );
      final store = await buildStore(
        trainingDays: trainingDays,
        workouts: StatefulRepository<WorkoutEntry>(),
        measurements: StatefulRepository<MeasurementEntry>(),
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        dayCategories: dayCategories,
      );

      await expectLater(
        store.deleteDayCategory(7),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(dayCategories.writes, 0,
          reason: 'категория не должна удаляться после сбоя updateAll');
      expect(store.dayCategories.map((c) => c.id), contains(7));
      expect(trainingDays.getAllEntries().single.categoryId, 7);
      expect(store.trainingDays.single.categoryId, 7);
    });

    test('deleteDayCategory: нет связанных дней → категория удаляется',
        () async {
      final dayCategories = StatefulRepository<DayCategoryEntry>(
        entries: [DayCategoryEntry(id: 7, name: 'c7')],
      );
      final store = await buildStore(
        trainingDays: StatefulRepository<TrainingDayEntry>(),
        workouts: StatefulRepository<WorkoutEntry>(),
        measurements: StatefulRepository<MeasurementEntry>(),
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        dayCategories: dayCategories,
      );

      await store.deleteDayCategory(7);

      expect(store.dayCategories, isEmpty);
      expect(dayCategories.getAllEntries(), isEmpty);
    });

    test('deleteDayCategory: порядок updateAll(дни) → deleteEntry(категория)',
        () async {
      final log = <String>[];
      final trainingDays = StatefulRepository<TrainingDayEntry>(
        entries: [
          TrainingDayEntry(
            id: 1,
            profileId: 1,
            name: 'd1',
            exercises: const [],
            categoryId: 7,
          ),
        ],
        log: log,
        label: 'days',
      );
      final dayCategories = StatefulRepository<DayCategoryEntry>(
        entries: [DayCategoryEntry(id: 7, name: 'c7')],
        log: log,
        label: 'cats',
      );
      final store = await buildStore(
        trainingDays: trainingDays,
        workouts: StatefulRepository<WorkoutEntry>(),
        measurements: StatefulRepository<MeasurementEntry>(),
        settings: StatefulRepository<SettingsEntry>(),
        profiles: StatefulRepository<ProfileEntry>(entries: [
          ProfileEntry(id: 1, name: 'A'),
          ProfileEntry(id: 2, name: 'B'),
        ]),
        dayCategories: dayCategories,
      );

      await store.deleteDayCategory(7);

      expect(
        log.indexOf('days.updateAll'),
        lessThan(log.indexOf('cats.deleteEntry')),
      );
    });
  });

  // ==================== UTF-8 main: restart/reload/legacy ====================

  group('UTF-8 main: restart/reload/legacy', () {
    const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

    Future<void> writeBad(String fileName) =>
        File('${tempDir.path}/$fileName').writeAsBytes(badBytes);

    File file(String name) => File('${tempDir.path}/$name');

    List<File> corruptFiles(String base, {bool pending = false}) => tempDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.split(RegExp(r'[\\/]')).last.startsWith(
              pending
                  ? '$base.recovery-pending.corrupt-'
                  : '$base.corrupt-',
            ))
        .toList();

    CorruptionInfo infoFor(AppDataStore store, String base) =>
        store.corruptionCache!.firstWhere((i) => i.base == base);

    WorkoutEntry workout(int exerciseId, {String date = '2026-09-19'}) =>
        WorkoutEntry(
          id: 0,
          date: date,
          exerciseId: exerciseId,
          sets: 3,
          reps: 10,
          weight: 50.0,
        );

    test('workouts: restart1→restart2 сохраняет main, копию и активный '
        'карантин; запись идёт в pending', () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      expect(s1.workouts, hasLength(1));
      await writeBad('workouts.json');

      final s2 = await bootstrap();
      expect(s2.workouts, isEmpty);
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
      expect(s2.hasAnyUnresolvedQuarantine, isTrue);
      final i2 = infoFor(s2, 'workouts');
      expect(i2.wasQuarantined, isTrue);
      expect(i2.mainQuarantined, isTrue);

      await expectLater(
        () => s2.addWorkout(workout(exId, date: '2026-09-20')),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(
        await file('workouts.json.recovery-pending.json').exists(),
        isTrue,
      );
      expect(corruptFiles('workouts'), hasLength(1));

      final s3 = await bootstrap();
      expect(s3.workouts, hasLength(1));
      expect(s3.workouts.single.date, '2026-09-20');
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
      expect(s3.hasAnyUnresolvedQuarantine, isTrue);
      final i3 = infoFor(s3, 'workouts');
      expect(i3.wasQuarantined, isTrue);
      expect(i3.mainQuarantined, isTrue);
      expect(i3.hasPending, isTrue);

      // Pending уже есть — повторного false→true throw нет.
      await s3.addWorkout(workout(exId, date: '2026-09-21'));
      expect(await file('workouts.json').readAsBytes(), badBytes);

      final s4 = await bootstrap();
      expect(
        (s4.workouts.map((w) => w.date).toList()..sort()),
        ['2026-09-20', '2026-09-21'],
      );
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
    });

    test('measurements: restart-инварианты leaf', () async {
      final s1 = await bootstrap();
      await s1.addMeasurement(MeasurementEntry(
        id: 0,
        categoryId: s1.measurementCategories.first.id,
        value: 80.0,
        date: '2026-09-19',
      ));
      expect(s1.measurements, hasLength(1));
      await writeBad('measurements.json');

      final s2 = await bootstrap();
      expect(s2.measurements, isEmpty);
      expect(await file('measurements.json').readAsBytes(), badBytes);
      expect(corruptFiles('measurements'), hasLength(1));
      expect(infoFor(s2, 'measurements').wasQuarantined, isTrue);
      expect(infoFor(s2, 'measurements').mainQuarantined, isTrue);
      await expectLater(
        () => s2.addMeasurement(MeasurementEntry(
          id: 0,
          categoryId: s2.measurementCategories.first.id,
          value: 81.0,
          date: '2026-09-20',
        )),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('measurements.json').readAsBytes(), badBytes);

      final s3 = await bootstrap();
      expect(s3.measurements, hasLength(1));
      expect(s3.measurements.single.date, '2026-09-20');
      expect(await file('measurements.json').readAsBytes(), badBytes);
      expect(corruptFiles('measurements'), hasLength(1));
      expect(infoFor(s3, 'measurements').wasQuarantined, isTrue);
      expect(infoFor(s3, 'measurements').mainQuarantined, isTrue);
    });

    test('trainingday: restart-инварианты leaf', () async {
      final s1 = await bootstrap();
      await s1.addTrainingDay(
        TrainingDayEntry(id: 0, name: 'Day', exercises: []),
      );
      expect(s1.trainingDays, hasLength(1));
      await writeBad('trainingday.json');

      final s2 = await bootstrap();
      expect(s2.trainingDays, isEmpty);
      expect(await file('trainingday.json').readAsBytes(), badBytes);
      expect(corruptFiles('trainingday'), hasLength(1));
      expect(infoFor(s2, 'trainingday').wasQuarantined, isTrue);
      expect(infoFor(s2, 'trainingday').mainQuarantined, isTrue);
      await expectLater(
        () => s2.addTrainingDay(
          TrainingDayEntry(id: 0, name: 'Day2', exercises: []),
        ),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('trainingday.json').readAsBytes(), badBytes);

      final s3 = await bootstrap();
      expect(s3.trainingDays, hasLength(1));
      expect(s3.trainingDays.single.name, 'Day2');
      expect(await file('trainingday.json').readAsBytes(), badBytes);
      expect(corruptFiles('trainingday'), hasLength(1));
      expect(infoFor(s3, 'trainingday').wasQuarantined, isTrue);
    });

    test('in-session reloadAll: активный UTF-8 карантин восстанавливается',
        () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      await writeBad('workouts.json');

      final store = await bootstrap();
      expect(infoFor(store, 'workouts').wasQuarantined, isTrue);

      await store.reloadAll();

      expect(infoFor(store, 'workouts').wasQuarantined, isTrue);
      expect(infoFor(store, 'workouts').mainQuarantined, isTrue);
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
      await expectLater(
        () => store.addWorkout(workout(exId)),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(
        await file('workouts.json.recovery-pending.json').exists(),
        isTrue,
      );
    });

    test('recovery другой таблицы не сбрасывает UTF-8 карантин', () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      await writeBad('workouts.json');
      await file('settings.json').writeAsString('not json');

      final store = await bootstrap();
      expect(infoFor(store, 'workouts').wasQuarantined, isTrue);
      expect(infoFor(store, 'settings').wasQuarantined, isTrue);

      await store.dismissQuarantine('settings');

      expect(infoFor(store, 'workouts').wasQuarantined, isTrue);
      expect(infoFor(store, 'workouts').mainQuarantined, isTrue);
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
      await expectLater(
        () => store.addWorkout(workout(exId)),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('workouts.json').readAsBytes(), badBytes);
    });

    test('profiles: два рестарта без разрешения — дефолт не создан, '
        'app_state не переписан, журнал профиля 2 виден', () async {
      final s1 = await bootstrap();
      final p1 = s1.profiles.first;
      await s1.updateProfile(p1.id, p1.copyWith(name: 'A'));
      final p2id = await s1.addProfile(ProfileEntry(id: 0, name: 'B'));
      await s1.switchProfile(p2id);
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      await s1.addMeasurement(MeasurementEntry(
        id: 0,
        categoryId: s1.measurementCategories.first.id,
        value: 80.0,
        date: '2026-09-19',
      ));
      await s1.addTrainingDay(
        TrainingDayEntry(id: 0, name: 'Day', exercises: []),
      );
      await s1.patchSettings(const SettingsPatch(weight: 77.5));
      expect(s1.currentProfileId, p2id);
      final appStateBytes = await file('app_state.json').readAsBytes();
      await writeBad('profiles.json');

      final s2 = await bootstrap();
      expect(s2.profiles, isEmpty);
      expect(s2.currentProfileId, p2id);
      expect(s2.workouts, hasLength(1));
      expect(s2.measurements, hasLength(1));
      expect(s2.trainingDays, hasLength(1));
      expect(s2.settings?.weight, 77.5);
      expect(s2.canMutate, isFalse);
      await expectLater(
        () => s2.addWorkout(workout(exId, date: '2026-09-20')),
        throwsA(isA<RepositoryQuarantinedException>()),
      );
      expect(await file('app_state.json').readAsBytes(), appStateBytes);
      expect(corruptFiles('profiles'), hasLength(1));
      expect(infoFor(s2, 'profiles').wasQuarantined, isTrue);
      expect(infoFor(s2, 'profiles').mainQuarantined, isTrue);

      final s3 = await bootstrap();
      expect(s3.profiles, isEmpty);
      expect(s3.currentProfileId, p2id);
      expect(s3.workouts, hasLength(1));
      expect(s3.measurements, hasLength(1));
      expect(s3.trainingDays, hasLength(1));
      expect(s3.settings?.weight, 77.5);
      expect(await file('app_state.json').readAsBytes(), appStateBytes);
      expect(corruptFiles('profiles'), hasLength(1));
    });

    test('categories: дефолты не создаются после двух рестартов', () async {
      final s1 = await bootstrap();
      expect(s1.categories, hasLength(7));
      expect(s1.exercises, hasLength(32));
      final categoryIds = {
        for (final e in s1.exercises) e.id: e.categoryId,
      };
      await writeBad('categories.json');

      final s2 = await bootstrap();
      expect(s2.categories, isEmpty);
      expect(infoFor(s2, 'categories').wasQuarantined, isTrue);
      expect(infoFor(s2, 'categories').mainQuarantined, isTrue);
      expect(s2.exercises, hasLength(32));
      for (final e in s2.exercises) {
        expect(e.categoryId, categoryIds[e.id]);
      }

      final s3 = await bootstrap();
      expect(s3.categories, isEmpty);
      expect(s3.exercises, hasLength(32));
      expect(infoFor(s3, 'categories').wasQuarantined, isTrue);
      expect(corruptFiles('categories'), hasLength(1));
    });

    test('exercises: дефолты не создаются после двух рестартов', () async {
      final s1 = await bootstrap();
      expect(s1.exercises, hasLength(32));
      await writeBad('exercises.json');

      final s2 = await bootstrap();
      expect(s2.exercises, isEmpty);
      expect(s2.categories, hasLength(7));
      expect(infoFor(s2, 'exercises').wasQuarantined, isTrue);

      final s3 = await bootstrap();
      expect(s3.exercises, isEmpty);
      expect(s3.categories, hasLength(7));
      expect(infoFor(s3, 'exercises').wasQuarantined, isTrue);
      expect(corruptFiles('exercises'), hasLength(1));
    });

    test('measurement_categories: дефолты не создаются после двух рестартов',
        () async {
      final s1 = await bootstrap();
      expect(s1.measurementCategories, hasLength(15));
      await writeBad('measurement_categories.json');

      final s2 = await bootstrap();
      expect(s2.measurementCategories, isEmpty);
      expect(infoFor(s2, 'measurement_categories').wasQuarantined, isTrue);

      final s3 = await bootstrap();
      expect(s3.measurementCategories, isEmpty);
      expect(infoFor(s3, 'measurement_categories').wasQuarantined, isTrue);
      expect(corruptFiles('measurement_categories'), hasLength(1));
    });

    test('settings: incomplete и deferred после рестартов, запись в pending',
        () async {
      await bootstrap();
      await writeBad('settings.json');

      final s2 = await bootstrap();
      expect(s2.settings, isNull);
      expect(s2.allSettings, isEmpty);
      expect(infoFor(s2, 'settings').wasQuarantined, isTrue);

      final s3 = await bootstrap();
      expect(s3.settings, isNull);
      expect(s3.allSettings, isEmpty);
      expect(infoFor(s3, 'settings').wasQuarantined, isTrue);
      await expectLater(
        () => s3.patchSettings(const SettingsPatch(weight: 80.0)),
        throwsA(isA<PendingWriteExceptionVoid>()),
      );
      expect(await file('settings.json').readAsBytes(), badBytes);
      expect(
        await file('settings.json.recovery-pending.json').exists(),
        isTrue,
      );
    });

    test('day_categories: incomplete, deferred, запись в pending', () async {
      final s1 = await bootstrap();
      await s1.addDayCategory(DayCategoryEntry(id: 0, name: 'День'));
      await writeBad('day_categories.json');

      final s2 = await bootstrap();
      expect(s2.dayCategories, isEmpty);
      expect(infoFor(s2, 'day_categories').wasQuarantined, isTrue);
      expect(s2.pendingOrphanNotice, isNotNull);
      expect(s2.pendingOrphanNotice!.deferred, isTrue);

      final s3 = await bootstrap();
      expect(s3.dayCategories, isEmpty);
      expect(infoFor(s3, 'day_categories').wasQuarantined, isTrue);
      await expectLater(
        () => s3.addDayCategory(DayCategoryEntry(id: 0, name: 'День2')),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('day_categories.json').readAsBytes(), badBytes);
      expect(
        await file('day_categories.json.recovery-pending.json').exists(),
        isTrue,
      );
    });

    test('measurement_categories: incomplete, deferred, запись в pending',
        () async {
      await bootstrap();
      await writeBad('measurement_categories.json');

      final s2 = await bootstrap();
      expect(s2.measurementCategories, isEmpty);
      expect(infoFor(s2, 'measurement_categories').wasQuarantined, isTrue);
      expect(s2.pendingOrphanNotice, isNotNull);
      expect(s2.pendingOrphanNotice!.deferred, isTrue);

      final s3 = await bootstrap();
      expect(s3.measurementCategories, isEmpty);
      await expectLater(
        () => s3.addMeasurementCategory(
          MeasurementCategoryEntry(id: 0, name: 'Новая', targetValue: 0),
        ),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(
        await file('measurement_categories.json').readAsBytes(),
        badBytes,
      );
      expect(
        await file('measurement_categories.json.recovery-pending.json')
            .exists(),
        isTrue,
      );
    });

    test('measurements: incomplete, deferred, запись в pending', () async {
      final s1 = await bootstrap();
      await s1.addMeasurement(MeasurementEntry(
        id: 0,
        categoryId: s1.measurementCategories.first.id,
        value: 80.0,
        date: '2026-09-19',
      ));
      await writeBad('measurements.json');

      final s2 = await bootstrap();
      expect(s2.measurements, isEmpty);
      expect(infoFor(s2, 'measurements').wasQuarantined, isTrue);
      expect(s2.pendingOrphanNotice, isNotNull);
      expect(s2.pendingOrphanNotice!.deferred, isTrue);

      final s3 = await bootstrap();
      expect(s3.measurements, isEmpty);
      await expectLater(
        () => s3.addMeasurement(MeasurementEntry(
          id: 0,
          categoryId: s3.measurementCategories.first.id,
          value: 81.0,
          date: '2026-09-20',
        )),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('measurements.json').readAsBytes(), badBytes);
      expect(
        await file('measurements.json.recovery-pending.json').exists(),
        isTrue,
      );
    });

    test('legacy-сирота profiles: main нет, .corrupt-* есть, pending нет',
        () async {
      final s1 = await bootstrap();
      final p1 = s1.profiles.first;
      await s1.updateProfile(p1.id, p1.copyWith(name: 'A'));
      final p2id = await s1.addProfile(ProfileEntry(id: 0, name: 'B'));
      await s1.switchProfile(p2id);
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      final oldProfiles = await file('profiles.json').readAsBytes();
      final appStateBytes = await file('app_state.json').readAsBytes();
      await file('profiles.json').delete();
      await file('profiles.corrupt-2026-01-01T00-00-00.json')
          .writeAsBytes(oldProfiles);

      final s2 = await bootstrap();
      expect(s2.profiles, isEmpty);
      expect(s2.currentProfileId, p2id);
      expect(s2.workouts, hasLength(1));
      expect(s2.canMutate, isFalse);
      expect(infoFor(s2, 'profiles').wasQuarantined, isTrue);
      expect(infoFor(s2, 'profiles').mainQuarantined, isTrue);
      expect(await file('app_state.json').readAsBytes(), appStateBytes);

      final s3 = await bootstrap();
      expect(s3.profiles, isEmpty);
      expect(s3.currentProfileId, p2id);
      expect(s3.workouts, hasLength(1));
      expect(s3.canMutate, isFalse);
      expect(await file('app_state.json').readAsBytes(), appStateBytes);
      expect(corruptFiles('profiles'), hasLength(1));
      expect(await file('profiles.json').exists(), isFalse);
    });

    test('legacy-сирота workouts: main нет + copy, запись в pending, '
        'backup-worthy', () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      final oldWorkouts = await file('workouts.json').readAsBytes();
      await file('workouts.json').delete();
      await file('workouts.corrupt-2026-01-01T00-00-00.json')
          .writeAsBytes(oldWorkouts);

      final s2 = await bootstrap();
      expect(s2.workouts, isEmpty);
      expect(infoFor(s2, 'workouts').wasQuarantined, isTrue);
      expect(infoFor(s2, 'workouts').mainQuarantined, isTrue);
      await expectLater(
        () => s2.addWorkout(workout(exId, date: '2026-09-20')),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(await file('workouts.json').exists(), isFalse);
      expect(
        await file('workouts.json.recovery-pending.json').exists(),
        isTrue,
      );
      expect(s2.hasBackupWorthyData, isTrue);
    });

    test('main+copy+pending отсутствуют → свежая установка (D1)', () async {
      final s1 = await bootstrap();
      await s1.addWorkout(workout(s1.exercises.first.id));
      await s1.addProfile(ProfileEntry(id: 0, name: 'B'));

      for (final name in ['profiles.json', 'workouts.json']) {
        final main = file(name);
        if (await main.exists()) await main.delete();
        final pending = File('${main.path}.recovery-pending.json');
        if (await pending.exists()) await pending.delete();
      }
      for (final f in tempDir.listSync().whereType<File>()) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        if (n.startsWith('profiles.corrupt-') ||
            n.startsWith('workouts.corrupt-') ||
            n.startsWith('profiles.recovery-pending.corrupt-') ||
            n.startsWith('workouts.recovery-pending.corrupt-')) {
          await f.delete();
        }
      }
      expect(s1.profiles, hasLength(2));

      final s2 = await bootstrap();
      expect(s2.profiles, hasLength(1));
      expect(s2.profiles.single.name, 'Основной');
      expect(s2.currentProfileId, 1);
      expect(s2.hasAnyUnresolvedQuarantine, isFalse);
      expect(s2.corruptionCache!.any((i) => i.base == 'workouts'), isFalse);

      await s2.addWorkout(workout(s2.exercises.first.id));
      expect(await file('workouts.json').exists(), isTrue);
      expect(
        await file('workouts.json.recovery-pending.json').exists(),
        isFalse,
      );
    });

    test('valid pending + bad UTF-8 main: store грузит pending, probe '
        'создаёт копию; mainQuarantined=true', () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      final original = await file('workouts.json').readAsBytes();
      await file('workouts.json.recovery-pending.json').writeAsBytes(original);
      await writeBad('workouts.json');

      final s2 = await bootstrap();
      expect(s2.workouts, hasLength(1));
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
      final info = infoFor(s2, 'workouts');
      expect(info.hasPending, isTrue);
      expect(info.wasQuarantined, isTrue);
      expect(info.mainQuarantined, isTrue);

      await s2.addWorkout(workout(exId, date: '2026-09-20'));
      expect(await file('workouts.json').readAsBytes(), badBytes);
      expect(
        await file('workouts.json.recovery-pending.json').exists(),
        isTrue,
      );

      await s2.dismissQuarantine('workouts');
      final saved = jsonDecode(await file('workouts.json').readAsString())
          as List;
      expect(saved, hasLength(2));
      final preMain = tempDir.listSync().whereType<File>().where((f) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        return n.startsWith('workouts.pre-dismiss-') &&
            n.endsWith('-main.json');
      }).toList();
      expect(preMain, hasLength(1));
      expect(await preMain.single.readAsBytes(), badBytes);
      expect(corruptFiles('workouts'), hasLength(1));
      final after = infoFor(s2, 'workouts');
      expect(after.wasQuarantined, isFalse);
      expect(after.mainQuarantined, isFalse);
      expect(after.hasPending, isFalse);
      expect(after.corruptFiles, hasLength(1));
    });

    test('hasAnyUnresolvedQuarantine: false на свежем store', () async {
      final store = await bootstrap();
      expect(store.hasAnyUnresolvedQuarantine, isFalse);
      expect(store.hasAnyPendingRecovery, isFalse);
    });

    test('hasAnyUnresolvedQuarantine: true для UTF-8; false после снятия '
        'и при исторической копии с валидным main', () async {
      final s1 = await bootstrap();
      await s1.addWorkout(workout(s1.exercises.first.id));
      await writeBad('workouts.json');

      final s2 = await bootstrap();
      expect(s2.hasAnyUnresolvedQuarantine, isTrue);
      await s2.deleteCorruptFile(
        'workouts',
        infoFor(s2, 'workouts').corruptFiles.single.file,
      );
      expect(s2.hasAnyUnresolvedQuarantine, isFalse);

      // Историческая копия при валидном main.
      await file('workouts.corrupt-2026-01-01T00-00-00.json')
          .writeAsString('OLD');
      final s3 = await bootstrap();
      expect(s3.hasAnyUnresolvedQuarantine, isFalse);
      final hist = infoFor(s3, 'workouts');
      expect(hist.wasQuarantined, isFalse);
      expect(hist.mainQuarantined, isFalse);
      expect(hist.corruptFiles, hasLength(1));
    });

    test('hasAnyUnresolvedQuarantine: legacy-сирота true', () async {
      await file('workouts.corrupt-2026-01-01T00-00-00.json')
          .writeAsString('not json');
      final store = await bootstrap();
      expect(store.hasAnyUnresolvedQuarantine, isTrue);
      expect(store.hasAnyPendingRecovery, isFalse);
    });

    test('hasAnyUnresolvedQuarantine: pending true, после dismiss false',
        () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      await file('workouts.json.recovery-pending.json')
          .writeAsBytes(await file('workouts.json').readAsBytes());
      await writeBad('workouts.json');

      final s2 = await bootstrap();
      expect(s2.hasAnyUnresolvedQuarantine, isTrue);
      expect(s2.hasAnyPendingRecovery, isTrue);
      await s2.dismissQuarantine('workouts');
      expect(s2.hasAnyUnresolvedQuarantine, isFalse);
      expect(s2.hasAnyPendingRecovery, isFalse);
    });

    test('hasAnyUnresolvedQuarantine: false после успешного applyRecovery',
        () async {
      final s1 = await bootstrap();
      expect(s1.hasAnyUnresolvedQuarantine, isFalse);
      final copy = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
      );
      await copy.writeAsString(
        '[{"id":1,"profileId":1,"date":"2026-09-19","exerciseId":1,'
        '"sets":3,"reps":10,"weight":50.0}]',
      );

      final s2 = await bootstrap();
      expect(s2.hasAnyUnresolvedQuarantine, isTrue);
      final attempt = await s2.tryRecoverCorrupt('workouts', copy);
      expect(attempt.success, isTrue);
      final result =
          await s2.applyRecovery('workouts', copy, attempt.recovered);
      expect(result.success, isTrue);
      expect(s2.hasAnyUnresolvedQuarantine, isFalse);
      expect(s2.workouts, hasLength(1));
    });

    test('reference legacy + pending через store.dismissQuarantine', () async {
      final s1 = await bootstrap();
      final oldProfiles = await file('profiles.json').readAsBytes();
      await file('profiles.json').delete();
      await file('profiles.corrupt-2026-01-01T00-00-00.json')
          .writeAsBytes(oldProfiles);
      await file('profiles.json.recovery-pending.json')
          .writeAsString('[{"id":1,"name":"New"}]');
      expect(s1.profiles, isNotNull);

      final s2 = await bootstrap();
      expect(s2.profiles.map((p) => p.name).toList(), ['New']);
      expect(s2.canMutate, isFalse);
      final info = infoFor(s2, 'profiles');
      expect(info.hasPending, isTrue);
      expect(info.wasQuarantined, isTrue);
      expect(info.mainQuarantined, isTrue);
      expect(await file('profiles.json').exists(), isFalse);

      await s2.addProfile(ProfileEntry(id: 0, name: 'C'));
      expect(await file('profiles.json').exists(), isFalse);
      expect(
        await file('profiles.json.recovery-pending.json').exists(),
        isTrue,
      );
      expect(corruptFiles('profiles'), hasLength(1));

      await s2.dismissQuarantine('profiles');
      final main =
          jsonDecode(await file('profiles.json').readAsString()) as List;
      expect(main.map((e) => (e as Map)['name']).toList(), ['New', 'C']);
      expect(
        await file('profiles.json.recovery-pending.json').exists(),
        isFalse,
      );
      expect(corruptFiles('profiles'), hasLength(1));
      // main отсутствовал → pre-dismiss main нет, есть снимок pending.
      final preMain = tempDir.listSync().whereType<File>().where((f) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        return n.startsWith('profiles.pre-dismiss-') &&
            n.endsWith('-main.json');
      }).toList();
      expect(preMain, isEmpty);
      final prePending = tempDir.listSync().whereType<File>().where((f) {
        final n = f.path.split(RegExp(r'[\\/]')).last;
        return n.startsWith('profiles.pre-dismiss-') &&
            n.endsWith('-pending.json');
      }).toList();
      expect(prePending, isNotEmpty);

      await s2.reloadAll();
      expect(s2.profiles.map((p) => p.name).toList(), ['New', 'C']);
      expect(s2.canMutate, isTrue);
      final after = infoFor(s2, 'profiles');
      expect(after.wasQuarantined, isFalse);
      expect(after.mainQuarantined, isFalse);

      await s2.deleteCorruptFile('profiles', after.corruptFiles.single.file);
      await s2.refreshCorruptionInfo();
      expect(s2.corruptionCache!.any((i) => i.base == 'profiles'), isFalse);
      expect(corruptFiles('profiles'), isEmpty);
      expect(
        tempDir.listSync().whereType<File>().where(
              (f) => f.path
                  .split(RegExp(r'[\\/]'))
                  .last
                  .startsWith('profiles.resolved-'),
            ),
        hasLength(1),
      );
    });

    test('reference inactive copy после замены: баннер можно закрыть',
        () async {
      final s1 = await bootstrap();
      expect(s1.profiles, hasLength(1));
      await file('profiles.corrupt-2026-01-01T00-00-00.json')
          .writeAsString('OLD');
      final store = await bootstrap();
      final info = infoFor(store, 'profiles');
      expect(info.wasQuarantined, isFalse);
      expect(info.mainQuarantined, isFalse);
      expect(info.corruptFiles, hasLength(1));

      await store.deleteCorruptFile('profiles', info.corruptFiles.single.file);
      await store.refreshCorruptionInfo();

      expect(corruptFiles('profiles'), isEmpty);
      expect(store.corruptionCache!.any((i) => i.base == 'profiles'), isFalse);
      expect(
        tempDir.listSync().whereType<File>().where(
              (f) => f.path
                  .split(RegExp(r'[\\/]'))
                  .last
                  .startsWith('profiles.resolved-'),
            ),
        hasLength(1),
      );
    });

    test('ручное удаление main при pending + reloadAll', () async {
      final s1 = await bootstrap();
      final exId = s1.exercises.first.id;
      await s1.addWorkout(workout(exId));
      await file('workouts.json.recovery-pending.json')
          .writeAsBytes(await file('workouts.json').readAsBytes());
      await writeBad('workouts.json');

      final s2 = await bootstrap();
      expect(s2.workouts, hasLength(1));
      expect(corruptFiles('workouts'), hasLength(1));
      await file('workouts.json').delete();

      await s2.reloadAll();
      expect(s2.workouts, hasLength(1));
      expect(await file('workouts.json').exists(), isFalse);
      expect(corruptFiles('workouts'), hasLength(1));
      final info = infoFor(s2, 'workouts');
      expect(info.hasPending, isTrue);
      expect(info.wasQuarantined, isTrue);
      expect(info.mainQuarantined, isTrue);

      await s2.addWorkout(workout(exId, date: '2026-09-20'));
      expect(await file('workouts.json').exists(), isFalse);

      await s2.dismissQuarantine('workouts');
      expect(await file('workouts.json').exists(), isTrue);
      final after = infoFor(s2, 'workouts');
      expect(after.wasQuarantined, isFalse);
      expect(after.mainQuarantined, isFalse);
      expect(after.corruptFiles, hasLength(1));

      final s3 = await bootstrap();
      expect(s3.workouts, hasLength(2));
      expect(infoFor(s3, 'workouts').wasQuarantined, isFalse);
      await s3.deleteCorruptFile(
        'workouts',
        infoFor(s3, 'workouts').corruptFiles.single.file,
      );
      await s3.refreshCorruptionInfo();
      expect(s3.corruptionCache!.any((i) => i.base == 'workouts'), isFalse);
    });

    test('характеризация: categories-карантин + старый schema → bump '
        'возможен, дефолты не созданы', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":0}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': 'not json',
        'trainingday.json': '[]',
        'workouts.json': '[]',
        'measurements.json': '[]',
        'settings.json': '[]',
      });

      expect(store.schemaVersion, AppState.currentSchemaVersion);
      expect(store.categories, isEmpty);
      expect(store.exercises, isEmpty);
      expect(infoFor(store, 'categories').wasQuarantined, isTrue);
    });

    test('характеризация: profiles-карантин + старый schema → profiles-'
        'миграция/bump отложены, workout-миграции идут', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":0}]',
        'profiles.json': 'not json',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json': '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json': '[{"id":1,"profileId":-1,"date":"2026-09-19",'
            '"exerciseId":1,"sets":3,"reps":10,"weight":50.0,'
            '"calories":-5.0,"isExtra":false,"isExec":false,"order":0,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
        'trainingday.json': '[]',
        'measurements.json': '[]',
        'settings.json': '[]',
      });

      expect(store.profiles, isEmpty);
      expect(store.schemaVersion, 0);
      // profiles-миграция не выполнялась: profileId=-1 остался.
      expect(store.allWorkouts.single.profileId, -1);
      // workouts полны → order/negative-calories миграции выполнились.
      expect(store.allWorkouts.single.order, 1);
      expect(store.allWorkouts.single.calories, 0.0);
    });

    test('характеризация: settings-карантин + старый schema → profiles/'
        'workout-миграции идут, bump отложен', () async {
      final store = await bootstrap(preFiles: {
        'app_state.json':
            '[{"id":1,"currentProfileId":1,"schemaVersion":0}]',
        'profiles.json': '[{"id":1,"name":"A","iconPath":null}]',
        'categories.json': '[{"id":1,"name":"Спина","cardio":0}]',
        'exercises.json': '[{"id":1,"name":"Жим","categoryId":1}]',
        'workouts.json': '[{"id":1,"profileId":-1,"date":"2026-09-19",'
            '"exerciseId":1,"sets":3,"reps":10,"weight":50.0,'
            '"calories":-5.0,"isExtra":false,"isExec":false,"order":0,'
            '"targetWeight":0.0,"intensity":0,"duration":0,"comment":""}]',
        'trainingday.json': '[]',
        'measurements.json': '[]',
        'settings.json': 'not json',
      });

      expect(store.schemaVersion, 0);
      // settings входит в `_allComplete` для profiles-миграции → она
      // отложена, profileId=-1 остался.
      expect(store.allWorkouts.single.profileId, -1);
      // workouts полны → order/negative-calories миграции выполнились.
      expect(store.allWorkouts.single.order, 1);
      expect(store.allWorkouts.single.calories, 0.0);
    });
  });
}