import 'dart:async';
import 'dart:io';
import 'package:intl/intl.dart';

import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/base_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/data/entity_repository.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/workout_table.dart';
import 'package:drblackfit/dialogs/workout_entry_dialog.dart';
import 'package:drblackfit/widgets/notifications_banner.dart';
import 'package:drblackfit/widgets/skipped_records_banner.dart';
import 'package:drblackfit/widgets/corruption_banner.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/utils/rest_timer_controller.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/constants.dart';
import 'package:drblackfit/theme/app_colors.dart';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton, kPrimaryMouseButton, PointerDeviceKind;

import '../support/store_fakes.dart' show GatedRepository;

/// In-memory `EntityRepository` для `AppDataStore.withManagers`.
///
/// Нужен, чтобы `AppDataStore` не трогал диск: `CorruptionMonitor.refresh`
/// пропускает не-`DataManager` (`if (m is! DataManager) continue;`), значит
/// widget-тест не делает реального I/O, пока идёт long-press.
class _FakeRepository<T extends BaseEntry> implements EntityRepository<T> {
  _FakeRepository({List<T> entries = const []})
      : _entries = List<T>.of(entries);

  final List<T> _entries;

  @override
  Future<void> init() async {}

  @override
  List<T> getAllEntries() => List.unmodifiable(_entries);

  @override
  Future<int> addEntry(T entry) async {
    _entries.add(entry);
    return entry.id;
  }

  @override
  Future<void> insertEntry(T entry) async {
    _entries.add(entry);
  }

  @override
  Future<void> updateEntry(int id, T entry) async {
    final index = _entries.indexWhere((e) => e.id == id);
    if (index != -1) _entries[index] = entry;
  }

  @override
  Future<void> deleteEntry(int id) async {
    _entries.removeWhere((e) => e.id == id);
  }

  @override
  Future<List<int>> addAll(List<T> entries) async {
    _entries.addAll(entries);
    return entries.map((e) => e.id).toList();
  }

  @override
  Future<void> insertAll(List<dynamic> entries) async {}

  @override
  Future<void> updateAll(Map<int, dynamic> entries) async {}

  @override
  Future<void> deleteAll(List<int> ids) async {}
}

/// Settings-менеджер с управляемым pending-переходом (B1).
///
/// В проде `hasPendingRecovery` становится `true` после записи при
/// карантине (`DataManager._saveData` → pending-файл). В widget-тесте
/// реальный I/O не нужен: флаг поднимается на первой же записи
/// (`addEntry`/`updateEntry`), а `super` вызывается для обычной
/// семантики (`DataManager.persistChanges = false` → записи нет).
///
/// `markLongPressSeen` при `existing == null` идёт в `addEntry` →
/// флаг `false → true` → `_mutateVoid` бросает
/// `PendingWriteExceptionVoid` → `safeStoreCall` показывает warning.
class _PendingSettingsManager extends DataManager<SettingsEntry> {
  _PendingSettingsManager()
      : super(
          kSettingsFileName,
          SettingsEntry.fromMap,
          isReferenceTable: true,
        );

  bool _pending = false;

  @override
  bool get hasPendingRecovery => _pending;

  /// Без списка файлов: `_file` не инициализируется (`init()` не зовём).
  @override
  Future<List<CorruptFile>> listCorruptFiles() async => const [];

  @override
  Future<int> performAddEntry(SettingsEntry entry, StorageLease lease) {
    _pending = true;
    return super.performAddEntry(entry, lease);
  }

  @override
  Future<void> performUpdateEntry(
    int id,
    SettingsEntry entry,
    StorageLease lease,
  ) {
    _pending = true;
    return super.performUpdateEntry(id, entry, lease);
  }
}

/// In-memory «частично нечитаемый» менеджер журнала (C6).
///
/// Реальный `DataManager` в `testWidgets` дал бы file I/O в fake-async
/// (см. `08-testing.md § I/O и fake-async`), поэтому `init` — no-op,
/// `listCorruptFiles` — пустой список, а `skippedCount` /
/// `preSkipSnapshotPath` задаются конструктором. Карантина нет — только
/// баннер skipped.
class _SkippedWorkoutManager extends DataManager<WorkoutEntry> {
  _SkippedWorkoutManager({
    required this.skipped,
    this.snapshotPath,
    this.corruptFiles = const [],
  }) : super(kWorkoutsFileName, WorkoutEntry.fromMap);

  final int skipped;
  final String? snapshotPath;
  final List<CorruptFile> corruptFiles;

  @override
  int get skippedCount => skipped;

  @override
  String? get preSkipSnapshotPath => snapshotPath;

  @override
  Future<void> performInit({
    required Directory directory,
    required StorageLease lease,
  }) async {}

  @override
  Future<List<CorruptFile>> listCorruptFiles() async => corruptFiles;
}

/// Журнал с pending, но **без** corrupt-файлов (C7).
///
/// `listCorruptFiles` переопределён (пустой список): реальный
/// `Directory.list` в `testWidgets` (fake-async) не завершится, а
/// `_file` у менеджера без `init()` не инициализирован. Именно подкласс
/// `DataManager`: `CorruptionMonitor.refresh` и `hasAnyPendingRecovery`
/// пропускают всё, что не `DataManager`.
class _PendingWorkoutManager extends DataManager<WorkoutEntry> {
  _PendingWorkoutManager() : super(kWorkoutsFileName, WorkoutEntry.fromMap);

  @override
  bool get hasPendingRecovery => true;

  @override
  Future<List<CorruptFile>> listCorruptFiles() async => const [];
}

/// Журнал, у которого `updateEntry` «висит» на [Completer].
///
/// См. `test/support/store_fakes.dart § GatedRepository`: локальной копии
/// не нужно, класс общий для widget-тестов.
typedef _GatedWorkoutRepository = GatedRepository<WorkoutEntry>;

