import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';

/// Интеграционный тест полного recovery-цикла на реальном файловом I/O:
///
///   карантин битого main → pending write → типизированное
///   pending-исключение → `dismissQuarantine` → данные в main →
///   чтение новым инстансом store.
///
/// **Зачем:** unit-тесты проверяют карантин, pending-файл и
/// `PendingWriteException` по отдельности. Здесь проверяется связка
/// целиком: что pending-запись не теряется при разрешении карантина,
/// что main после `dismissQuarantine` валиден и читается после
/// «restart», и что `corruptionCache` честно показывает `hasPending`
/// сразу после pending-перехода (а не только после явного refresh).
///
/// **Эмуляция карантина:** до `createForTesting()` в temp-каталог
/// пишутся валидные `profiles.json`/`app_state.json` и битый файл
/// (например `workouts.json` = `'{not json'`). `DataManager.init`
/// копирует битое содержимое в `<base>.corrupt-<ts>.json` и выставляет
/// `_wasQuarantined`; дальнейшие `_saveData` идут в
/// `<base>.recovery-pending.json`.
void main() {
  late Directory tempDir;
  late Future<Directory> Function() originalDirectoryProvider;

  setUp(() async {
    // Запоминаем продовый провайдер, чтобы вернуть его в tearDown
    // (статика DataManager живёт дольше одного теста).
    originalDirectoryProvider = DataManager.directoryProvider;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_recovery_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
  });

  tearDown(() async {
    DataManager.directoryProvider = originalDirectoryProvider;
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Пишет «стартовое» состояние до `init`: валидный профиль id=1,
  /// `app_state.json` с `currentProfileId: 1` (схема — актуальная,
  /// чтобы `init` не гонял миграции) и битый [corruptFile].
  Future<void> writeSeedFiles({required String corruptFile}) async {
    await File(
      '${tempDir.path}/$kProfilesFileName',
    ).writeAsString('[{"id":1,"name":"A"}]');
    await File('${tempDir.path}/$kAppStateFileName').writeAsString(
      '[{"id":1,"currentProfileId":1,'
      '"schemaVersion":${AppState.currentSchemaVersion}}]',
    );
    await File('${tempDir.path}/$corruptFile').writeAsString('{not json');
  }

  File mainFile(String fileName) => File('${tempDir.path}/$fileName');

  File pendingFile(String fileName) =>
      File('${tempDir.path}/$fileName.recovery-pending.json');

  /// `CorruptionInfo` по base из кэша store. Кэш собирается в `init`,
  /// поэтому отсутствие base — ошибка теста, а не `null`-сценарий.
  CorruptionInfo corruptionFor(AppDataStore store, String base) {
    final cache = store.corruptionCache;
    expect(
      cache,
      isNotNull,
      reason: 'corruptionCache должен быть собран в init',
    );
    for (final info in cache!) {
      if (info.base == base) return info;
    }
    fail('в corruptionCache нет base=$base');
  }

  WorkoutEntry workoutFor(int exerciseId, {String comment = 'pending'}) =>
      WorkoutEntry(
        id: 0,
        date: '2026-11-04',
        exerciseId: exerciseId,
        sets: 3,
        reps: 12,
        weight: 55.0,
        comment: comment,
      );

  /// Выполняет [action] и возвращает пойманное pending-исключение
  /// (базовый тип — наследники sealed). Успех действия — ошибка теста;
  /// исключение другого типа пробрасывается как есть.
  Future<PendingWriteExceptionBase> capturePending(
    Future<void> Function() action,
    String description,
  ) async {
    try {
      await action();
    } on PendingWriteExceptionBase catch (e) {
      return e;
    }
    fail('$description должен бросить PendingWriteExceptionBase');
  }

  test('карантин workouts → pending → PendingWriteException<int> → '
      'dismissQuarantine → запись в main и читается после restart', () async {
    await writeSeedFiles(corruptFile: kWorkoutsFileName);

    // ──────────────────────────────────────────────────────────
    // 1. init: битый main уехал в карантин, pending ещё нет.
    // ──────────────────────────────────────────────────────────
    final store = await AppDataStore.createForTesting();
    expect(store.hasAnyPendingRecovery, isFalse);

    final before = corruptionFor(store, 'workouts');
    expect(before.wasQuarantined, isTrue);
    expect(before.hasPending, isFalse);
    expect(before.corruptFiles, isNotEmpty);

    expect(
      store.exercises,
      isNotEmpty,
      reason:
          'дефолтные упражнения должны создаться: exercises.json '
          'не в карантине',
    );
    final exerciseId = store.exercises.first.id;

    // ──────────────────────────────────────────────────────────
    // 2. addWorkout при карантине: запись успешна, но ушла
    //    в pending — об этом сообщает PendingWriteException<int>.
    // ──────────────────────────────────────────────────────────
    final caught = await capturePending(
      () => store.addWorkout(workoutFor(exerciseId)),
      'addWorkout',
    );

    expect(caught, isA<PendingWriteException<int>>());
    final pending = caught as PendingWriteException<int>;
    expect(pending.result, greaterThan(0));
    expect(pending.pendingBases, contains(kWorkoutsFileName));

    expect(store.hasAnyPendingRecovery, isTrue);
    expect(await pendingFile(kWorkoutsFileName).exists(), isTrue);

    // ──────────────────────────────────────────────────────────
    // 3. dismissQuarantine: pending удалён, текущие записи
    //    записаны в main.
    // ──────────────────────────────────────────────────────────
    await store.dismissQuarantine('workouts');

    expect(store.hasAnyPendingRecovery, isFalse);
    expect(await pendingFile(kWorkoutsFileName).exists(), isFalse);

    final main = mainFile(kWorkoutsFileName);
    expect(await main.exists(), isTrue);
    final onDisk = jsonDecode(await main.readAsString()) as List<dynamic>;
    expect(onDisk, hasLength(1));
    final saved = onDisk.single as Map<String, dynamic>;
    expect(saved['comment'], 'pending');
    expect(saved['profileId'], 1);
    expect(saved['exerciseId'], exerciseId);

    // Кэш пересобран: pending больше нет (сам файл карантина
    // остаётся на диске — его удаляет пользователь вручную).
    final afterDismiss = corruptionFor(store, 'workouts');
    expect(afterDismiss.hasPending, isFalse);
    expect(afterDismiss.wasQuarantined, isFalse);

    // ──────────────────────────────────────────────────────────
    // 4. «Restart»: новый инстанс видит запись в main.
    // ──────────────────────────────────────────────────────────
    final restarted = await AppDataStore.createForTesting();
    expect(restarted.hasAnyPendingRecovery, isFalse);
    expect(restarted.workouts, hasLength(1));
    expect(restarted.workouts.single.comment, 'pending');
    expect(restarted.workouts.single.id, pending.result);
  });

  test('void-метод при карантине settings → PendingWriteExceptionVoid '
      '(не generic), pendingBases содержит settings.json', () async {
    await writeSeedFiles(corruptFile: kSettingsFileName);

    final store = await AppDataStore.createForTesting();
    final info = corruptionFor(store, 'settings');
    expect(info.wasQuarantined, isTrue);
    expect(info.hasPending, isFalse);

    // markLongPressSeen возвращает Future<void> → _mutateVoid
    // должен бросить именно не-generic вариант.
    final caught = await capturePending(
      () => store.markLongPressSeen(),
      'markLongPressSeen',
    );

    expect(caught, isA<PendingWriteExceptionVoid>());
    expect(caught, isNot(isA<PendingWriteException<int>>()));
    expect(caught.pendingBases, [kSettingsFileName]);

    expect(store.hasAnyPendingRecovery, isTrue);
    expect(await pendingFile(kSettingsFileName).exists(), isTrue);

    // Запись реально применена в памяти: флаг подсказки установлен
    // у активного профиля (pending — это не откат операции).
    expect(store.settings, isNotNull);
    expect(store.settings!.profileId, 1);
    expect(store.settings!.workoutTipsLongPressSeen, isTrue);
  });

  test(
    'refreshCorruptionInfo после pending: workouts.hasPending == true',
    () async {
      await writeSeedFiles(corruptFile: kWorkoutsFileName);

      final store = await AppDataStore.createForTesting();

      // До pending: карантин есть, pending нет.
      final afterInit = corruptionFor(store, 'workouts');
      expect(afterInit.hasPending, isFalse);
      expect(afterInit.wasQuarantined, isTrue);
      expect(afterInit.corruptFiles, isNotEmpty);

      final exerciseId = store.exercises.first.id;
      await expectLater(
        () => store.addWorkout(workoutFor(exerciseId)),
        throwsA(isA<PendingWriteException<int>>()),
      );

      // Кэш обновляется уже в самом pending-переходе (_mutate
      // вызывает _refreshCorruptionInfoSilent до throw).
      final afterPending = corruptionFor(store, 'workouts');
      expect(afterPending.hasPending, isTrue);
      expect(afterPending.wasQuarantined, isTrue);

      // Явный refresh не должен «потерять» pending.
      await store.refreshCorruptionInfo();
      final refreshed = corruptionFor(store, 'workouts');
      expect(refreshed.hasPending, isTrue);
      expect(refreshed.wasQuarantined, isTrue);
      expect(refreshed.corruptFiles, isNotEmpty);

      expect(store.hasAnyPendingRecovery, isTrue);
      expect(await pendingFile(kWorkoutsFileName).exists(), isTrue);
    },
  );

  // ==================== UTF-8 main: restart-цикл ====================

  const utf8BadBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

  List<File> utf8MainCopies() => tempDir
      .listSync()
      .whereType<File>()
      .where((f) => f.path
          .split(RegExp(r'[\\/]'))
          .last
          .startsWith('${kWorkoutsFileName.replaceAll('.json', '')}.corrupt-'))
      .toList();

  test('UTF-8 main: restart1→restart2→pending→restart3', () async {
    await writeSeedFiles(corruptFile: kWorkoutsFileName);
    await mainFile(kWorkoutsFileName).writeAsBytes(utf8BadBytes);

    // init #1: main остаётся байт-в-байт, копия одна, флаги активны.
    final store1 = await AppDataStore.createForTesting();
    expect(await mainFile(kWorkoutsFileName).readAsBytes(), utf8BadBytes);
    expect(utf8MainCopies(), hasLength(1));
    expect(store1.workouts, isEmpty);
    final info1 = corruptionFor(store1, 'workouts');
    expect(info1.wasQuarantined, isTrue);
    expect(info1.mainQuarantined, isTrue);
    final exId = store1.exercises.first.id;

    // Запись → pending, main/копия не тронуты.
    final caught = await capturePending(
      () => store1.addWorkout(workoutFor(exId)),
      'addWorkout',
    );
    expect(caught, isA<PendingWriteException<int>>());
    final pending = pendingFile(kWorkoutsFileName);
    expect(
      jsonDecode(await pending.readAsString()) as List,
      hasLength(1),
    );
    expect(await mainFile(kWorkoutsFileName).readAsBytes(), utf8BadBytes);
    expect(utf8MainCopies(), hasLength(1));

    // init #2: pending загружен, probe main при pending → mainQuarantined,
    // вторая копия не создаётся.
    final store2 = await AppDataStore.createForTesting();
    expect(store2.workouts, hasLength(1));
    final info2 = corruptionFor(store2, 'workouts');
    expect(info2.wasQuarantined, isTrue);
    expect(info2.hasPending, isTrue);
    expect(info2.mainQuarantined, isTrue);
    expect(await mainFile(kWorkoutsFileName).readAsBytes(), utf8BadBytes);
    expect(utf8MainCopies(), hasLength(1));

    // Вторая запись: pending уже есть → без throw, 2 записи.
    await store2.addWorkout(workoutFor(exId, comment: 'second'));
    expect(
      jsonDecode(await pending.readAsString()) as List,
      hasLength(2),
    );

    await store2.dismissQuarantine('workouts');
    expect(await pending.exists(), isFalse);
    final afterDismiss = corruptionFor(store2, 'workouts');
    expect(afterDismiss.wasQuarantined, isFalse);
    expect(afterDismiss.hasPending, isFalse);
    final mainList =
        jsonDecode(await mainFile(kWorkoutsFileName).readAsString()) as List;
    expect(mainList, hasLength(2));

    // init #3: main валиден, pending нет, копия .corrupt-* остаётся
    // (dismissQuarantine её не удаляет — это отдельное действие).
    final store3 = await AppDataStore.createForTesting();
    expect(store3.workouts, hasLength(2));
    expect(await pending.exists(), isFalse);
    expect(utf8MainCopies(), hasLength(1));
    expect(corruptionFor(store3, 'workouts').wasQuarantined, isFalse);
    expect(corruptionFor(store3, 'workouts').mainQuarantined, isFalse);
  });

  test('UTF-8 без pending: init #1 → init #2 → запись в pending', () async {
    await writeSeedFiles(corruptFile: kWorkoutsFileName);
    await mainFile(kWorkoutsFileName).writeAsBytes(utf8BadBytes);

    final store1 = await AppDataStore.createForTesting();
    expect(corruptionFor(store1, 'workouts').wasQuarantined, isTrue);
    expect(utf8MainCopies(), hasLength(1));
    final exId = store1.exercises.first.id;

    // init #2 без записи в pending: main всё ещё bad, копия одна,
    // флаги снова true.
    final store2 = await AppDataStore.createForTesting();
    expect(await mainFile(kWorkoutsFileName).readAsBytes(), utf8BadBytes);
    expect(utf8MainCopies(), hasLength(1));
    expect(corruptionFor(store2, 'workouts').wasQuarantined, isTrue);
    expect(corruptionFor(store2, 'workouts').mainQuarantined, isTrue);

    final caught = await capturePending(
      () => store2.addWorkout(workoutFor(exId)),
      'addWorkout',
    );
    expect(caught, isA<PendingWriteException<int>>());
    expect(await mainFile(kWorkoutsFileName).readAsBytes(), utf8BadBytes);
    expect(utf8MainCopies(), hasLength(1));
    expect(await pendingFile(kWorkoutsFileName).exists(), isTrue);
  });
}