void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_workout_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  /// `timer` — контроллер таймера отдыха; если не передан, создаётся
  /// здесь и диспозится автоматически. В тестах автостарта контроллер
  /// выносится в поле группы, чтобы проверять `isActive`/`totalSeconds`.
  Widget wrap({RestTimerController? timer, PickDate? pickDate}) {
    final restTimer = timer ?? RestTimerController();
    if (timer == null) addTearDown(restTimer.dispose);
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppDataStore>.value(value: store),
        ChangeNotifierProvider<RestTimerController>.value(value: restTimer),
      ],
      child: MaterialApp(
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        supportedLocales: const [
          Locale('en', 'US'),
          Locale('ru', 'RU'),
        ],
        home: Scaffold(body: WorkoutTable(pickDate: pickDate)),
      ),
    );
  }

  /// Раскрывает группу упражнения, если она свёрнута. No-op, если группы нет.
  Future<void> ensureWorkoutGroupExpanded(
    WidgetTester tester,
    String date,
    int exerciseId,
  ) async {
    final header = find.byKey(ValueKey('workoutGroup|$date|$exerciseId'));
    if (header.evaluate().isEmpty) return;
    await tester.ensureVisible(header);
    final collapsedIcon = find.descendant(
      of: header,
      matching: find.byIcon(Icons.expand_more),
    );
    if (collapsedIcon.evaluate().isNotEmpty) {
      await tester.tap(header);
      await tester.pumpAndSettle();
    }
  }

  /// Заголовок карточки с названием упражнения и, при наличии, категорией.
  Finder workoutCardTitle(String displayName) {
    return find.byWidgetPredicate((widget) {
      if (widget is! Text) return false;
      final span = widget.textSpan;
      if (span == null) return false;
      final text = span.toPlainText();
      return text == displayName || text.startsWith('$displayName — ');
    });
  }

  testWidgets('пустой журнал показывает EmptyState', (tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.text('Журнал пуст'), findsOneWidget);
    expect(find.text('Добавить первую тренировку'), findsOneWidget);
  });

  testWidgets('в пустом журнале нет кнопки «Повторить»', (tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.text('Повторить'), findsNothing);
    // Основная кнопка «Добавить» внизу должна быть всегда.
    expect(find.text('Добавить'), findsOneWidget);
  });

    testWidgets('с записями и без флагов показывается плашка', (tester) async {
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-10',
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: false, // не выполненная — плашка должна быть
    ));

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.textContaining('Дважды коснитесь карточки'), findsOneWidget);
  });

  testWidgets('с установленными флагами плашка не показывается',
      (tester) async {
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-10',
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: false,
    ));
    // Явно устанавливаем оба флага (эквивалент того,
    // что пользователь уже попробовал оба жеста).
    await store.markDoubleTapSeen();
    await store.markLongPressSeen();

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.textContaining('Дважды коснитесь карточки'), findsNothing);
  });

  testWidgets('после только двойного тапа плашка остаётся', (tester) async {
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-10',
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: false,
    ));
    await store.markDoubleTapSeen();

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.textContaining('Дважды коснитесь карточки'), findsOneWidget);
  });

  testWidgets('после dismissWorkoutTips плашка не показывается',
      (tester) async {
    await store.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-10',
      exerciseId: store.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      isExec: false,
    ));
    await store.dismissWorkoutTips();

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    expect(find.textContaining('Дважды коснитесь карточки'), findsNothing);
  });

  group('Undo удаления записи журнала', () {
    String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

    Future<WorkoutEntry> seedTodayWorkout() async {
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: false,
      ));
      return store.workouts.first;
    }

    Future<void> drainSnackBarTimers(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }

    /// Тап по карточке. С учётом ручной детекции двойного тапа
    /// (см. `_onCardTap` в `WorkoutTable`) одиночный тап фиксируется
    /// через `kCardSingleTapDelayMs`. Ждём с запасом 50 мс, чтобы
    /// `Timer` гарантированно выстрелил под FakeAsync. Также
    /// карточка может быть ниже tips-баннера — прокручиваем в видимую зону.
    Future<void> tapWorkoutCard(WidgetTester tester) async {
      final nameFinder = workoutCardTitle(store.exercises.first.name);
      await tester.ensureVisible(nameFinder);
      await tester.pumpAndSettle();
      await tester.tap(nameFinder);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('серия из 3 быстрых тапов: двойной + одиночный, без залипания',
        (tester) async {
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: false,
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final nameFinder = workoutCardTitle(store.exercises.first.name);
      await tester.ensureVisible(nameFinder);
      await tester.pumpAndSettle();

      // Тап 1 → старт таймера.
      await tester.tap(nameFinder);
      await tester.pump(const Duration(milliseconds: 30));
      // Тап 2 → двойной тап: toggle isExec, таймер отменён.
      await tester.tap(nameFinder);
      await tester.pump(const Duration(milliseconds: 30));
      // Тап 3 → старт нового таймера.
      await tester.tap(nameFinder);

      // Ждём истечения третьего таймера — одиночный тап (выделение).
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      // Двойной тап переключил isExec один раз, одиночный — выделил карточку.
      expect(store.workouts.first.isExec, isTrue);
      expect(find.text('Удалить'), findsOneWidget);
    });    

    testWidgets('двойной тап переключает isExec', (tester) async {
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        isExec: false,
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(store.workouts.first.isExec, isFalse);

      final nameFinder = workoutCardTitle(store.exercises.first.name);
      await tester.ensureVisible(nameFinder);
      await tester.pumpAndSettle();

      // Два тапа с интервалом < kCardSingleTapDelayMs → двойной тап.
      await tester.tap(nameFinder);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(nameFinder);
      await tester.pumpAndSettle();

      expect(store.workouts.first.isExec, isTrue);
    });

    testWidgets('удаление показывает SnackBar с кнопкой «Отменить»',
        (tester) async {
      await seedTodayWorkout();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapWorkoutCard(tester);

      // Кнопка «Удалить» появляется при выделении.
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(find.text('Удалить тренировки?'), findsOneWidget);

      final dialogConfirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      );
      await tester.tap(dialogConfirm);
      await tester.pumpAndSettle();

      expect(find.text('Удалено: 1'), findsOneWidget);
      expect(find.text('Отменить'), findsOneWidget);
      expect(store.workouts, isEmpty);

      await drainSnackBarTimers(tester);
    });

    testWidgets('«Отменить» восстанавливает запись с сохранением id',
        (tester) async {
      final original = await seedTodayWorkout();
      final originalId = original.id;

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapWorkoutCard(tester);

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      final dialogConfirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      );
      await tester.tap(dialogConfirm);
      await tester.pumpAndSettle();

      expect(store.workouts, isEmpty);

      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(1));
      expect(store.workouts.first.id, originalId);
      expect(store.workouts.first.weight, 50.0);
      expect(store.workouts.first.sets, 3);
      expect(store.workouts.first.reps, 10);
      expect(
        workoutCardTitle(store.exercises.first.name),
        findsOneWidget,
        reason: 'одиночная запись видна как обычная карточка',
      );
      expect(
        find.byKey(ValueKey('workoutGroup|${today()}|${original.exerciseId}')),
        findsNothing,
        reason: 'после Undo одиночная запись не получает заголовок группы',
      );

      await drainSnackBarTimers(tester);
    });
  });

  group('switchProfile', () {
    String richTextOf(WidgetTester tester) => tester
        .widgetList<RichText>(find.byType(RichText))
        .map((r) => r.text.toPlainText())
        .join('\n');

    testWidgets('журнал показывает данные нового профиля', (tester) async {
      // Сегодняшняя дата — `_init` раскрывает её автоматически через
      // `_expandToDate(DateTime.now())`. Никакой навигации по дереву
      // (год → месяц → день) не нужно.
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final exerciseId = store.exercises.first.id;

      // Профиль 1: уникальный вес 12.34 кг.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: today, exerciseId: exerciseId,
        sets: 3, reps: 10, weight: 12.34, order: 1,
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      // Профиль 2: другой уникальный вес 56.78 кг.
      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      final p2 = store.profiles.last.id;
      await store.switchProfile(p2);
      await store.addWorkout(WorkoutEntry(
        id: 0, date: today, exerciseId: exerciseId,
        sets: 5, reps: 5, weight: 56.78, order: 1,
      ));

      // Открываем экран во втором профиле — видим 56.78, не видим 12.34.
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(richTextOf(tester), contains('56.78 кг'));
      expect(richTextOf(tester), isNot(contains('12.34 кг')));

      // Переключаемся на первый профиль. `_onStoreChanged` должен
      // пересчитать, несмотря на то что `workoutsVersion` не изменился
      // (геттер `store.workouts` фильтрует по `currentProfileId`).
      await store.switchProfile(store.profiles.first.id);
      await tester.pumpAndSettle();

      expect(richTextOf(tester), contains('12.34 кг'));
      expect(richTextOf(tester), isNot(contains('56.78 кг')));
    });
  });
 
  group('батчинг массового ввода', () {
    testWidgets('from-day с 3 упражнениями — один notify', (tester) async {
      final exerciseIds = [
        store.exercises[0].id,
        store.exercises[1].id,
        store.exercises[2].id,
      ];
      await store.addTrainingDay(TrainingDayEntry(
        id: 0, name: 'Day3',
        exercises: [
          for (var i = 0; i < 3; i++)
            PlannedExercise(
              id: 0, exerciseId: exerciseIds[i],
              sets: 3, reps: 10, weight: 50.0, position: i + 1,
            ),
        ],
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      final baseline = store.workoutsVersion;

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      // Открываем диалог «Добавить».
      await tester.tap(find.text('Добавить').first);
      await tester.pumpAndSettle();

      // Выбираем тренировочный день через DropdownButtonFormField.
      final dayDropdown = tester.widget<DropdownButtonFormField<int?>>(
        find.byType(DropdownButtonFormField<int?>),
      );
      dayDropdown.onChanged!(store.trainingDays.single.id);
      await tester.pumpAndSettle();

      // Подтверждаем.
      await tester.tap(find.text('Добавить').last);
      await tester.pumpAndSettle();

      expect(store.workouts.length, 3);
      expect(store.workoutsVersion - baseline, 1,
          reason: 'from-day должен делать один notify на весь batch');
    });

    testWidgets('from-day: порядок записей следует position упражнений дня',
        (tester) async {
      final firstEx = store.exercises[0].id;
      final secondEx = store.exercises[1].id;
      // Как после импорта: массив упражнений не отсортирован по position.
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'ImportedDay',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: secondEx,
            sets: 4,
            reps: 8,
            weight: 60.0,
            position: 2,
          ),
          PlannedExercise(
            id: 0,
            exerciseId: firstEx,
            sets: 3,
            reps: 10,
            weight: 50.0,
            position: 1,
          ),
        ],
      ));

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Добавить').first);
      await tester.pumpAndSettle();

      final dayDropdown = tester.widget<DropdownButtonFormField<int?>>(
        find.byType(DropdownButtonFormField<int?>),
      );
      dayDropdown.onChanged!(store.trainingDays.single.id);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Добавить').last);
      await tester.pumpAndSettle();

      final created = List<WorkoutEntry>.from(store.workouts)
        ..sort((a, b) => a.order.compareTo(b.order));
      expect(created.map((w) => w.order).toList(), [1, 2]);
      expect(created.map((w) => w.exerciseId).toList(), [firstEx, secondEx]);
    });

    testWidgets('перенос даты для 3 выделенных — один notify',
        (tester) async {
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final exerciseId = store.exercises.first.id;
      await store.addWorkoutsBatch([
        for (var i = 0; i < 3; i++)
          WorkoutEntry(
            id: 0, date: today, exerciseId: exerciseId,
            sets: 3, reps: 10, weight: 50.0 + i, order: i + 1,
          ),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await ensureWorkoutGroupExpanded(tester, today, exerciseId);

      // Выделяем все 3 карточки (одиночный тап с задержкой).
      final nameFinder = workoutCardTitle(store.exercises.first.name);
      for (var i = 0; i < 3; i++) {
        await tester.ensureVisible(nameFinder.at(i));
        await tester.pumpAndSettle();
        await tester.tap(nameFinder.at(i));
        await tester.pump(
          const Duration(milliseconds: kCardSingleTapDelayMs + 50),
        );
        await tester.pumpAndSettle();
      }

      expect(find.text('Перенести'), findsOneWidget);
      final baseline = store.workoutsVersion;

      // Меняем дату через диалог (упрощённый путь: вызываем метод напрямую
      // через UI-кнопку «Перенести» → DatePicker → ОК).
      await tester.tap(find.text('Перенести'));
      await tester.pumpAndSettle();

      // DatePicker открыт. Ищем OK-кнопку:
      //  - в Material-локализации ru подпись — «OK» (латиница),
      //  - но подстрахуемся кириллицей и фолбэком на последнюю
      //    TextButton в диалоге (порядок в дереве: [Cancel, OK]).
      Finder okFinder = find.widgetWithText(TextButton, 'OK');
      if (okFinder.evaluate().isEmpty) {
        okFinder = find.widgetWithText(TextButton, 'ОК');
      }
      if (okFinder.evaluate().isEmpty) {
        okFinder = find
            .descendant(
              of: find.byType(DatePickerDialog),
              matching: find.byType(TextButton),
            )
            .last;
      }
      expect(okFinder, findsOneWidget,
          reason: 'OK-кнопка в DatePicker не найдена');
      await tester.tap(okFinder);
      await tester.pumpAndSettle();

      // Новый шаг: перенос подтверждается отдельным диалогом.
      // Ключ, а не текст: «Перенести» уже есть в тулбаре.
      final confirmMove = find.byKey(
        const Key('workoutTable_confirmMoveButton'),
      );
      expect(confirmMove, findsOneWidget,
          reason: 'после выбора даты должен открыться диалог подтверждения');
      await tester.tap(confirmMove);
      await tester.pumpAndSettle();

      expect(store.workoutsVersion - baseline, 1,
          reason: 'перенос N записей должен делать один notify');
    });

    testWidgets('перенос даты: «Отмена» в подтверждении — без изменений',
        (tester) async {
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      final exerciseId = store.exercises.first.id;
      await store.addWorkoutsBatch([
        for (var i = 0; i < 3; i++)
          WorkoutEntry(
            id: 0, date: today, exerciseId: exerciseId,
            sets: 3, reps: 10, weight: 50.0 + i, order: i + 1,
          ),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await ensureWorkoutGroupExpanded(tester, today, exerciseId);

      final nameFinder = workoutCardTitle(store.exercises.first.name);
      for (var i = 0; i < 3; i++) {
        await tester.ensureVisible(nameFinder.at(i));
        await tester.pumpAndSettle();
        await tester.tap(nameFinder.at(i));
        await tester.pump(
          const Duration(milliseconds: kCardSingleTapDelayMs + 50),
        );
        await tester.pumpAndSettle();
      }
      expect(find.text('Перенести'), findsOneWidget);
      final baseline = store.workoutsVersion;

      await tester.tap(find.text('Перенести'));
      await tester.pumpAndSettle();

      // Подпись OK в Material-локализации ru — «OK» (латиница), но
      // подстрахуемся кириллицей и фолбэком на последнюю TextButton
      // (порядок в дереве: [Cancel, OK]) — как в соседнем тесте.
      Finder okFinder = find.widgetWithText(TextButton, 'OK');
      if (okFinder.evaluate().isEmpty) {
        okFinder = find.widgetWithText(TextButton, 'ОК');
      }
      if (okFinder.evaluate().isEmpty) {
        okFinder = find
            .descendant(
              of: find.byType(DatePickerDialog),
              matching: find.byType(TextButton),
            )
            .last;
      }
      expect(okFinder, findsOneWidget,
          reason: 'OK-кнопка в DatePicker не найдена');
      await tester.tap(okFinder);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const Key('workoutTable_confirmMoveButton')),
        findsOneWidget,
      );
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();

      expect(store.workoutsVersion, baseline,
          reason: 'отмена подтверждения не должна переносить записи');
      expect(store.workouts.every((w) => w.date == today), isTrue);
      expect(find.text('Перенести'), findsOneWidget,
          reason: 'отмена сохраняет выделение');
    });
  });

  // ──────────────────────────────────────────────────────────────
  // U2.3: превью в диалоге удаления (список удаляемых записей)
  // ──────────────────────────────────────────────────────────────
  group('диалог удаления — превью', () {
    String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

    Future<void> seedWorkouts(int count) async {
      await store.addWorkoutsBatch([
        for (var i = 0; i < count; i++)
          WorkoutEntry(
            id: 0,
            date: today(),
            exerciseId: store.exercises.first.id,
            sets: 3,
            reps: 10,
            weight: 50.0 + i,
            order: i + 1,
          ),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();
    }

    Future<void> selectCards(WidgetTester tester, int count) async {
      await ensureWorkoutGroupExpanded(
        tester,
        today(),
        store.exercises.first.id,
      );
      for (var i = 0; i < count; i++) {
        final nameFinder = workoutCardTitle(store.exercises.first.name).at(i);
        await tester.ensureVisible(nameFinder);
        await tester.pumpAndSettle();
        await tester.tap(nameFinder);
        await tester.pump(
          const Duration(milliseconds: kCardSingleTapDelayMs + 50),
        );
        await tester.pumpAndSettle();
      }
    }

    testWidgets('1 запись: «1 запись» + одна строка + подсказка Undo',
        (tester) async {
      await seedWorkouts(1);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await selectCards(tester, 1);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(find.text('Будет удалена 1 запись:'), findsOneWidget);
      expect(
        find.textContaining(
          '${today()} — ${store.exercises.first.name}',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Это действие можно будет отменить.'),
        findsOneWidget,
      );
    });

    testWidgets('3 записи: «3 записи» + 3 строки', (tester) async {
      await seedWorkouts(3);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await selectCards(tester, 3);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(find.text('Будет удалено 3 записи:'), findsOneWidget);
      expect(
        find.textContaining(
          '${today()} — ${store.exercises.first.name}',
        ),
        findsNWidgets(3),
      );
    });

    testWidgets('15 записей: 10 видимых + «… и ещё 5»',
        (tester) async {
      await seedWorkouts(15);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await selectCards(tester, 15);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      expect(find.text('Будет удалено 15 записей:'), findsOneWidget);
      expect(
        find.textContaining(
          '${today()} — ${store.exercises.first.name}',
        ),
        findsNWidgets(10),
        reason: 'visible = min(N, 10)',
      );
      expect(find.text('… и ещё 5'), findsOneWidget);
    });

    testWidgets('кардио-упражнение: пометка «(кардио)» в превью',
        (tester) async {
      final cardioCatId = await store.addCategory(
        CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
      );
      final cardioExId = await store.addExercise(
        ExerciseEntry(
          id: 0,
          name: 'Бег на дорожке',
          categoryId: cardioCatId,
        ),
      );
      expect(store.isExerciseCardio(cardioExId), isTrue);

      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: cardioExId,
        sets: 0,
        reps: 0,
        weight: 0.0,
        intensity: 5,
        duration: 30,
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final cardioLabel = workoutCardTitle('Бег на дорожке (кардио)');
      await tester.ensureVisible(cardioLabel);
      await tester.pumpAndSettle();
      await tester.tap(cardioLabel);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      // 2 совпадения: заголовок карточки (за диалогом) + строка превью
      // в диалоге. Проверяем, что в превью есть «(кардио)».
      expect(
        find.textContaining('Бег на дорожке (кардио)'),
        findsWidgets,
      );
    });

    testWidgets('подтверждение «Удалить»: удалено ровно N, не больше',
        (tester) async {
      await seedWorkouts(3);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await selectCards(tester, 3);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      final dialogConfirm = find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      );
      await tester.tap(dialogConfirm);
      await tester.pumpAndSettle();

      expect(store.workouts, isEmpty,
          reason: 'удалены ровно 3 выделенные, других не было');

      // Drain SnackBar-timer (UndoManager 5 сек + запас).
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });
  });

    // ──────────────────────────────────────────────────────────────
  // «Повторить» с выбором даты (единый диалог _RepeatDateDialog)
  // ──────────────────────────────────────────────────────────────
  group('Повторить с выбором даты', () {
    String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());
    String yesterday() => DateFormat('yyyy-MM-dd')
        .format(DateTime.now().subtract(const Duration(days: 1)));

    /// seed-запись на указанную дату. `isExec` по умолчанию false —
    /// чтобы не срабатывала миграция workoutTips при reloadAll.
    Future<int> seed({
      required String date,
      int exerciseIndex = 0,
      bool isExec = false,
    }) =>
        store.addWorkout(WorkoutEntry(
          id: 0,
          date: date,
          exerciseId: store.exercises[exerciseIndex].id,
          sets: 3,
          reps: 10,
          weight: 50.0,
          isExec: isExec,
        ));

    /// Тап по «Повторить» в нижней панели + ожидание открытия диалога.
    Future<void> tapRepeat(WidgetTester tester) async {
      final repeatBtn = find.text('Повторить');
      await tester.ensureVisible(repeatBtn);
      await tester.pumpAndSettle();
      await tester.tap(repeatBtn);
      await tester.pumpAndSettle();
    }

    Future<void> drainSnackBarTimers(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }

    testWidgets(
        'без выделения: диалог открывается, дата по умолчанию — сегодня',
        (tester) async {
      await seed(date: yesterday());
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapRepeat(tester);

      expect(find.text('Повторить тренировку?'), findsOneWidget);
      // Кнопка-поле с датой (OutlinedButton + текст сегодняшней даты).
      expect(
        find.widgetWithText(OutlinedButton, today()),
        findsOneWidget,
      );
      // Сводка: источник — вчерашняя тренировка.
      expect(
        find.textContaining('Источник: 1 упражнение с ${yesterday()}'),
        findsOneWidget,
      );
    });

    testWidgets('отмена в диалоге: копий нет', (tester) async {
      await seed(date: yesterday());
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final before = store.workouts.length;

      await tapRepeat(tester);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();

      expect(store.workouts.length, before);
      expect(
        store.workouts.where((w) => w.date == today()),
        isEmpty,
      );
    });

    testWidgets(
        'подтверждение на дефолтную дату: копии на сегодня, '
        'isExec=false', (tester) async {
      await seed(date: yesterday(), isExec: true);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapRepeat(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Повторить'),
        ),
      );
      await tester.pumpAndSettle();

      final copies =
          store.workouts.where((w) => w.date == today()).toList();
      expect(copies, hasLength(1));
      expect(copies.first.isExec, isFalse);

      await drainSnackBarTimers(tester);
    });

    testWidgets(
        'занятая дата: сводка «уже есть N записей»',
        (tester) async {
      await seed(date: yesterday());   // источник
      await seed(date: today(), exerciseIndex: 1); // занятая дата
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapRepeat(tester);

      expect(
        find.textContaining(
          'На ${today()} уже есть 1 запись',
        ),
        findsOneWidget,
      );
    });

    testWidgets(
        'нет более ранних записей: сводка в диалоге + info после '
        'подтверждения', (tester) async {
      // Запись только на сегодня — «строго до today» пусто.
      await seed(date: today());
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapRepeat(tester);
      expect(
        find.textContaining(
          'Нет более ранних записей для повтора на ${today()}',
        ),
        findsOneWidget,
      );

      // Подтверждаем — info-SnackBar, копий нет.
      final before = store.workouts.length;
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Повторить'),
        ),
      );
      await tester.pumpAndSettle();

      expect(store.workouts.length, before);
      expect(
        find.textContaining('Нет более ранних записей для повтора на'),
        findsWidgets,
      );

      await drainSnackBarTimers(tester);
    });

    testWidgets(
        'тап по дате открывает DatePicker, отмена возвращает в диалог',
        (tester) async {
      await seed(date: yesterday());
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapRepeat(tester);
      expect(find.text('Повторить тренировку?'), findsOneWidget);

      // Тап по полю с датой → DatePickerDialog.
      await tester.tap(
        find.widgetWithText(OutlinedButton, today()),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);

      // Отмена в DatePicker — возврат в _RepeatDateDialog,
      // дата не меняется.
      await tester.tap(find.text('Отмена').last);
      await tester.pumpAndSettle();

      expect(find.byType(DatePickerDialog), findsNothing);
      expect(find.text('Повторить тренировку?'), findsOneWidget);
      expect(
        find.widgetWithText(OutlinedButton, today()),
        findsOneWidget,
      );
    });

    testWidgets('«Ещё дата»: уже выбранная дата второй раз не добавляется',
        (tester) async {
      await seed(date: yesterday());
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tapRepeat(tester);
      await tester.tap(find.text('Ещё дата'));
      await tester.pumpAndSettle();
      expect(find.byType(DatePickerDialog), findsOneWidget);

      // В пикере уже выбрана сегодняшняя дата — подтверждаем её же.
      final dayCell = find.descendant(
        of: find.byType(DatePickerDialog),
        matching: find.text('${DateTime.now().day}'),
      );
      expect(dayCell, findsOneWidget);
      await tester.tap(dayCell);
      await tester.pumpAndSettle();

      Finder okFinder = find.widgetWithText(TextButton, 'OK');
      if (okFinder.evaluate().isEmpty) {
        okFinder = find.widgetWithText(TextButton, 'ОК');
      }
      if (okFinder.evaluate().isEmpty) {
        okFinder = find
            .descendant(
              of: find.byType(DatePickerDialog),
              matching: find.byType(TextButton),
            )
            .last;
      }
      await tester.tap(okFinder);
      await tester.pumpAndSettle();

      expect(find.byType(DatePickerDialog), findsNothing);
      expect(
        find.byKey(ValueKey('repeatDateDialog_chip|${today()}')),
        findsNothing,
      );
      expect(find.text('Повторить тренировку?'), findsOneWidget);
    });

        testWidgets(
        'выделено 2 записи → копии, выделение снято',
        (tester) async {
      // Обе записи — на сегодня (день раскрыт `_init`), иначе
      // карточек нет в дереве и `ensureVisible` упадёт.
      await seed(date: today(), exerciseIndex: 0);
      await seed(date: today(), exerciseIndex: 1);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      // Выделяем обе карточки (одиночный тап с задержкой —
      // ручная детекция в _onCardTap).
      final nameFinder = workoutCardTitle(store.exercises[0].name);
      await tester.ensureVisible(nameFinder);
      await tester.pumpAndSettle();
      await tester.tap(nameFinder);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      final nameFinder2 = workoutCardTitle(store.exercises[1].name);
      await tester.ensureVisible(nameFinder2);
      await tester.pumpAndSettle();
      await tester.tap(nameFinder2);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      // Обе выделены → «Повторить» уйдёт в _repeatSelected.
      await tapRepeat(tester);

      expect(find.text('Повторить выбранные?'), findsOneWidget);
      expect(
        find.textContaining('Будет скопировано упражнений: 2'),
        findsOneWidget,
      );
      // Сводка «уже есть 2 записи» — дата по умолчанию = сегодня,
      // а там уже 2 исходные записи.
      expect(
        find.textContaining(
          'На ${today()} уже есть 2 записи',
        ),
        findsOneWidget,
      );

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Повторить'),
        ),
      );
      await tester.pumpAndSettle();

      // Было 2 записи, стало 4 (2 исходных + 2 копии на сегодня).
      final todayEntries =
          store.workouts.where((w) => w.date == today()).toList();
      expect(todayEntries, hasLength(4));
      // Копии — не выполнены, order продолжается с 3, 4.
      final copies =
          todayEntries.where((w) => w.order > 2).toList();
      expect(copies, hasLength(2));
      expect(copies.every((w) => !w.isExec), isTrue);

      // Выделение снято — кнопки «Удалить» нет.
      expect(find.text('Удалить'), findsNothing);

      await drainSnackBarTimers(tester);
    });

    testWidgets(
        'выбранные на 2 даты (пустая + занятая): порядок, группы и раскрытые копии',
        (tester) async {
      // Высокий viewport: все дни/группы/карточки строятся без скролла,
      // поэтому можно сравнивать их вертикальный порядок.
      tester.view.physicalSize = const Size(900, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final exA = store.exercises[0].id;
      final exB = store.exercises[1].id;
      final now = DateTime.now();
      final base = DateTime(now.year, now.month, now.day);
      final day1 = base.add(const Duration(days: 1));
      final day2 = base.add(const Duration(days: 2));
      String fmt(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
      final date1 = fmt(day1);
      final date2 = fmt(day2);

      // Источник на сегодня (день раскрыт `_init` автоматически):
      // A50(1), B60(2), A70(3), B80(4). Кладём не в порядке order,
      // чтобы повтор зависел от сортировки store, а не от порядка id.
      final b4 = await store.addWorkout(WorkoutEntry(
        id: 0, date: today(), exerciseId: exB, sets: 3, reps: 10,
        weight: 80.0, order: 4,
      ));
      final b2 = await store.addWorkout(WorkoutEntry(
        id: 0, date: today(), exerciseId: exB, sets: 3, reps: 10,
        weight: 60.0, order: 2,
      ));
      final a3 = await store.addWorkout(WorkoutEntry(
        id: 0, date: today(), exerciseId: exA, sets: 3, reps: 10,
        weight: 70.0, order: 3,
      ));
      final a1 = await store.addWorkout(WorkoutEntry(
        id: 0, date: today(), exerciseId: exA, sets: 3, reps: 10,
        weight: 50.0, order: 1,
      ));
      expect([b4, b2, a3, a1], everyElement(greaterThan(0)));

      // Занятая цель: B40(order 1) — копии должны дописаться после неё.
      await store.addWorkout(WorkoutEntry(
        id: 0, date: date2, exerciseId: exB, sets: 3, reps: 10,
        weight: 40.0, order: 1,
      ));

      var pickIndex = 0;
      final picks = [day1, day2];
      await tester.pumpWidget(wrap(pickDate: (context, initial) async {
        if (pickIndex >= picks.length) return null;
        return picks[pickIndex++];
      }));
      await tester.pumpAndSettle();

      // Группы A и B в сегодняшнем дне свёрнуты по умолчанию — раскрываем.
      await ensureWorkoutGroupExpanded(tester, today(), exA);
      await ensureWorkoutGroupExpanded(tester, today(), exB);

      Future<void> selectCard(Finder finder) async {
        await tester.ensureVisible(finder);
        await tester.pumpAndSettle();
        await tester.tap(finder);
        await tester.pump(
          const Duration(milliseconds: kCardSingleTapDelayMs + 50),
        );
        await tester.pumpAndSettle();
      }

      // По два экземпляра A и B — выделяем все четыре.
      final aCards = workoutCardTitle(store.exercises[0].name);
      final bCards = workoutCardTitle(store.exercises[1].name);
      expect(aCards, findsNWidgets(2));
      expect(bCards, findsNWidgets(2));
      await selectCard(aCards.at(0));
      await selectCard(aCards.at(1));
      await selectCard(bCards.at(0));
      await selectCard(bCards.at(1));

      await tapRepeat(tester);
      expect(find.text('Повторить выбранные?'), findsOneWidget);
      expect(find.textContaining('Будет скопировано упражнений: 4'),
          findsOneWidget);

      // Меняем первую дату (сегодня) на day1 через тестовый шов pickDate.
      await tester.tap(find.widgetWithText(OutlinedButton, today()));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(OutlinedButton, date1), findsOneWidget);

      // Добавляем вторую дату day2.
      await tester.tap(find.text('Ещё дата'));
      await tester.pumpAndSettle();
      expect(find.byKey(ValueKey('repeatDateDialog_chip|$date2')),
          findsOneWidget);
      expect(find.textContaining('На $date2 уже есть 1 запись'),
          findsOneWidget);

      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Повторить'),
      ));
      await tester.pumpAndSettle();

      // Store: на пустой day1 — 4 копии по (date, order) источника;
      // на занятой day2 — существующая B40, затем копии.
      List<WorkoutEntry> on(String d) =>
          store.workouts.where((w) => w.date == d).toList()
            ..sort((x, y) => x.order.compareTo(y.order));
      expect(on(date1).map((w) => w.order).toList(), [1, 2, 3, 4]);
      expect(on(date1).map((w) => w.exerciseId).toList(),
          [exA, exB, exA, exB]);
      expect(on(date1).map((w) => w.weight).toList(),
          [50.0, 60.0, 70.0, 80.0]);
      expect(on(date2).map((w) => w.order).toList(), [1, 2, 3, 4, 5]);
      expect(on(date2).map((w) => w.exerciseId).toList(),
          [exB, exA, exB, exA, exB]);
      expect(on(date2).map((w) => w.weight).toList(),
          [40.0, 50.0, 60.0, 70.0, 80.0]);
      expect(find.text('Добавлено упражнений: 8'), findsOneWidget);

      // Группы целевых дат раскрыты (`expandGroups: true`): порядок
      // заголовков — по первому появлению в порядке order.
      Finder header(String d, int ex) =>
          find.byKey(ValueKey('workoutGroup|$d|$ex'));
      expect(header(date1, exA), findsOneWidget);
      expect(header(date1, exB), findsOneWidget);
      expect(tester.getTopLeft(header(date1, exA)).dy,
          lessThan(tester.getTopLeft(header(date1, exB)).dy));
      expect(header(date2, exA), findsOneWidget);
      expect(header(date2, exB), findsOneWidget);
      expect(tester.getTopLeft(header(date2, exB)).dy,
          lessThan(tester.getTopLeft(header(date2, exA)).dy));

      // Внутри групп записи идут по order: проверяем по весу (RichText).
      Finder weightIn(String d, int ex, String weight) => find.descendant(
            of: find.byKey(ValueKey('workoutGroupChildren|$d|$ex')),
            matching: find.textContaining('$weight кг', findRichText: true),
          );
      double top(String d, int ex, String weight) =>
          tester.getTopLeft(weightIn(d, ex, weight)).dy;

      // day1, группа A: 50(order 1) → 70(order 3); B: 60(2) → 80(4).
      expect(weightIn(date1, exA, '50.0'), findsOneWidget);
      expect(weightIn(date1, exA, '70.0'), findsOneWidget);
      expect(top(date1, exA, '50.0'), lessThan(top(date1, exA, '70.0')));
      expect(weightIn(date1, exB, '60.0'), findsOneWidget);
      expect(weightIn(date1, exB, '80.0'), findsOneWidget);
      expect(top(date1, exB, '60.0'), lessThan(top(date1, exB, '80.0')));

      // day2, группа B: существующая 40(1) → 60(3) → 80(5).
      expect(weightIn(date2, exB, '40.0'), findsOneWidget);
      expect(weightIn(date2, exB, '60.0'), findsOneWidget);
      expect(weightIn(date2, exB, '80.0'), findsOneWidget);
      expect(top(date2, exB, '40.0'), lessThan(top(date2, exB, '60.0')));
      expect(top(date2, exB, '60.0'), lessThan(top(date2, exB, '80.0')));
      // day2, группа A: 50(order 2) → 70(order 4).
      expect(weightIn(date2, exA, '50.0'), findsOneWidget);
      expect(weightIn(date2, exA, '70.0'), findsOneWidget);
      expect(top(date2, exA, '50.0'), lessThan(top(date2, exA, '70.0')));

      await drainSnackBarTimers(tester);
    });
  });

    // ──────────────────────────────────────────────────────────────
  group('правый клик по карточке', () {
    String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

    Future<void> seedToday() async {
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.first.id,
        sets: 3,
        reps: 10,
        weight: 50.0,
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();
    }

    /// `find.byType(ListTile).first` не подходит: в дереве первым
    /// идёт year header, затем month/day, и только потом карточки.
    /// Ищем через текст имени упражнения — он есть только внутри
    /// карточки тренировки.
    Finder workoutCard() => workoutCardTitle(store.exercises.first.name);

    testWidgets('открывает то же меню, что и long-press', (tester) async {
      await seedToday();
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      // Правый клик мыши по имени упражнения — координата внутри
      // карточки, событие поднимается до GestureDetector над ListTile.
      await tester.tap(
        workoutCard(),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      // BottomSheet с пунктами меню.
      expect(find.text('Прогресс'), findsOneWidget);
      expect(find.text('Что значат цифры?'), findsOneWidget);
    });

    testWidgets('левый клик не открывает меню', (tester) async {
      await seedToday();
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tester.tap(
        workoutCard(),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      // _onCardTap запускает таймер на kCardSingleTapDelayMs,
      // затем _handleCardTap выделяет карточку.
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      // Меню не открылось; левый клик ушёл в _onCardTap (выделение).
      expect(find.text('Прогресс'), findsNothing);
      expect(find.text('Удалить'), findsOneWidget); // выделение активно
    });
  });

  // ──────────────────────────────────────────────────────────────
  // B1: long-press при pending → warning (не «Ошибка»), меню всё равно
  // открывается. `markLongPressSeen` — fire-and-forget: запись
  // подсказки уходит в pending-файл, но это не ошибка.
  // ──────────────────────────────────────────────────────────────
  group('long-press при pending (B1)', () {
    const exerciseName = 'Жим штанги лёжа';

    /// Store на in-memory менеджерах: реального I/O нет, `init()` не
    /// зовём. Единственный «дисковый» менеджер — [settings], у него
    /// pending-переход управляемый (см. `_PendingSettingsManager`).
    AppDataStore buildStore(_PendingSettingsManager settings) {
      final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
      return AppDataStore.withManagers(
        exerciseManager: _FakeRepository<ExerciseEntry>(entries: [
          ExerciseEntry(id: 1, name: exerciseName),
        ]),
        categoryManager: _FakeRepository<CategoryEntry>(),
        trainingDayManager: _FakeRepository<TrainingDayEntry>(),
        workoutManager: _FakeRepository<WorkoutEntry>(entries: [
          WorkoutEntry(
            id: 1,
            profileId: 1,
            date: today,
            exerciseId: 1,
            sets: 3,
            reps: 10,
            weight: 50.0,
            order: 1,
          ),
        ]),
        settingsManager: settings,
        measurementCategoryManager:
            _FakeRepository<MeasurementCategoryEntry>(),
        measurementManager: _FakeRepository<MeasurementEntry>(),
        dayCategoryManager: _FakeRepository<DayCategoryEntry>(),
        profileManager: _FakeRepository<ProfileEntry>(),
        appStateManager: _FakeRepository<AppState>(),
        initialProfileId: 1,
      );
    }

    testWidgets(
        'warning «Сохранено, но не в основной файл» без «Ошибка:», '
        'меню перемещения открывается', (tester) async {
      final pendingSettings = _PendingSettingsManager();
      store = buildStore(pendingSettings);
      await store.refreshExercises();
      await store.refreshWorkouts();

      expect(store.canMutate, isTrue);
      expect(pendingSettings.hasPendingRecovery, isFalse,
          reason: 'до long-press pending ещё нет');
      expect(store.hasAnyPendingRecovery, isFalse);

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final cardName = workoutCardTitle(exerciseName);
      await tester.ensureVisible(cardName);
      await tester.pumpAndSettle();

      // Long-press дергает `markLongPressSeen` (fire-and-forget) и
      // синхронно открывает `_showMoveMenu`.
      await tester.longPress(cardName);
      await tester.pumpAndSettle();

      // Pending-переход состоялся — иначе проверять warning нечего.
      expect(pendingSettings.hasPendingRecovery, isTrue);
      expect(store.hasAnyPendingRecovery, isTrue);

      // 1. SnackBar — warning, не ошибка.
      expect(
        find.textContaining('Сохранено, но не в основной файл'),
        findsOneWidget,
      );
      expect(find.textContaining('Ошибка:'), findsNothing);

      final colors = AppColors.of(tester.element(find.byType(WorkoutTable)));
      final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snackBar.backgroundColor, colors.warningBg,
          reason: 'pending → warning-фон, а не errorContainer');
      final warningText = tester.widget<Text>(find.descendant(
        of: find.byType(SnackBar),
        matching: find.textContaining('Сохранено, но не в основной файл'),
      ));
      expect(warningText.style?.color, colors.warningText,
          reason: 'pending → warning-цвет текста, а не ошибки');

      // 2. Меню `_showMoveMenu` открылось несмотря на pending.
      expect(find.text('Прогресс'), findsOneWidget);
      expect(find.text('Что значат цифры?'), findsOneWidget);
      // В дне одна запись — перемещать некуда.
      expect(find.text('Переместить вверх'), findsNothing);
      expect(find.text('Переместить вниз'), findsNothing);

      // Drain 4-секундный таймер SnackBar, чтобы в конце теста не
      // осталось pending timer'ов.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  // ──────────────────────────────────────────────────────────────
  // C6: баннер «часть записей не прочитана» (skippedCount > 0).
  // Store — на in-memory менеджерах: реального I/O в fake-async нет.
  // ──────────────────────────────────────────────────────────────
  group('skipped records banner (C6)', () {
    AppDataStore buildSkippedStore(
      int skipped, {
      String? snapshotPath,
      List<CorruptFile> corruptFiles = const [],
    }) {
      return AppDataStore.withManagers(
        exerciseManager: _FakeRepository<ExerciseEntry>(entries: [
          ExerciseEntry(id: 1, name: 'Жим штанги лёжа'),
        ]),
        categoryManager: _FakeRepository<CategoryEntry>(),
        trainingDayManager: _FakeRepository<TrainingDayEntry>(),
        workoutManager: _SkippedWorkoutManager(
          skipped: skipped,
          snapshotPath: snapshotPath,
          corruptFiles: corruptFiles,
        ),
        settingsManager: _FakeRepository<SettingsEntry>(),
        measurementCategoryManager:
            _FakeRepository<MeasurementCategoryEntry>(),
        measurementManager: _FakeRepository<MeasurementEntry>(),
        dayCategoryManager: _FakeRepository<DayCategoryEntry>(),
        profileManager: _FakeRepository<ProfileEntry>(),
        appStateManager: _FakeRepository<AppState>(),
        initialProfileId: 1,
      );
    }

    testWidgets('баннер показывается при hasSkippedRecords и открывает '
        'диалог', (tester) async {
      store = buildSkippedStore(2);
      // CorruptionMonitor.refresh агрегирует skippedCount по base.
      await store.refreshCorruptionInfo();
      expect(store.hasSkippedRecords, isTrue);
      expect(store.totalSkippedRecords, 2);

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(find.byType(SkippedRecordsBanner), findsOneWidget);
      expect(find.textContaining('2 записи'), findsOneWidget);

      await tester.tap(find.byType(SkippedRecordsBanner));
      await tester.pumpAndSettle();

      // Диалог открылся и показывает базу + статус снимка.
      expect(find.text('Часть записей не прочитана'), findsOneWidget);
      expect(find.textContaining('workouts.json'), findsOneWidget);
      expect(
        find.textContaining('Снимок будет создан при первом сохранении'),
        findsOneWidget,
      );
    });

    testWidgets('на чистом store баннера нет', (tester) async {
      expect(store.hasSkippedRecords, isFalse);

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(find.byType(SkippedRecordsBanner), findsNothing);
    });

    testWidgets('порядок баннеров: карантин выше skipped', (tester) async {
      store = buildSkippedStore(
        1,
        corruptFiles: [
          CorruptFile(
            file: File(
              '${tempDir.path}/workouts.corrupt-2026-01-01T10-00-00.json',
            ),
            baseName: 'workouts',
            timestamp: DateTime(2026, 1, 1, 10),
            sizeBytes: 0,
            isPendingCorrupt: false,
          ),
        ],
      );
      await store.refreshCorruptionInfo();
      expect(store.corruptionCache, isNotEmpty);
      expect(store.hasSkippedRecords, isTrue);

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(find.byType(CorruptionBanner), findsOneWidget);
      expect(find.byType(SkippedRecordsBanner), findsOneWidget);
      final corruptionDy =
          tester.getTopLeft(find.byType(CorruptionBanner)).dy;
      final skippedDy =
          tester.getTopLeft(find.byType(SkippedRecordsBanner)).dy;
      expect(corruptionDy, lessThan(skippedDy));
    });

    testWidgets('диалог показывает путь снимка, если он есть',
        (tester) async {
      store = buildSkippedStore(
        1,
        snapshotPath: '${tempDir.path}/workouts.pre-skip-save-x.json',
      );
      await store.refreshCorruptionInfo();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tester.tap(find.byType(SkippedRecordsBanner));
      await tester.pumpAndSettle();

      expect(find.textContaining('Снимок:'), findsOneWidget);
    });
  });

  // ──────────────────────────────────────────────────────────────
  // C7: pending без corrupt-файлов — recovery-UI должен быть достижим.
  // ──────────────────────────────────────────────────────────────
  group('pending-only recovery banner (C7)', () {
    AppDataStore buildPendingStore() => AppDataStore.withManagers(
          exerciseManager: _FakeRepository<ExerciseEntry>(),
          categoryManager: _FakeRepository<CategoryEntry>(),
          trainingDayManager: _FakeRepository<TrainingDayEntry>(),
          workoutManager: _PendingWorkoutManager(),
          settingsManager: _FakeRepository<SettingsEntry>(),
          measurementCategoryManager:
              _FakeRepository<MeasurementCategoryEntry>(),
          measurementManager: _FakeRepository<MeasurementEntry>(),
          dayCategoryManager: _FakeRepository<DayCategoryEntry>(),
          profileManager: _FakeRepository<ProfileEntry>(),
          appStateManager: _FakeRepository<AppState>(),
          initialProfileId: 1,
        );

    testWidgets('pending без файлов → баннер виден, тап открывает диалог '
        'с кнопкой «Разрешить»', (tester) async {
      store = buildPendingStore();
      await store.refreshCorruptionInfo();
      expect(store.corruptionCache, isNotEmpty);
      expect(store.corruptionCache!.single.corruptFiles, isEmpty);
      expect(store.corruptionCache!.single.hasPending, isTrue);

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(find.byType(CorruptionBanner), findsOneWidget);
      expect(
        find.textContaining('Есть несохранённые изменения'),
        findsOneWidget,
      );

      await tester.tap(find.byType(CorruptionBanner));
      await tester.pumpAndSettle();

      expect(find.text('Повреждённые файлы'), findsOneWidget);
      expect(find.text('Разрешить'), findsOneWidget);
    });

    testWidgets('без карантина и pending баннера нет', (tester) async {
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(store.corruptionCache, isEmpty);
      expect(find.byType(CorruptionBanner), findsNothing);
    });
  });

  // ──────────────────────────────────────────────────────────────
  // T11: предупреждение об orphan-ссылках (OrphanReport).
  // ──────────────────────────────────────────────────────────────
  group('очистка orphan-ссылок', () {
    setUp(() async {
      // Орфан на диске: workout ссылается на несуществующее упражнение.
      // `reloadAll` (реальная зона setUp) подхватит файл, запустит
      // orphan-отчёт и заполнит `pendingOrphanNotice` ещё до pumpWidget.
      await File('${tempDir.path}/workouts.json').writeAsString(
        '[{"id":1,"profileId":1,"date":"2026-09-10","exerciseId":9999,'
        '"sets":3,"reps":10,"weight":50.0,"calories":0.0,"isExtra":false,'
        '"isExec":false,"order":1,"targetWeight":0.0,"intensity":0,'
        '"duration":0,"comment":""}]',
      );
      await store.reloadAll();
    });

    testWidgets('предупреждение показывается один раз и сбрасывает отчёт',
        (tester) async {
      expect(store.pendingOrphanNotice, isNotNull);
      expect(store.pendingOrphanNotice!.workoutsOrphaned, 1);
      expect(store.workouts, hasLength(1));

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        find.textContaining('отсутствующие упражнения'),
        findsOneWidget,
      );
      expect(
        store.pendingOrphanNotice,
        isNull,
        reason: 'отчёт одноразовый: сбрасывается сразу после показа',
      );

      // Гасим 4-секундный таймер SnackBar (иначе pending Timer).
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
    });
  });

  // ──────────────────────────────────────────────────────────────
  // Выполнение по подходам + автостарт таймера отдыха.
  //
  // Таймер-кейсы: пока контроллер активен, его тикер (100 мс) шлёт
  // notifyListeners, поэтому `pumpAndSettle` не «сядет». Здесь — только
  // `pump()`; в конце каждого кейса с активным таймером — `stop()` +
  // `pump()` **в теле теста** (flutter_test проверяет pending-таймеры до
  // tearDown, см. `08-testing.md § I/O и fake-async`).
  // ──────────────────────────────────────────────────────────────
  group('выполнение по подходам и автостарт таймера', () {
    late RestTimerController timer;

    setUp(() {
      timer = RestTimerController();
    });

    tearDown(() {
      if (timer.isActive) timer.stop();
      timer.dispose();
    });

    String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

    Future<WorkoutEntry> seedWorkout({
      int sets = 3,
      int completedSets = 0,
      bool isExec = false,
    }) async {
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: store.exercises.first.id,
        sets: sets,
        reps: 10,
        weight: 50.0,
        isExec: isExec,
        completedSets: completedSets,
      ));
      return store.workouts.first;
    }

    Future<void> seedSettings({
      bool trackSets = true,
      bool autoTimer = false,
      int restSeconds = 60,
    }) =>
        store.patchSettings(SettingsPatch(
          trackSetsProgress: trackSets,
          autoStartRestTimer: autoTimer,
          restDurationSeconds: restSeconds,
        ));

    /// Карточка записи — `ListTile` с названием упражнения. Дневная
    /// сводка содержит такой же «◐ Выполнено N из M», поэтому статус
    /// ищем только внутри карточки.
    Finder workoutCard() => find.ancestor(
          of: workoutCardTitle(store.exercises.first.name),
          matching: find.byType(ListTile),
        );

    String cardStatus(WidgetTester tester) {
      final rich = tester.widgetList<RichText>(
        find.descendant(of: workoutCard(), matching: find.byType(RichText)),
      );
      return rich.map((r) => r.text.toPlainText()).join(' | ');
    }

    /// Начальная загрузка. `pumpAndSettle` допустим только при
    /// неактивном таймере; кейсы «таймер уже идёт» стартуют его позже.
    Future<void> pumpInitial(WidgetTester tester) async {
      await tester.pumpWidget(wrap(timer: timer));
      await tester.pumpAndSettle();
      await tester.ensureVisible(workoutCardTitle(store.exercises.first.name));
      await tester.pumpAndSettle();
    }

    /// Двойной тап без `pumpAndSettle` — работает и при активном таймере.
    Future<void> doubleTapCard(WidgetTester tester) async {
      final nameFinder = workoutCardTitle(store.exercises.first.name);
      await tester.tap(nameFinder);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(nameFinder);
      // `_onCardTap` → `_toggleExecution` (async): доводим микрозадачи.
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }
    }

    testWidgets('A on, 3 подхода: 1/3 → 2/3 → ✅ → сброс', (tester) async {
      await seedWorkout();
      await seedSettings(trackSets: true, autoTimer: false);
      await pumpInitial(tester);

      expect(store.workouts.single.completedSets, 0);
      expect(cardStatus(tester), contains('❌ Не выполнено'));

      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 1);
      expect(store.workouts.single.isExec, isFalse);
      expect(cardStatus(tester), contains('◐ Выполнено 1 из 3'));
      // Партиал не красит карточку как выполненную.
      final colors = AppColors.of(tester.element(find.byType(WorkoutTable)));
      final card = tester.widget<Card>(
        find.ancestor(of: workoutCard(), matching: find.byType(Card)),
      );
      expect(card.color, isNot(colors.successBg));

      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 2);
      expect(store.workouts.single.isExec, isFalse);
      expect(cardStatus(tester), contains('◐ Выполнено 2 из 3'));

      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 3);
      expect(store.workouts.single.isExec, isTrue);
      expect(cardStatus(tester), contains('✅ Выполнено'));
      expect(cardStatus(tester), isNot(contains('из 3')));

      // Тап по выполненной — сброс.
      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 0);
      expect(store.workouts.single.isExec, isFalse);
      expect(cardStatus(tester), contains('❌ Не выполнено'));
    });

    testWidgets('A off: старое поведение toggle, счётчик синхронизируется',
        (tester) async {
      await seedWorkout();
      // settings нет вовсе — оба флага false.
      await pumpInitial(tester);

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isTrue);
      expect(store.workouts.single.completedSets, 3);
      expect(cardStatus(tester), contains('✅ Выполнено'));

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isFalse);
      expect(store.workouts.single.completedSets, 0);
      expect(cardStatus(tester), contains('❌ Не выполнено'));
    });

    testWidgets('A on + B on: таймер стартует на промежуточных, стоп на '
        'последнем', (tester) async {
      await seedWorkout();
      await seedSettings(trackSets: true, autoTimer: true, restSeconds: 60);
      await pumpInitial(tester);

      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 1);
      expect(timer.isActive, isTrue);
      expect(timer.totalSeconds, 60);
      expect(find.text('Отдых'), findsOneWidget);

      // Второй подход перезапускает таймер на полную длительность.
      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 2);
      expect(timer.isActive, isTrue);
      expect(timer.totalSeconds, 60);

      // Последний подход — активный таймер останавливается.
      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isTrue);
      expect(timer.isActive, isFalse);
      expect(find.text('Отдых'), findsNothing);

      // Pending-таймеров нет: тикер остановлен внутри stop().
      await tester.pump();
    });

    testWidgets('таймер уже идёт → новый подход перезапускает с полной '
        'длительности', (tester) async {
      await seedWorkout();
      await seedSettings(trackSets: true, autoTimer: true, restSeconds: 60);
      await pumpInitial(tester);

      // Ручной таймер на 30 с (меньше сохранённого значения).
      timer.start(30);
      await tester.pump();
      expect(timer.totalSeconds, 30);

      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 1);
      expect(timer.isActive, isTrue);
      expect(timer.totalSeconds, 60, reason: 'старт на restDurationSeconds');

      timer.stop();
      await tester.pump();
    });

    testWidgets('A on, B off: последний подход гасит даже ручной таймер',
        (tester) async {
      await seedWorkout(completedSets: 2);
      await seedSettings(trackSets: true, autoTimer: false, restSeconds: 60);
      await pumpInitial(tester);

      timer.start(30);
      await tester.pump();
      expect(timer.isActive, isTrue);

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isTrue);
      expect(timer.isActive, isFalse);
    });

    testWidgets('сброс выполненной записи гасит активный таймер',
        (tester) async {
      await seedWorkout(completedSets: 3, isExec: true);
      await seedSettings(trackSets: true, autoTimer: true, restSeconds: 60);
      await pumpInitial(tester);

      timer.start(30);
      await tester.pump();

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isFalse);
      expect(store.workouts.single.completedSets, 0);
      expect(timer.isActive, isFalse);
    });

    testWidgets('B on, A off: таймер не стартует и не останавливается',
        (tester) async {
      await seedWorkout();
      await seedSettings(trackSets: false, autoTimer: true, restSeconds: 60);
      await pumpInitial(tester);

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isTrue);
      expect(timer.isActive, isFalse, reason: 'B без A не действует');
    });

    testWidgets('A on, sets == 1: первый тап сразу выполнен, таймер не '
        'стартует', (tester) async {
      await seedWorkout(sets: 1);
      await seedSettings(trackSets: true, autoTimer: true, restSeconds: 60);
      await pumpInitial(tester);

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isTrue);
      expect(store.workouts.single.completedSets, 1);
      expect(cardStatus(tester), contains('✅ Выполнено'));
      expect(timer.isActive, isFalse);

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isFalse);
      expect(store.workouts.single.completedSets, 0);
    });

    testWidgets('A on, кардио (sets == 0): toggle без счётчика, таймер не '
        'трогаем', (tester) async {
      await seedWorkout(sets: 0);
      await seedSettings(trackSets: true, autoTimer: true, restSeconds: 60);
      await pumpInitial(tester);

      timer.start(30);
      await tester.pump();

      await doubleTapCard(tester);
      expect(store.workouts.single.isExec, isTrue);
      expect(store.workouts.single.completedSets, 0);
      expect(cardStatus(tester), isNot(contains('◐')));
      expect(timer.isActive, isTrue, reason: 'кардио таймер не трогает');

      timer.stop();
      await tester.pump();
    });

    testWidgets('A on, restDurationSeconds вне 10..3600 — автостарт '
        'пропускается без падения', (tester) async {
      await seedWorkout();
      await seedSettings(trackSets: true, autoTimer: true, restSeconds: 5);
      await pumpInitial(tester);

      await doubleTapCard(tester);
      expect(store.workouts.single.completedSets, 1);
      expect(timer.isActive, isFalse);
      expect(tester.takeException(), isNull);
    });

    // ── Редактирование: прогресс обрезается, isExec пересчитывается ──

    Future<void> selectCard(WidgetTester tester) async {
      final nameFinder = workoutCardTitle(store.exercises.first.name);
      await tester.ensureVisible(nameFinder);
      await tester.pumpAndSettle();
      await tester.tap(nameFinder);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();
    }

    /// Открывает диалог редактирования и меняет «Подходы» на [sets].
    Future<void> editSets(WidgetTester tester, int sets) async {
      await selectCard(tester);
      await tester.tap(find.text('Изменить'));
      await tester.pumpAndSettle();

      final setsField = find.widgetWithText(TextField, 'Подходы');
      expect(setsField, findsOneWidget);
      await tester.enterText(setsField, sets.toString());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();
    }

    testWidgets('edit: уменьшение sets обрезает прогресс и ставит isExec',
        (tester) async {
      await seedWorkout(completedSets: 2);
      await seedSettings(trackSets: true, autoTimer: false);
      await pumpInitial(tester);

      await editSets(tester, 2);

      final edited = store.workouts.single;
      expect(edited.sets, 2);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isTrue);
    });

    testWidgets('edit: увеличение sets снимает isExec, прогресс остаётся',
        (tester) async {
      await seedWorkout(sets: 2, completedSets: 2, isExec: true);
      await seedSettings(trackSets: true, autoTimer: false);
      await pumpInitial(tester);

      await editSets(tester, 4);

      final edited = store.workouts.single;
      expect(edited.sets, 4);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isFalse);
    });

    testWidgets('edit: неизменный sets сохраняет прогресс', (tester) async {
      await seedWorkout(completedSets: 2);
      await seedSettings(trackSets: true, autoTimer: false);
      await pumpInitial(tester);

      await editSets(tester, 3);

      final edited = store.workouts.single;
      expect(edited.sets, 3);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isFalse);
    });

    // ── In-flight: два двойных тапа не перезаписывают друг друга ──

    testWidgets('быстрые двойные тапы: in-flight guard пропускает второй',
        (tester) async {
      final workoutRepo = _GatedWorkoutRepository(entries: [
        WorkoutEntry(
          id: 1,
          profileId: 1,
          date: today(),
          exerciseId: 1,
          sets: 3,
          reps: 10,
          weight: 50.0,
          order: 1,
        ),
      ]);
      store = AppDataStore.withManagers(
        exerciseManager: _FakeRepository<ExerciseEntry>(entries: [
          ExerciseEntry(id: 1, name: 'Жим'),
        ]),
        categoryManager: _FakeRepository<CategoryEntry>(),
        trainingDayManager: _FakeRepository<TrainingDayEntry>(),
        workoutManager: workoutRepo,
        settingsManager: _FakeRepository<SettingsEntry>(entries: [
          SettingsEntry(id: 1, profileId: 1, trackSetsProgress: true),
        ]),
        measurementCategoryManager:
            _FakeRepository<MeasurementCategoryEntry>(),
        measurementManager: _FakeRepository<MeasurementEntry>(),
        dayCategoryManager: _FakeRepository<DayCategoryEntry>(),
        profileManager: _FakeRepository<ProfileEntry>(),
        appStateManager: _FakeRepository<AppState>(),
        initialProfileId: 1,
      );
      await store.refreshExercises();
      await store.refreshWorkouts();
      await store.refreshSettings();

      await tester.pumpWidget(wrap(timer: timer));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Жим'));
      await tester.pumpAndSettle();

      // Первая запись «висит».
      workoutRepo.gate = Completer<void>();

      final nameFinder = find.text('Жим');
      // Двойной тап 1 → updateEntry ждёт gate.
      await tester.tap(nameFinder);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(nameFinder);
      await tester.pump();
      await tester.pump();

      expect(workoutRepo.updateCalls, 1);

      // Двойной тап 2, пока первый в полёте → guard съедает его.
      await tester.tap(nameFinder);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(nameFinder);
      await tester.pump();
      await tester.pump();

      expect(workoutRepo.updateCalls, 1,
          reason: 'второй тап не должен запускать вторую запись');

      // Отпускаем запись — состояние меняется ровно один раз.
      workoutRepo.gate!.complete();
      workoutRepo.gate = null;
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump();
      }

      expect(store.workouts.single.completedSets, 1);
      expect(store.workouts.single.isExec, isFalse);
    });
  });

  group('NotificationsBanner', () {
    testWidgets('null → нет баннера; false → есть; true → исчезает',
        (tester) async {
      final timer = RestTimerController();
      addTearDown(timer.dispose);

      await tester.pumpWidget(wrap(timer: timer));
      await tester.pumpAndSettle();
      expect(find.byType(NotificationsBanner), findsNothing,
          reason: 'статус ещё неизвестен');

      timer.setNotificationsAllowed(false);
      await tester.pump();
      expect(find.byType(NotificationsBanner), findsOneWidget);

      timer.setNotificationsAllowed(true);
      await tester.pump();
      expect(find.byType(NotificationsBanner), findsNothing,
          reason: 'ListenableBuilder перестраивает баннер по notifyListeners');
    });
  });

  // ==================== Группировка записей по упражнению ====================

  group('группировка записей по упражнению', () {
    String today() => DateFormat('yyyy-MM-dd').format(DateTime.now());
    String yesterday() => DateFormat('yyyy-MM-dd')
        .format(DateTime.now().subtract(const Duration(days: 1)));

    Future<void> seedSame({
      required String date,
      int count = 3,
      int? exerciseId,
      bool isExec = false,
    }) async {
      final id = exerciseId ?? store.exercises.first.id;
      await store.addWorkoutsBatch([
        for (var i = 0; i < count; i++)
          WorkoutEntry(
            id: 0,
            date: date,
            exerciseId: id,
            sets: 3,
            reps: 10,
            weight: 50.0 + i,
            order: i + 1,
            isExec: isExec,
          ),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();
    }

    Finder groupHeader(String date, int exerciseId) =>
        find.byKey(ValueKey('workoutGroup|$date|$exerciseId'));

    Future<void> tapWorkoutCard(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pumpAndSettle();
      await tester.tap(finder);
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();
    }

    Future<void> drainUndoTimer(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }

    /// Раскрывает уже свёрнутый узел дерева (год/месяц/день).
    Future<void> expandIfCollapsed(WidgetTester tester, Finder headerText) async {
      final tiles = find.ancestor(of: headerText, matching: find.byType(ListTile));
      if (tiles.evaluate().isEmpty) return;
      final tile = tiles.first;
      final collapsed = find.descendant(
        of: tile,
        matching: find.byIcon(Icons.expand_more),
      );
      if (collapsed.evaluate().isNotEmpty) {
        await tester.tap(tile);
        await tester.pumpAndSettle();
      }
    }

    /// Выбирает упражнение в search-sheet диалога записи.
    Future<void> selectExercise(WidgetTester tester, ExerciseEntry exercise) async {
      final field = find.byWidgetPredicate(
        (w) => w is InputDecorator && w.decoration.labelText == 'Упражнение',
      );
      expect(field, findsOneWidget);
      await tester.tap(field);
      await tester.pumpAndSettle();

      final sheet = find.byType(BottomSheet);
      final searchField = find.descendant(
        of: sheet,
        matching: find.byType(TextField),
      );
      expect(searchField, findsOneWidget);
      await tester.enterText(searchField, exercise.name);
      await tester.pumpAndSettle();

      final resultTile = find.descendant(
        of: find.descendant(of: sheet, matching: find.byType(ListTile)),
        matching: find.text(exercise.name),
      );
      expect(resultTile, findsOneWidget);
      await tester.tap(resultTile);
      await tester.pumpAndSettle();
    }

    testWidgets('дубликаты одного упражнения свёрнуты в группу с количеством',
        (tester) async {
      await seedSame(date: today(), count: 3);
      final name = store.exercises.first.name;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(find.text('$name · 3 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNothing, reason: 'карточки скрыты');
    });

    testWidgets('тап по заголовку разворачивает и сворачивает группу',
        (tester) async {
      await seedSame(date: today(), count: 3);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final header = groupHeader(today(), id);
      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(workoutCardTitle(name), findsNWidgets(3));

      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(workoutCardTitle(name), findsNothing);
    });

    testWidgets('раскрытая группа: отступ и вертикальная направляющая',
        (tester) async {
      await seedSame(date: today(), count: 3);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final header = groupHeader(today(), id);
      await tester.tap(header);
      await tester.pumpAndSettle();

      final children =
          find.byKey(ValueKey('workoutGroupChildren|${today()}|$id'));
      expect(children, findsOneWidget);

      final container = tester.widget<Container>(children);
      final decoration = container.decoration! as BoxDecoration;
      final border = decoration.border! as Border;
      final colors = AppColors.of(tester.element(children));
      expect(border.left.color, colors.neutralBorder,
          reason: 'направляющая нейтральная, как полоса заголовка');
      expect(border.left.width, 2);

      final headerCard =
          find.ancestor(of: header, matching: find.byType(Card)).first;
      final childCard = find
          .ancestor(of: workoutCardTitle(name).first, matching: find.byType(Card))
          .first;
      expect(
        tester.getTopLeft(childCard).dx,
        greaterThan(tester.getTopLeft(headerCard).dx),
        reason: 'дочерние карточки сдвинуты вправо относительно заголовка',
      );

      await tester.tap(header);
      await tester.pumpAndSettle();
      expect(children, findsNothing,
          reason: 'у свёрнутой группы направляющей нет');
    });

    testWidgets('одиночная запись не получает заголовок группы',
        (tester) async {
      await seedSame(date: today(), count: 1);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(groupHeader(today(), id), findsNothing);
      expect(workoutCardTitle(name), findsOneWidget);
    });

    testWidgets('две группы идут в порядке первого появления', (tester) async {
      final a = store.exercises[0];
      final b = store.exercises[1];
      expect(a.name, isNot(b.name), reason: 'sanity: разные упражнения');
      await store.addWorkoutsBatch([
        WorkoutEntry(
            id: 0, date: today(), exerciseId: a.id,
            sets: 3, reps: 10, weight: 50, order: 1),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: b.id,
            sets: 3, reps: 10, weight: 60, order: 2),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: a.id,
            sets: 3, reps: 8, weight: 55, order: 3),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: b.id,
            sets: 3, reps: 8, weight: 65, order: 4),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final headerA = groupHeader(today(), a.id);
      final headerB = groupHeader(today(), b.id);
      expect(headerA, findsOneWidget);
      expect(headerB, findsOneWidget);
      expect(
        tester.getTopLeft(headerA).dy,
        lessThan(tester.getTopLeft(headerB).dy),
      );
    });

    testWidgets('сворачивание группы снимает выделение её записей',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await ensureWorkoutGroupExpanded(tester, today(), id);
      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      expect(find.text('Удалить'), findsOneWidget);

      await tester.tap(groupHeader(today(), id));
      await tester.pumpAndSettle();
      expect(find.text('Удалить'), findsNothing);
      expect(store.workouts, hasLength(2));
    });

    testWidgets('тап по карточке и сразу по заголовку не даёт выделения',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);

      final card = workoutCardTitle(name).first;
      await tester.ensureVisible(card);
      await tester.tap(card);
      // Без pump между тапами: задержка одиночного тапа ещё не истекла.
      await tester.tap(groupHeader(today(), id));
      await tester.pump(
        const Duration(milliseconds: kCardSingleTapDelayMs + 50),
      );
      await tester.pumpAndSettle();

      expect(find.text('Удалить'), findsNothing);
    });

    testWidgets('двойной тап внутри группы переключает isExec',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);
      expect(groupHeader(today(), id), findsOneWidget);

      final card = workoutCardTitle(name).first;
      await tester.ensureVisible(card);
      await tester.tap(card);
      await tester.pump(const Duration(milliseconds: 30));
      await tester.tap(card);
      await tester.pumpAndSettle();

      final workout = store.workouts.firstWhere((w) => w.exerciseId == id);
      expect(workout.isExec, isTrue);
    });

    testWidgets('удаление записи из группы сохраняет остальные',
        (tester) async {
      await seedSame(date: today(), count: 3);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);

      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      ));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(2));
      expect(find.text('$name · 2 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(2));

      await drainUndoTimer(tester);
    });

    testWidgets('кардио-группа: заголовок с (кардио) и счётчиком',
        (tester) async {
      final cardioCatId = await store.addCategory(
        CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
      );
      final cardioId = await store.addExercise(ExerciseEntry(
        id: 0,
        name: 'Бег на дорожке',
        categoryId: cardioCatId,
      ));
      expect(store.isExerciseCardio(cardioId), isTrue);

      await store.addWorkoutsBatch([
        for (var i = 0; i < 2; i++)
          WorkoutEntry(
            id: 0,
            date: today(),
            exerciseId: cardioId,
            sets: 0,
            reps: 0,
            weight: 0,
            order: i + 1,
            intensity: 7,
            duration: 30,
          ),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(
        find.text('Бег на дорожке (кардио) · 2 записи'),
        findsOneWidget,
      );
      await ensureWorkoutGroupExpanded(tester, today(), cardioId);
      expect(
        workoutCardTitle('Бег на дорожке (кардио)'),
        findsNWidgets(2),
      );
    });

    testWidgets('после «Повторить» группы целевой даты раскрыты',
        (tester) async {
      await seedSame(date: yesterday(), count: 2);
      final name = store.exercises.first.name;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Повторить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Повторить'),
      ));
      await tester.pumpAndSettle();

      expect(groupHeader(today(), store.exercises.first.id), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(2),
          reason: 'копии видны без ручного раскрытия');
    });

    testWidgets('сводка дня считает записи, а не группы', (tester) async {
      await seedSame(date: today(), count: 1, isExec: true);
      await seedSame(date: today(), count: 1, isExec: false);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      expect(groupHeader(today(), store.exercises.first.id), findsOneWidget);
      final daySummary = tester.widget<Text>(
        find.byKey(ValueKey('workoutDaySummary|${today()}')),
      );
      expect(
        daySummary.textSpan!.toPlainText(),
        contains('◐ Выполнено 1 из 2'),
        reason: 'сводка по записям, группа свёрнута',
      );
    });

    testWidgets('без выполненных показывает количество упражнений',
        (tester) async {
      await seedSame(date: today(), count: 1);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      String daySummary() => tester
          .widget<Text>(
            find.byKey(ValueKey('workoutDaySummary|${today()}')),
          )
          .textSpan!
          .toPlainText();

      expect(daySummary(), startsWith('1 упражнение'));
      expect(daySummary(), isNot(contains('Не выполнено')));

      await seedSame(date: today(), count: 1);
      await tester.pumpAndSettle();
      expect(daySummary(), startsWith('2 упражнения'));

      await seedSame(date: today(), count: 3);
      await tester.pumpAndSettle();
      expect(daySummary(), startsWith('5 упражнений'));
    });

    testWidgets(
        'свёрнутый день без выполненных получает значок ❌, раскрытый — нет',
        (tester) async {
      await seedSame(date: today(), count: 3);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final summaryKey = ValueKey('workoutDaySummary|${today()}');
      String daySummary() =>
          tester.widget<Text>(find.byKey(summaryKey)).textSpan!.toPlainText();

      expect(daySummary(), startsWith('3 упражнения'));
      expect(daySummary(), isNot(contains('❌')));

      final dayTile = find
          .ancestor(of: find.byKey(summaryKey), matching: find.byType(ListTile))
          .first;
      await tester.tap(dayTile);
      await tester.pumpAndSettle();
      expect(daySummary(), startsWith('❌ 3 упражнения'));

      await tester.tap(dayTile);
      await tester.pumpAndSettle();
      expect(daySummary(), startsWith('3 упражнения'));
      expect(daySummary(), isNot(contains('❌')));
    });

    testWidgets('все выполнены — статус и количество в сводке дня',
        (tester) async {
      await seedSame(date: today(), count: 3, isExec: true);
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final daySummary = tester.widget<Text>(
        find.byKey(ValueKey('workoutDaySummary|${today()}')),
      );
      expect(
        daySummary.textSpan!.toPlainText(),
        startsWith('✅ Выполнено 3 из 3'),
      );
    });

    testWidgets('после «Добавить» группа целевой даты раскрыта',
        (tester) async {
      await seedSame(date: today(), count: 1);
      final exercise = store.exercises.first;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Добавить').first);
      await tester.pumpAndSettle();
      await selectExercise(tester, exercise);

      final weightField = find.ancestor(
        of: find.text('Вес (кг)'),
        matching: find.byType(TextField),
      ).first;
      await tester.ensureVisible(weightField);
      await tester.enterText(weightField, '60');
      await tester.pump();

      await tester.tap(find.text('Добавить').last);
      await tester.pumpAndSettle();

      expect(find.text('${exercise.name} · 2 записи'), findsOneWidget);
      expect(workoutCardTitle(exercise.name), findsNWidgets(2));
    });

    testWidgets('после «Изменить» группа целевого упражнения раскрыта',
        (tester) async {
      final a = store.exercises[0];
      final b = store.exercises[1];
      await store.addWorkoutsBatch([
        WorkoutEntry(
            id: 0, date: today(), exerciseId: a.id,
            sets: 3, reps: 10, weight: 50, order: 1),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: a.id,
            sets: 3, reps: 8, weight: 55, order: 2),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: b.id,
            sets: 3, reps: 10, weight: 60, order: 3),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      // B — одиночная карточка, видима при свёрнутой группе A.
      await tapWorkoutCard(tester, workoutCardTitle(b.name));
      await tester.tap(find.text('Изменить'));
      await tester.pumpAndSettle();
      await selectExercise(tester, a);
      await tester.tap(find.text('Сохранить'));
      await tester.pumpAndSettle();

      expect(find.text('${a.name} · 3 записи'), findsOneWidget);
      expect(workoutCardTitle(a.name), findsNWidgets(3));
    });

    testWidgets('после «Перенести» группы целевой даты раскрыты',
        (tester) async {
      await seedSame(date: yesterday(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final date = DateTime.now().subtract(const Duration(days: 1));
      await expandIfCollapsed(tester, find.text(date.year.toString()));
      await expandIfCollapsed(
        tester,
        find.textContaining(
          DateFormat('MMMM', 'ru').format(date).toUpperCase(),
        ),
      );
      await expandIfCollapsed(
        tester,
        find.text(DateFormat('dd MMMM yyyy, EEEE', 'ru').format(date)),
      );
      await ensureWorkoutGroupExpanded(tester, yesterday(), id);

      for (var i = 0; i < 2; i++) {
        await tapWorkoutCard(tester, workoutCardTitle(name).at(i));
      }
      await tester.tap(find.text('Перенести'));
      await tester.pumpAndSettle();

      Finder okFinder = find.widgetWithText(TextButton, 'OK');
      if (okFinder.evaluate().isEmpty) {
        okFinder = find.widgetWithText(TextButton, 'ОК');
      }
      if (okFinder.evaluate().isEmpty) {
        okFinder = find
            .descendant(
              of: find.byType(DatePickerDialog),
              matching: find.byType(TextButton),
            )
            .last;
      }
      await tester.tap(okFinder);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const Key('workoutTable_confirmMoveButton')),
      );
      await tester.pumpAndSettle();

      expect(find.text('$name · 2 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(2));
    });

    testWidgets('long-press и правый клик по карточке внутри группы',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);
      expect(groupHeader(today(), id), findsOneWidget);

      await tester.longPress(workoutCardTitle(name).first);
      await tester.pumpAndSettle();
      expect(find.text('Прогресс'), findsOneWidget);
      expect(find.text('Переместить вниз'), findsOneWidget);
      expect(find.text('Переместить вверх'), findsNothing);

      await tester.tap(find.byType(ModalBarrier).last);
      await tester.pumpAndSettle();

      await tester.tap(
        workoutCardTitle(name).last,
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Переместить вверх'), findsOneWidget);
      expect(find.text('Переместить вниз'), findsNothing);
    });

    testWidgets('Undo из раскрытой группы раскрывает восстановленную запись',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);

      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      ));
      await tester.pumpAndSettle();
      expect(store.workouts, hasLength(1));
      expect(workoutCardTitle(name), findsOneWidget,
          reason: 'после удаления одиночная запись видна без заголовка');

      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(2));
      expect(find.text('$name · 2 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(2),
          reason: 'после Undo группа раскрыта: восстановленная запись видна');
      await drainUndoTimer(tester);
    });

    testWidgets('Undo из группы из трёх записей сохраняет раскрытие',
        (tester) async {
      await seedSame(date: today(), count: 3);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);

      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      ));
      await tester.pumpAndSettle();
      expect(store.workouts, hasLength(2));
      expect(workoutCardTitle(name), findsNWidgets(2));

      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(3));
      expect(find.text('$name · 3 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(3),
          reason: 'группа из 3+ записей остаётся раскрытой и после Undo');
      await drainUndoTimer(tester);
    });

    testWidgets('Undo удаления всей группы раскрывает восстановленную группу',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);

      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      await tapWorkoutCard(tester, workoutCardTitle(name).at(1));
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      ));
      await tester.pumpAndSettle();
      expect(store.workouts, isEmpty);
      expect(groupHeader(today(), id), findsNothing);

      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(2));
      expect(find.text('$name · 2 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(2),
          reason: 'обе восстановленные записи видны без ручного раскрытия');
      await drainUndoTimer(tester);
    });

    testWidgets('удаление всей группы убирает заголовок', (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);

      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      await tapWorkoutCard(tester, workoutCardTitle(name).at(1));
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      ));
      await tester.pumpAndSettle();

      expect(store.workouts, isEmpty);
      expect(groupHeader(today(), id), findsNothing);
      expect(workoutCardTitle(name), findsNothing);
      await drainUndoTimer(tester);
    });

    testWidgets('смена профиля сбрасывает раскрытие групп', (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);
      expect(workoutCardTitle(name), findsNWidgets(2));

      await store.addProfile(ProfileEntry(id: 0, name: 'Второй'));
      await store.switchProfile(store.profiles.last.id);
      await tester.pumpAndSettle();
      await store.switchProfile(store.profiles.first.id);
      await tester.pumpAndSettle();

      expect(find.text('$name · 2 записи'), findsOneWidget);
      expect(workoutCardTitle(name), findsNothing,
          reason: 'состояние раскрытия не переносится между профилями');
    });

    testWidgets('после удаления одной записи группа становится одиночной карточкой',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);
      expect(groupHeader(today(), id), findsOneWidget);

      await tapWorkoutCard(tester, workoutCardTitle(name).first);
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Удалить'),
      ));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(1));
      expect(groupHeader(today(), id), findsNothing);
      expect(workoutCardTitle(name), findsOneWidget);
      await drainUndoTimer(tester);
    });

    testWidgets('сворачивание дня сохраняет раскрытие группы', (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);
      expect(groupHeader(today(), id), findsOneWidget);
      expect(workoutCardTitle(name), findsNWidgets(2));

      final dayLabel = DateFormat('dd MMMM yyyy, EEEE', 'ru')
          .format(DateTime.now());
      await tester.tap(find.text(dayLabel));
      await tester.pumpAndSettle();
      expect(workoutCardTitle(name), findsNothing, reason: 'день свёрнут');

      await tester.tap(find.text(dayLabel));
      await tester.pumpAndSettle();
      expect(workoutCardTitle(name), findsNWidgets(2),
          reason: 'состояние группы пережило сворачивание дня');
    });

    testWidgets('перемещение записи меняет порядок карточек в группе',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final name = store.exercises.first.name;
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();
      await ensureWorkoutGroupExpanded(tester, today(), id);
      expect(groupHeader(today(), id), findsOneWidget);

      Finder cardWith(String text) => find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText().contains(text),
          );
      expect(
        tester.getTopLeft(cardWith('50.0 кг')).dy,
        lessThan(tester.getTopLeft(cardWith('51.0 кг')).dy),
      );

      await tester.longPress(workoutCardTitle(name).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Переместить вниз'));
      await tester.pumpAndSettle();

      expect(
        tester.getTopLeft(cardWith('51.0 кг')).dy,
        lessThan(tester.getTopLeft(cardWith('50.0 кг')).dy),
      );
      expect(workoutCardTitle(name), findsNWidgets(2));
    });

    testWidgets('заголовок группы — карточка с бейджем и превью',
        (tester) async {
      final exercise = store.exercises.first;
      await store.addWorkoutsBatch([
        WorkoutEntry(
            id: 0, date: today(), exerciseId: exercise.id,
            sets: 3, reps: 10, weight: 50, order: 1, isExec: true),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: exercise.id,
            sets: 3, reps: 8, weight: 55, order: 2),
        WorkoutEntry(
            id: 0, date: today(), exerciseId: exercise.id,
            sets: 3, reps: 8, weight: 60, order: 3),
      ]);
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final header = groupHeader(today(), exercise.id);
      expect(header, findsOneWidget);
      expect(
        find.ancestor(of: header, matching: find.byType(Card)),
        findsOneWidget,
        reason: 'заголовок — карточка в ритме записей',
      );
      expect(
        find.descendant(of: header, matching: find.byType(Badge)),
        findsOneWidget,
        reason: 'бейдж-счётчик',
      );
      final card = tester.widget<Card>(
        find.ancestor(of: header, matching: find.byType(Card)),
      );
      final colors = AppColors.of(tester.element(header));
      expect(card.color, isNot(colors.successBg),
          reason: 'выполнены не все — цвет нейтральный');

      final summaryText = tester.widget<Text>(find.byKey(ValueKey(
        'workoutGroupSummary|${today()}|${exercise.id}',
      )));
      final plain = summaryText.textSpan!.toPlainText();
      expect(plain, contains('◐ Выполнено 1 из 3'),
          reason: 'статус как в сводке дня');
      expect(plain, contains('50–60 кг'), reason: 'диапазон веса');
      final statusSpan =
          (summaryText.textSpan! as TextSpan).children!.first as TextSpan;
      expect(statusSpan.style?.color, colors.warningText,
          reason: 'партиал — warningText, как у дня');
    });

    testWidgets('все записи выполнены — карточка группы successBg',
        (tester) async {
      await seedSame(date: today(), count: 2, isExec: true);
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final header = groupHeader(today(), id);
      final card = tester.widget<Card>(
        find.ancestor(of: header, matching: find.byType(Card)),
      );
      final colors = AppColors.of(tester.element(header));
      expect(card.color, colors.successBg);

      final summaryText = tester.widget<Text>(find.byKey(ValueKey(
        'workoutGroupSummary|${today()}|$id',
      )));
      expect(summaryText.textSpan!.toPlainText(), contains('✅ Выполнено'));
      final statusSpan =
          (summaryText.textSpan! as TextSpan).children!.first as TextSpan;
      expect(statusSpan.style?.color, colors.successText,
          reason: 'все выполнены — successText, как у дня');
    });

    testWidgets('при раскрытии подпись «свернуть» и шеврон поворачивается',
        (tester) async {
      await seedSame(date: today(), count: 2);
      final id = store.exercises.first.id;
      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final header = groupHeader(today(), id);
      await tester.tap(header);
      await tester.pumpAndSettle();

      final summaryText = tester.widget<Text>(find.byKey(ValueKey(
        'workoutGroupSummary|${today()}|$id',
      )));
      expect(
        summaryText.textSpan!.toPlainText(),
        allOf(contains('❌ Не выполнено'), contains('свернуть')),
      );
      final rotation = tester.widget<AnimatedRotation>(
        find.descendant(of: header, matching: find.byType(AnimatedRotation)),
      );
      expect(rotation.turns, 0.5);
    });

    testWidgets(
        'заголовок карточки: имя жирным, категория обычно, пробелы схлопнуты',
        (tester) async {
      final categoryId = await store.addCategory(
        CategoryEntry(id: 0, name: '  Мио\n  группа\t'),
      );
      final exerciseId = await store.addExercise(ExerciseEntry(
        id: 0,
        name: '  Жим\n  с   переносами\t',
        categoryId: categoryId,
      ));
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: today(),
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 50,
        order: 1,
      ));
      await store.markDoubleTapSeen();
      await store.markLongPressSeen();

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      final titleFinder = workoutCardTitle('Жим с переносами');
      expect(titleFinder, findsOneWidget);
      final title = tester.widget<Text>(titleFinder);
      final root = title.textSpan! as TextSpan;
      expect(root.toPlainText(), 'Жим с переносами — Мио группа');
      expect(root.style?.fontWeight, FontWeight.normal);

      final spans = root.children!.cast<TextSpan>().toList();
      expect(spans, hasLength(2));
      expect(spans.first.text, 'Жим с переносами');
      expect(spans.first.style?.fontWeight, FontWeight.bold);
      expect(spans.last.text, ' — Мио группа');
      expect(spans.last.style?.fontWeight, isNull);
    });
  });

  group('мультидата добавления', () {
    String fmt(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

    String today() => fmt(DateTime.now());

    Future<void> selectExercise(
        WidgetTester tester, ExerciseEntry exercise) async {
      final field = find.byWidgetPredicate(
        (w) => w is InputDecorator && w.decoration.labelText == 'Упражнение',
      );
      expect(field, findsOneWidget);
      await tester.tap(field);
      await tester.pumpAndSettle();

      final sheet = find.byType(BottomSheet);
      final searchField = find.descendant(
        of: sheet,
        matching: find.byType(TextField),
      );
      expect(searchField, findsOneWidget);
      await tester.enterText(searchField, exercise.name);
      await tester.pumpAndSettle();

      final resultTile = find.descendant(
        of: find.descendant(of: sheet, matching: find.byType(ListTile)),
        matching: find.text(exercise.name),
      );
      expect(resultTile, findsOneWidget);
      await tester.tap(resultTile);
      await tester.pumpAndSettle();
    }

    Future<void> fillStrength(WidgetTester tester, ExerciseEntry exercise) async {
      await tester.tap(find.text('Добавить').first);
      await tester.pumpAndSettle();
      await selectExercise(tester, exercise);

      final weightField = find.ancestor(
        of: find.text('Вес (кг)'),
        matching: find.byType(TextField),
      ).first;
      await tester.ensureVisible(weightField);
      await tester.enterText(weightField, '60');
      await tester.pump();
    }

    Future<void> addOneDate(WidgetTester tester) async {
      final button = find.byKey(const Key('workoutEntryDialog_addDate'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    Future<void> tapSave(WidgetTester tester) async {
      final save = find.text('Добавить').last;
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
    }

    testWidgets('ручной add на 3 даты: 3 записи, order по каждой дате',
        (tester) async {
      final exercise = store.exercises.first;
      final extra1 = DateTime.now().add(const Duration(days: 3));
      final extra2 = DateTime.now().add(const Duration(days: 5));
      var index = 0;

      await tester.pumpWidget(wrap(pickDate: (context, initial) async {
        final values = [extra1, extra2];
        if (index >= values.length) return null;
        return values[index++];
      }));
      await tester.pumpAndSettle();

      await fillStrength(tester, exercise);
      await addOneDate(tester);
      await addOneDate(tester);

      await tapSave(tester);

      await tester.tap(find.byKey(const Key('workoutTable_confirmAddButton')));
      await tester.pumpAndSettle();

      final dates = store.workouts.map((w) => w.date).toList()..sort();
      expect(dates, [today(), fmt(extra1), fmt(extra2)]..sort());
      for (final w in store.workouts) {
        expect(w.order, 1, reason: 'на каждой дате одна запись — order 1');
      }
    });

    testWidgets('«из дня» на 2 даты: 2 упражнения × 2 даты', (tester) async {
      final exerciseA = store.exercises[0];
      final exerciseB = store.exercises[1];
      final dayId = await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'День A',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: exerciseA.id,
            sets: 3,
            reps: 10,
            weight: 20,
          ),
          PlannedExercise(
            id: 0,
            exerciseId: exerciseB.id,
            sets: 3,
            reps: 8,
            weight: 25,
          ),
        ],
      ));
      final extra = DateTime.now().add(const Duration(days: 4));

      await tester.pumpWidget(wrap(pickDate: (context, initial) async => extra));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Добавить').first);
      await tester.pumpAndSettle();

      final dayDropdown = tester.widget<DropdownButtonFormField<int?>>(
        find.byType(DropdownButtonFormField<int?>),
      );
      dayDropdown.onChanged!(dayId);
      await tester.pumpAndSettle();

      await addOneDate(tester);
      await tapSave(tester);
      await tester.tap(find.byKey(const Key('workoutTable_confirmAddButton')));
      await tester.pumpAndSettle();

      expect(store.workouts, hasLength(4));
      final perDate = <String, int>{};
      for (final w in store.workouts) {
        perDate[w.date] = (perDate[w.date] ?? 0) + 1;
      }
      expect(perDate[today()], 2);
      expect(perDate[fmt(extra)], 2);
      expect(
        store.workouts.where((w) => w.date == today()).map((w) => w.order),
        unorderedEquals([1, 2]),
      );
    });

    testWidgets('отмена подтверждения — записей не появляется', (tester) async {
      final exercise = store.exercises.first;
      final extra = DateTime.now().add(const Duration(days: 6));

      await tester.pumpWidget(wrap(pickDate: (context, initial) async => extra));
      await tester.pumpAndSettle();

      await fillStrength(tester, exercise);
      await addOneDate(tester);
      await tapSave(tester);

      expect(find.text('Добавить записи?'), findsOneWidget);
      await tester.tap(find.text('Отмена').last);
      await tester.pumpAndSettle();

      expect(store.workouts, isEmpty);
    });

    testWidgets('одна дата: без подтверждения и без мультистроки',
        (tester) async {
      final exercise = store.exercises.first;

      await tester.pumpWidget(wrap());
      await tester.pumpAndSettle();

      await fillStrength(tester, exercise);
      expect(find.byKey(const Key('workoutEntryDialog_addDate')), findsOneWidget);

      await tapSave(tester);

      expect(find.byKey(const Key('workoutTable_confirmAddButton')), findsNothing);
      expect(store.workouts, hasLength(1));
      expect(store.workouts.single.date, today());
    });
  });
}
