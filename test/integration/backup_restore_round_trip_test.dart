import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:convert';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/utils/timestamp.dart';
import 'package:drblackfit/constants.dart';

/// Интеграционный round-trip: реальные данные → реальный ZIP →
/// реальная распаковка → реальный `reloadAll()`.
///
/// До этого файла каждая из половин тестировалась изолированно:
/// `backup_manager_test.dart` — на `performRestoreLocked` с моками и
/// `buildZipBytesForTesting`, `app_data_store_test.dart` — на CRUD и
/// `reloadAll()`. Связка «UI-данные → диск → ZIP → другой каталог →
/// восстановление» не проверялась нигде.
///
/// Сценарий полностью реалистичен:
///  1. tempDir1: `AppDataStore` c данными (два профиля, workout,
///     measurement, day, settings с нестандартной темой).
///  2. Собираем ZIP через `buildZipBytesForTesting` (тот же путь, что
///     использует прод `backup()`).
///  3. tempDir2: свежий `AppDataStore` (только дефолты).
///  4. `performRestoreLocked` с `reload: store2.reloadAll`.
///  5. Проверяем: outcome == success, auto-backup создан, store2
///     содержит **те же** данные, что store1, побайтово по `toMap()`.
void main() {
  late Directory tempDir1;
  late Directory tempDir2;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  Future<RestoreOutcome> restoreLocked({
    required AppDataStore store,
    required String zipPath,
    required String archiveName,
    required void Function(String) showInfo,
    required void Function(String) showWarning,
    required void Function(String) showError,
  }) async {
    final exec = await StorageWriteGate.shared.run(
      (lease) => BackupManager.performRestoreLocked(
        store: store,
        appDocDir: store.storageDirectory!,
        zipPath: zipPath,
        archiveName: archiveName,
        lease: lease,
      ),
    );
    for (final message in exec.messages) {
      switch (message.kind) {
        case RestoreMessageKind.info:
          showInfo(message.text);
          break;
        case RestoreMessageKind.warning:
          showWarning(message.text);
          break;
        case RestoreMessageKind.error:
          showError(message.text);
          break;
      }
    }
    return exec.outcome;
  }

  setUp(() async {
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;
    StorageRecoveryRegistry.resetForTests();
    AppDataStore.debugHook = null;

    tempDir1 = await Directory.systemTemp.createTemp('drblackfit_int1_');
    tempDir2 = await Directory.systemTemp.createTemp('drblackfit_int2_');

    // Пока ни один store не создан — можно направить провайдеры.
    // Каждый этап перенаправит их на свой каталог.
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    BackupManager.pickFileProvider = () async => null;
    BackupManager.shareProvider =
        (_) async => ShareResult('', ShareResultStatus.success);
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    AppDataStore.debugHook = null;
    StorageRecoveryRegistry.resetForTests();
    if (await tempDir1.exists()) await tempDir1.delete(recursive: true);
    if (await tempDir2.exists()) await tempDir2.delete(recursive: true);
  });

  test(
      'round-trip: seed → backup → fresh store → restore → data match',
      () async {
    // ────────────────────────────────────────────────────────────
    // Фаза 1. Seed в tempDir1
    // ────────────────────────────────────────────────────────────
    DataManager.directoryProvider = () async => tempDir1;
    final store1 = await AppDataStore.createForTesting();

    // Данные только в активном профиле — иначе фильтр-геттеры
    // (`store.workouts` и т.п.) не покажут чужие записи, и сравнение
    // понадобится вести по-другому. Мультипрофильность проверяем
    // отдельно — вторым профилем без данных (см. ниже).
    await store1.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-09-15',
      exerciseId: store1.exercises.first.id,
      sets: 4,
      reps: 8,
      weight: 72.5,
      completedSets: 2,
      comment: 'test workout',
    ));
    await store1.addMeasurement(MeasurementEntry(
      id: 0,
      categoryId: store1.measurementCategories.first.id,
      value: 82.5,
      date: '2026-09-15',
    ));
    await store1.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'PushDay',
      exercises: [
        PlannedExercise(
          id: 0,
          exerciseId: store1.exercises[0].id,
          sets: 3,
          reps: 10,
          weight: 50.0,
          position: 1,
        ),
      ],
      comment: 'rest day tomorrow',
    ));
    await store1.patchSettings(SettingsPatch.fromEntry(SettingsEntry(
      id: 0,
      weight: 75.0,
      age: 30,
      defaultSets: 4,
      defaultReps: 6,
      themeMode: 'dark',
      trackSetsProgress: true,
      autoStartRestTimer: true,
    )));
    // Второй профиль — без данных. Проверяет, что profiles.json
    // (мультипрофильность) переживает round-trip.
    await store1.addProfile(ProfileEntry(id: 0, name: 'Profile2'));

    // Нормализация: order 0 → 1 и прочие миграции. Без этого шага
    // store1 на диске имеет order=0, а store2 после restore прогонит
    // миграции и получит order=1 — сравнение упадёт не из-за бага,
    // а из-за несимметричности теста.
    await store1.reloadAll();

    final before = _snapshot(store1);
    expect(before.workouts, hasLength(1));
    expect(before.measurements, hasLength(1));
    expect(before.trainingDays, hasLength(1));
    expect(before.profiles, hasLength(2));
    expect(before.settings, isNotNull);

    // ────────────────────────────────────────────────────────────
    // Фаза 2. Собираем ZIP
    // ────────────────────────────────────────────────────────────
    final zipBytes = await BackupManager.buildZipBytesForTesting(tempDir1);
    expect(zipBytes, isNotNull);
    final zipFile = File('${tempDir1.path}/round_trip.zip');
    await zipFile.writeAsBytes(zipBytes!);

    // ────────────────────────────────────────────────────────────
    // Фаза 3. Свежий store в tempDir2
    // ────────────────────────────────────────────────────────────
    DataManager.directoryProvider = () async => tempDir2;
    BackupManager.appDocDirProvider = () async => tempDir2;
    BackupManager.tempDirProvider = () async => tempDir2;

    final store2 = await AppDataStore.createForTesting();
    expect(store2.profiles, hasLength(1));
    expect(store2.workouts, isEmpty);
    expect(store2.settings, isNull);

    // ────────────────────────────────────────────────────────────
    // Фаза 4. Восстанавливаем
    // ────────────────────────────────────────────────────────────
    final infos = <String>[];
    final warnings = <String>[];
    final errors = <String>[];

    final outcome = await restoreLocked(
      store: store2,
      zipPath: zipFile.path,
      archiveName: 'round_trip.zip',
      showInfo: infos.add,
      showWarning: warnings.add,
      showError: errors.add,
    );

    expect(errors, isEmpty);
    expect(outcome, RestoreOutcome.success);
    expect(infos, hasLength(1));
    expect(infos.first, contains('Восстановлено'));
    expect(infos.first, contains('Копия прежних данных'));

    // ────────────────────────────────────────────────────────────
    // Фаза 5. Проверяем восстановленные данные
    // ────────────────────────────────────────────────────────────
    final after = _snapshot(store2);

    expect(after.profiles.toSet(), before.profiles.toSet());
    expect(after.profiles, hasLength(2));

    expect(after.workouts, hasLength(1));
    expect(after.workouts.toSet(), before.workouts.toSet());
    // Прогресс по подходам — обычное поле JSON, backup/restore его несёт.
    expect(store2.workouts.single.completedSets, 2);
    expect(after.measurements.toSet(), before.measurements.toSet());
    expect(after.trainingDays.toSet(), before.trainingDays.toSet());

    // Settings — по полям и по toMap (ловит и потерю themeMode,
    // и сброс флагов подсказок, и несовпадение id/profileId).
    expect(after.settings, isNotNull);
    expect(after.settings!.weight, 75.0);
    expect(after.settings!.age, 30);
    expect(after.settings!.defaultSets, 4);
    expect(after.settings!.defaultReps, 6);
    expect(after.settings!.themeMode, 'dark');
    expect(after.settings!.trackSetsProgress, isTrue);
    expect(after.settings!.autoStartRestTimer, isTrue);
    expect(
      after.settings!.toMap(),
      equals(before.settings!.toMap()),
    );

    // ────────────────────────────────────────────────────────────
    // Фаза 6. Побочные эффекты restore
    // ────────────────────────────────────────────────────────────
    final autoBackups = tempDir2
        .listSync()
        .whereType<File>()
        .where((f) => f.path
            .split(Platform.pathSeparator)
            .last
            .startsWith('backup_pre_restore_'))
        .toList();
    expect(autoBackups, hasLength(1));

    expect(
      tempDir2
          .listSync()
          .whereType<File>()
          .any((f) => f.path.endsWith('round_trip.zip')),
      isFalse,
      reason: 'zip-источник не должен попадать в appDocDir',
    );
  });

  test(
    'restore с traversal в ZIP → unpackFailed*, данные не тронуты, '
    'evil.json не появился за пределами appDocDir',
    () async {
      // ──────────────────────────────────────────────────────────
      // Фаза 1. Данные в tempDir1
      // ──────────────────────────────────────────────────────────
      DataManager.directoryProvider = () async => tempDir1;
      final store1 = await AppDataStore.createForTesting();
      await store1.addWorkout(WorkoutEntry(
        id: 0,
        date: '2026-09-15',
        exerciseId: store1.exercises.first.id,
        sets: 4,
        reps: 8,
        weight: 72.5,
      ));
      await store1.reloadAll();

      // Снимок workouts.json до попытки restore.
      final beforeBytes = await File(
        '${tempDir1.path}/$_workoutsFile',
      ).readAsBytes();

      // ──────────────────────────────────────────────────────────
      // Фаза 2. Злой ZIP: валидный backup (все 10 JSON) + traversal
      //
      // Все 10 обязательны: `_isDrBlackFitBackup` (шаг до распаковки)
      // требует их наличия. Цель теста — traversal-защита
      // `_extractZipToDocs`, поэтому ZIP должен дойти до неё, то есть
      // пройти `_isDrBlackFitBackup`.
      // ──────────────────────────────────────────────────────────
      final evilArchive = Archive();

      // Все 10 известных JSON — пустые списки.
      for (final name in kKnownJsonFiles) {
        final body = utf8Encode('[]');
        evilArchive.addFile(ArchiveFile(name, body.length, body));
      }

      // Подменяем workouts.json «злыми» данными — если traversal
      // случайно пропустит всё остальное, мы увидим это по diff байт.
      final validBody = utf8Encode('[{"id":999}]');
      evilArchive.addFile(ArchiveFile(
        'workouts.json', validBody.length, validBody,
      ));

      // Traversal-нарушитель.
      final evilBody = utf8Encode('hacked');
      evilArchive.addFile(ArchiveFile(
        '../../evil.json', evilBody.length, evilBody,
      ));

      final evilZipBytes = ZipEncoder().encode(evilArchive);
      final evilZip = File('${tempDir1.path}/evil.zip');
      await evilZip.writeAsBytes(evilZipBytes);

      // ──────────────────────────────────────────────────────────
      // Фаза 3. Restore → должен отклонить весь архив
      // ──────────────────────────────────────────────────────────
      final infos = <String>[];
      final errors = <String>[];

      final outcome = await restoreLocked(
        store: store1,
        zipPath: evilZip.path,
        archiveName: 'evil.zip',
        showInfo: infos.add,
        showWarning: (_) {},
        showError: errors.add,
      );

      expect(outcome, RestoreOutcome.unpackFailedRolledBack);
      expect(errors, isNotEmpty);
      expect(
        errors.any((e) => e.contains('Прежние данные восстановлены')),
        isTrue,
      );

      // ──────────────────────────────────────────────────────────
      // Фаза 4. Данные не изменились
      // ──────────────────────────────────────────────────────────
      final afterBytes = await File(
        '${tempDir1.path}/$_workoutsFile',
      ).readAsBytes();
      expect(
        afterBytes,
        equals(beforeBytes),
        reason: 'валидная часть evil ZIP не должна была записаться',
      );

      // ──────────────────────────────────────────────────────────
      // Фаза 5. evil.json не появился ни внутри, ни снаружи
      // ──────────────────────────────────────────────────────────
      expect(
        await File('${tempDir1.path}/evil.json').exists(),
        isFalse,
      );
      expect(
        await File('${tempDir1.parent.path}/evil.json').exists(),
        isFalse,
        reason: 'traversal не должен был выйти за пределы appDocDir',
      );
    },
  );

  test(
    'карантин → pending → restart → applyRecovery: '
    'данные = старые + pending, pending удалён',
    () async {
      // ──────────────────────────────────────────────────────────
      // Фаза 1. Seed: 3 записи с явными id (10, 20, 30).
      // Явные id — чтобы pending-запись (id=1 после карантина)
      // не конфликтовала с recovered: dropped = 0.
      // ──────────────────────────────────────────────────────────
      DataManager.directoryProvider = () async => tempDir1;
      final store1 = await AppDataStore.createForTesting();
      final exerciseId = store1.exercises.first.id;

      await store1.restoreWorkout(WorkoutEntry(
        id: 10,
        date: '2026-09-15',
        exerciseId: exerciseId,
        sets: 3,
        reps: 10,
        weight: 50.0,
        comment: 'old1',
      ));
      await store1.restoreWorkout(WorkoutEntry(
        id: 20,
        date: '2026-09-16',
        exerciseId: exerciseId,
        sets: 4,
        reps: 8,
        weight: 60.0,
        comment: 'old2',
      ));
      await store1.restoreWorkout(WorkoutEntry(
        id: 30,
        date: '2026-09-17',
        exerciseId: exerciseId,
        sets: 5,
        reps: 5,
        weight: 70.0,
        comment: 'old3',
      ));
      await store1.reloadAll();
      expect(store1.workouts, hasLength(3));

      // ──────────────────────────────────────────────────────────
      // Фаза 2. Портим main: обрезаем только последний `]`.
      // `trim-tail` найдёт последнюю `}` и восстановит все 3.
      // ──────────────────────────────────────────────────────────
      final validContent =
          await File('${tempDir1.path}/$kWorkoutsFileName').readAsString();
      expect(validContent.endsWith(']'), isTrue);
      await File('${tempDir1.path}/$kWorkoutsFileName').writeAsString(
        validContent.substring(0, validContent.length - 1),
      );

      // ──────────────────────────────────────────────────────────
      // Фаза 3. «Restart»: новый store видит битый main → карантин.
      // ──────────────────────────────────────────────────────────
      final store2 = await AppDataStore.createForTesting();
      // У AppDataStore нет геттера wasQuarantined — проверяем через
      // corruptionCache (там CorruptionInfo.wasQuarantined).
      expect(
        store2.corruptionCache
                ?.any((i) => i.base == 'workouts' && i.wasQuarantined) ??
            false,
        isTrue,
      );
      expect(store2.workouts, isEmpty);

      // Новые данные при карантине уходят в pending (id=1).
      // `_mutate` сигнализирует об этом `PendingWriteException<int>`:
      // запись успешна, но файл ушёл в pending.
      await expectLater(
        () => store2.addWorkout(WorkoutEntry(
          id: 0,
          date: '2026-11-04',
          exerciseId: exerciseId,
          sets: 3,
          reps: 12,
          weight: 55.0,
          comment: 'pending',
        )),
        throwsA(isA<PendingWriteException<int>>()),
      );
      expect(store2.hasAnyPendingRecovery, isTrue);
      expect(
        await File(
                '${tempDir1.path}/$kWorkoutsFileName.recovery-pending.json')
            .exists(),
        isTrue,
      );

      // ──────────────────────────────────────────────────────────
      // Фаза 4. «Restart»: новый store видит pending → грузит его.
      // ──────────────────────────────────────────────────────────
      final store3 = await AppDataStore.createForTesting();
      expect(store3.workouts, hasLength(1));
      expect(store3.workouts.first.comment, 'pending');
      expect(store3.hasAnyPendingRecovery, isTrue);

      // ──────────────────────────────────────────────────────────
      // Фаза 5. Восстанавливаем старые данные из карантина
      // (через отдельный DataManager: у store нет public
      // tryRecoverCorrupt).
      // ──────────────────────────────────────────────────────────
      final dm = DataManager<WorkoutEntry>(
        kWorkoutsFileName,
        WorkoutEntry.fromMap,
      );
      await dm.init();
      final corruptFiles = await dm.listCorruptFiles();
      final mainCorrupt =
          corruptFiles.firstWhere((c) => !c.isPendingCorrupt).file;
      final attempt = await dm.tryRecoverCorrupt(mainCorrupt);
      expect(attempt.success, isTrue,
          reason: 'trim-tail должен восстановить 3 записи '
              'из обрезанного main');
      expect(attempt.recovered, hasLength(3));
      expect(attempt.strategy, 'trim-tail');

      // ──────────────────────────────────────────────────────────
      // Фаза 6. applyRecovery: merge старых + pending.
      // ──────────────────────────────────────────────────────────
      final result = await store3.applyRecovery(
        'workouts',
        mainCorrupt,
        attempt.recovered,
      );
      expect(result.success, isTrue);
      expect(result.applied, 3);
      expect(result.droppedConflicts, 0);
      expect(result.preRecoveryBackupPath, isNotNull);

      // ──────────────────────────────────────────────────────────
      // Фаза 7. Проверка: 4 записи, pending удалён, кэш карантинов
      // пересобран (main corrupt остался на диске — но
      // wasQuarantined = false, hasPending = false).
      // ──────────────────────────────────────────────────────────
      expect(store3.workouts, hasLength(4));
      expect(
        store3.workouts.map((w) => w.id).toList()..sort(),
        [1, 10, 20, 30],
      );
      expect(
        store3.workouts.map((w) => w.comment).toSet(),
        {'old1', 'old2', 'old3', 'pending'},
      );
      expect(store3.hasAnyPendingRecovery, isFalse);
      expect(
        await File(
                '${tempDir1.path}/$kWorkoutsFileName.recovery-pending.json')
            .exists(),
        isFalse,
      );
    },
  );

  test(
    'restore при pending: performRestoreLocked с hasPendingRecovery '
    'из store даёт pendingRecoveryExists, auto-backup не создан',
    () async {
      DataManager.directoryProvider = () async => tempDir1;
      await File('${tempDir1.path}/$kWorkoutsFileName')
          .writeAsString('not json');
      // D4: raw main при pending подтверждён same-base recovery-артефактом
      // с теми же байтами.
      await File(
              '${tempDir1.path}/workouts.corrupt-2026-01-01T10-00-00.json')
          .writeAsString('not json');
      await File(
              '${tempDir1.path}/$kWorkoutsFileName.recovery-pending.json')
          .writeAsString('[{"id":1}]');
      final store = await AppDataStore.createForTesting();
      expect(store.hasAnyPendingRecovery, isTrue);

      // Валидный backup — restore не должен начаться.
      final zipBytes =
          await BackupManager.buildZipBytesForTesting(tempDir1);
      final zipFile = File('${tempDir1.path}/restore.zip');
      await zipFile.writeAsBytes(zipBytes!);

      final errors = <String>[];
      final outcome = await restoreLocked(
        store: store,
        zipPath: zipFile.path,
        archiveName: 'restore.zip',
        showInfo: (_) {},
        showWarning: (_) {},
        showError: errors.add,
      );

      expect(outcome, RestoreOutcome.pendingRecoveryExists);
      expect(errors, hasLength(1));
      expect(errors.first, contains('pending'));
      expect(
        tempDir1.listSync().whereType<File>()
            .any((f) => f.path.contains('backup_pre_restore_')),
        isFalse,
        reason: 'auto-backup не создаётся при pendingRecoveryExists',
      );
    },
  );

  // ==================== UTF-8/legacy backup/restore ====================

  const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

  File inDir(Directory dir, String name) => File('${dir.path}/$name');

  Future<void> writeBad(Directory dir, String name) =>
      inDir(dir, name).writeAsBytes(badBytes);

  List<File> corruptsIn(Directory dir, String base) => dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path
          .split(RegExp(r'[\\/]'))
          .last
          .startsWith('$base.corrupt-'))
      .toList();

  List<File> backupsIn(Directory dir, String prefix) => dir
      .listSync()
      .whereType<File>()
      .where((f) => f.path
          .split(RegExp(r'[\\/]'))
          .last
          .startsWith(prefix))
      .toList();

  List<int>? zipEntry(List<int> zipBytes, String name) {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    for (final f in archive.files) {
      if (f.isFile && f.name == name) return f.content as List<int>;
    }
    return null;
  }

  String baseNameOf(File f) => f.path.split(RegExp(r'[\\/]')).last;

  test('UTF-8 workouts: backup хранит bad main в слоте; restore '
      'возвращает активный карантин', () async {
    DataManager.directoryProvider = () async => tempDir1;
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    final seed = await AppDataStore.createForTesting();
    await seed.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-11-04',
      exerciseId: seed.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
    ));
    await writeBad(tempDir1, kWorkoutsFileName);

    final store = await AppDataStore.createForTesting();
    expect(store.workouts, isEmpty);
    expect(store.hasAnyUnresolvedQuarantine, isTrue);
    expect(corruptsIn(tempDir1, 'workouts'), hasLength(1));

    final zipBytes = await BackupManager.buildZipBytesForTesting(tempDir1);
    expect(zipBytes, isNotNull);
    // Слот = raw main (не []), копия тоже присутствует артефактом.
    expect(zipEntry(zipBytes!, kWorkoutsFileName), badBytes);
    final copyName = baseNameOf(corruptsIn(tempDir1, 'workouts').single);
    expect(zipEntry(zipBytes, copyName), badBytes);

    final zipFile = inDir(tempDir1, 'restore_from_utf8.zip');
    await zipFile.writeAsBytes(zipBytes);

    final infos = <String>[];
    final errors = <String>[];
    final outcome = await restoreLocked(
      store: store,
      zipPath: zipFile.path,
      archiveName: 'restore_from_utf8.zip',
      showInfo: infos.add,
      showWarning: (_) {},
      showError: errors.add,
    );
    expect(outcome, RestoreOutcome.success, reason: 'errors=$errors');
    expect(store.workouts, isEmpty);
    final info =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(info.wasQuarantined, isTrue);
    expect(info.mainQuarantined, isTrue);
    expect(
      await inDir(tempDir1, kWorkoutsFileName).readAsBytes(),
      badBytes,
    );
    expect(corruptsIn(tempDir1, 'workouts'), hasLength(1));
    // Pre-restore auto-backup содержит битые байты main в слоте.
    final preRestore = backupsIn(tempDir1, 'backup_pre_restore_');
    expect(preRestore, hasLength(1));
    expect(
      zipEntry(await preRestore.single.readAsBytes(), kWorkoutsFileName),
      badBytes,
    );
  });

  test('pending + bad main + copy fail (temp-блокер): backup отказывает; '
      'после снятия блокера init создаёт копию и backup успешен', () async {
    DataManager.directoryProvider = () async => tempDir1;
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    final seed = await AppDataStore.createForTesting();
    await seed.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-11-04',
      exerciseId: seed.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
    ));
    final pendingBytes =
        await inDir(tempDir1, kWorkoutsFileName).readAsBytes();
    await inDir(tempDir1, '$kWorkoutsFileName.recovery-pending.json')
        .writeAsBytes(pendingBytes);
    await writeBad(tempDir1, kWorkoutsFileName);

    final now = DateTime.now();
    final blockers = <Directory>[];
    for (var i = -2; i <= 30; i++) {
      final ts = formatTimestamp(now.add(Duration(seconds: i)));
      final dir = Directory(
        '${tempDir1.path}/workouts.corrupt-$ts.json.tmp',
      );
      await dir.create(recursive: true);
      blockers.add(dir);
    }

    try {
      final store = await AppDataStore.createForTesting();
      expect(store.workouts, hasLength(1));
      expect(store.hasAnyPendingRecovery, isTrue);
      expect(corruptsIn(tempDir1, 'workouts'), isEmpty);
      final info =
          store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
      expect(info.mainQuarantined, isTrue);

      var shareCalled = false;
      final originalShare = BackupManager.shareProvider;
      BackupManager.shareProvider = (params) async {
        shareCalled = true;
        return ShareResult('', ShareResultStatus.success);
      };
      try {
        final result = await BackupManager.backup();
        expect(result, isNotNull);
        expect(result, contains('Ошибка при создании резервной копии'));
        expect(shareCalled, isFalse);
      } finally {
        BackupManager.shareProvider = originalShare;
      }
      expect(backupsIn(tempDir1, 'drblackfit_backup_'), isEmpty);
      await expectLater(
        BackupManager.buildZipBytesForTesting(tempDir1),
        throwsA(isA<StateError>()),
      );
    } finally {
      for (final b in blockers) {
        if (await b.exists()) await b.delete(recursive: true);
      }
    }

    final store2 = await AppDataStore.createForTesting();
    expect(store2.workouts, hasLength(1));
    expect(corruptsIn(tempDir1, 'workouts'), hasLength(1));
    final zipBytes = await BackupManager.buildZipBytesForTesting(tempDir1);
    expect(zipBytes, isNotNull);
    expect(zipEntry(zipBytes!, kWorkoutsFileName), pendingBytes);
    expect(
      zipEntry(
        zipBytes,
        baseNameOf(corruptsIn(tempDir1, 'workouts').single),
      ),
      badBytes,
    );
  });

  test('pending + bad main + существующая копия: backup успешен, restore '
      'отказывает pendingRecoveryExists до auto-backup', () async {
    DataManager.directoryProvider = () async => tempDir1;
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    final seed = await AppDataStore.createForTesting();
    await seed.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-11-04',
      exerciseId: seed.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
    ));
    final pendingBytes =
        await inDir(tempDir1, kWorkoutsFileName).readAsBytes();
    await inDir(tempDir1, '$kWorkoutsFileName.recovery-pending.json')
        .writeAsBytes(pendingBytes);
    await writeBad(tempDir1, kWorkoutsFileName);

    final store = await AppDataStore.createForTesting();
    expect(corruptsIn(tempDir1, 'workouts'), hasLength(1));
    expect(
      store.corruptionCache!
          .firstWhere((i) => i.base == 'workouts')
          .mainQuarantined,
      isTrue,
    );

    final zipBytes = await BackupManager.buildZipBytesForTesting(tempDir1);
    expect(zipBytes, isNotNull);
    expect(zipEntry(zipBytes!, kWorkoutsFileName), pendingBytes);
    expect(
      zipEntry(
        zipBytes,
        baseNameOf(corruptsIn(tempDir1, 'workouts').single),
      ),
      badBytes,
    );

    final zipFile = inDir(tempDir1, 'restore_pending.zip');
    await zipFile.writeAsBytes(zipBytes);
    final before = backupsIn(tempDir1, 'backup_pre_restore_').length;
    final errors = <String>[];
    final outcome = await restoreLocked(
      store: store,
      zipPath: zipFile.path,
      archiveName: 'restore_pending.zip',
      showInfo: (_) {},
      showWarning: (_) {},
      showError: errors.add,
    );
    expect(outcome, RestoreOutcome.pendingRecoveryExists);
    expect(backupsIn(tempDir1, 'backup_pre_restore_').length, before);
  });

  test('legacy main нет + valid pending + .corrupt-*: backup содержит '
      'pending и выбранную копию (в т.ч. повторно)', () async {
    DataManager.directoryProvider = () async => tempDir1;
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    final seed = await AppDataStore.createForTesting();
    await seed.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-11-04',
      exerciseId: seed.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      comment: 'old-copy',
    ));
    final oldBytes =
        await inDir(tempDir1, kWorkoutsFileName).readAsBytes();
    await inDir(tempDir1, kWorkoutsFileName).delete();
    final copyName = 'workouts.corrupt-2026-01-01T10-00-00.json';
    await inDir(tempDir1, copyName).writeAsBytes(oldBytes);
    final pendingBytes = utf8Encode(
      '[{"id":7,"profileId":1,"date":"2026-11-05","exerciseId":1,'
      '"sets":3,"reps":10,"weight":50.0,"calories":0.0,"isExtra":false,'
      '"isExec":false,"order":1,"targetWeight":0.0,"intensity":0,'
      '"duration":0,"comment":"pending"}]',
    );
    await inDir(tempDir1, '$kWorkoutsFileName.recovery-pending.json')
        .writeAsBytes(pendingBytes);

    final store = await AppDataStore.createForTesting();
    expect(store.workouts, hasLength(1));
    expect(store.workouts.single.comment, 'pending');
    final info =
        store.corruptionCache!.firstWhere((i) => i.base == 'workouts');
    expect(info.hasPending, isTrue);
    expect(info.mainQuarantined, isTrue);
    expect(info.wasQuarantined, isTrue);
    expect(corruptsIn(tempDir1, 'workouts'), hasLength(1));

    var zipBytes = await BackupManager.buildZipBytesForTesting(tempDir1);
    expect(zipBytes, isNotNull);
    expect(zipEntry(zipBytes!, kWorkoutsFileName), pendingBytes);
    expect(zipEntry(zipBytes, copyName), oldBytes);

    // Повторный backup не теряет выбранную копию.
    zipBytes = await BackupManager.buildZipBytesForTesting(tempDir1);
    expect(zipBytes, isNotNull);
    expect(zipEntry(zipBytes!, copyName), oldBytes);
  });

  test('D4: createAutoBackupForTesting/createPreImportBackupForTesting на '
      'pending+битом main без подтверждающей копии → null, файлы не созданы',
      () async {
    await writeBad(tempDir2, kWorkoutsFileName);
    await inDir(tempDir2, '$kWorkoutsFileName.recovery-pending.json')
        .writeAsString('[{"id":1}]');

    expect(await BackupManager.createAutoBackupForTesting(tempDir2), isNull);
    expect(backupsIn(tempDir2, 'backup_pre_restore_'), isEmpty);
    expect(
      await BackupManager.createPreImportBackupForTesting(tempDir2),
      isNull,
    );
    expect(backupsIn(tempDir2, 'backup_pre_import_'), isEmpty);
  });

  test('D4: бюджет артефактов (pending+bad main / legacy+pending) → '
      'auto-backup null, buildZipBytes throws', () async {
    // pending + bad main + копия 2 МБ + наполнитель 7 МБ.
    await writeBad(tempDir2, kWorkoutsFileName);
    await inDir(tempDir2, '$kWorkoutsFileName.recovery-pending.json')
        .writeAsString('[{"id":1}]');
    await inDir(tempDir2, 'workouts.corrupt-2026-01-01T10-00-00.json')
        .writeAsBytes(List<int>.filled(2 * 1024 * 1024, 1));
    await inDir(tempDir2, '0000.pre-skip-save-2026-01-01T10-00-00.json')
        .writeAsBytes(List<int>.filled(7 * 1024 * 1024, 2));
    await expectLater(
      BackupManager.buildZipBytesForTesting(tempDir2),
      throwsA(isA<StateError>()),
    );
    expect(await BackupManager.createAutoBackupForTesting(tempDir2), isNull);
    expect(backupsIn(tempDir2, 'backup_pre_restore_'), isEmpty);

    // legacy: main отсутствует + valid pending + выбранная копия 2 МБ +
    // наполнитель.
    for (final f in tempDir2.listSync().whereType<File>()) {
      await f.delete();
    }
    await inDir(tempDir2, '$kWorkoutsFileName.recovery-pending.json')
        .writeAsString('[{"id":1}]');
    await inDir(tempDir2, 'workouts.corrupt-2026-01-01T10-00-00.json')
        .writeAsBytes(List<int>.filled(2 * 1024 * 1024, 1));
    await inDir(tempDir2, '0000.pre-skip-save-2026-01-01T10-00-00.json')
        .writeAsBytes(List<int>.filled(7 * 1024 * 1024, 2));
    await expectLater(
      BackupManager.buildZipBytesForTesting(tempDir2),
      throwsA(isA<StateError>()),
    );
    expect(await BackupManager.createAutoBackupForTesting(tempDir2), isNull);
    expect(backupsIn(tempDir2, 'backup_pre_restore_'), isEmpty);
  });

  test('legacy без pending: auto-backup содержит байты копии в слоте; '
      'restore не теряет данные', () async {
    DataManager.directoryProvider = () async => tempDir1;
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    final seed = await AppDataStore.createForTesting();
    await seed.addWorkout(WorkoutEntry(
      id: 0,
      date: '2026-11-04',
      exerciseId: seed.exercises.first.id,
      sets: 3,
      reps: 10,
      weight: 50.0,
      comment: 'legacy',
    ));
    final oldBytes =
        await inDir(tempDir1, kWorkoutsFileName).readAsBytes();
    await inDir(tempDir1, kWorkoutsFileName).delete();
    await inDir(tempDir1, 'workouts.corrupt-2026-01-01T10-00-00.json')
        .writeAsBytes(oldBytes);

    final store = await AppDataStore.createForTesting();
    expect(store.workouts, isEmpty);
    expect(store.hasAnyUnresolvedQuarantine, isTrue);

    final auto = await BackupManager.createAutoBackupForTesting(tempDir1);
    expect(auto, isNotNull);
    final autoBytes = await auto!.readAsBytes();
    expect(zipEntry(autoBytes, kWorkoutsFileName), oldBytes);

    final outcome = await restoreLocked(
      store: store,
      zipPath: auto.path,
      archiveName: 'auto.zip',
      showInfo: (_) {},
      showWarning: (_) {},
      showError: (e) => fail('restore error: $e'),
    );
    expect(outcome, RestoreOutcome.success);
    expect(store.workouts, hasLength(1));
    expect(store.workouts.single.comment, 'legacy');
    expect(corruptsIn(tempDir1, 'workouts'), hasLength(1));
  });

  test('restore не удаляет старые .corrupt-*; неактивная reference-копия '
      'архивируется в .resolved-* и кэш очищается', () async {
    DataManager.directoryProvider = () async => tempDir1;
    BackupManager.appDocDirProvider = () async => tempDir1;
    BackupManager.tempDirProvider = () async => tempDir1;
    await AppDataStore.createForTesting();
    final copy = File(
      '${tempDir1.path}/profiles.corrupt-2026-01-01T10-00-00.json',
    );
    await copy.writeAsString('OLD');
    final store = await AppDataStore.createForTesting();
    final beforeInfo =
        store.corruptionCache!.firstWhere((i) => i.base == 'profiles');
    expect(beforeInfo.wasQuarantined, isFalse);
    expect(beforeInfo.mainQuarantined, isFalse);

    final archive = Archive();
    final files = <String, String>{
      kWorkoutsFileName: '[]',
      kExercisesFileName: '[]',
      kCategoriesFileName: '[]',
      kSettingsFileName: '[]',
      kTrainingDayFileName: '[]',
      kMeasurementCategoriesFileName: '[]',
      kMeasurementsFileName: '[]',
      kDayCategoriesFileName: '[]',
      kProfilesFileName: '[]',
      kAppStateFileName:
          '[{"id":1,"currentProfileId":1,'
              '"schemaVersion":${AppState.currentSchemaVersion}}]',
    };
    for (final e in files.entries) {
      final bytes = utf8Encode(e.value);
      archive.addFile(ArchiveFile(e.key, bytes.length, bytes));
    }
    final zipFile = inDir(tempDir1, 'valid_restore.zip');
    await zipFile.writeAsBytes(ZipEncoder().encode(archive));

    final outcome = await restoreLocked(
      store: store,
      zipPath: zipFile.path,
      archiveName: 'valid_restore.zip',
      showInfo: (_) {},
      showWarning: (_) {},
      showError: (e) => fail('restore error: $e'),
    );
    expect(outcome, RestoreOutcome.success);
    // Старая копия не удалена автоматически.
    expect(await copy.exists(), isTrue);
    final info =
        store.corruptionCache!.firstWhere((i) => i.base == 'profiles');
    expect(info.wasQuarantined, isFalse);
    expect(info.mainQuarantined, isFalse);
    expect(info.corruptFiles, hasLength(1));

    // Неактивная reference-копия архивируется (не удаляется).
    await store.deleteCorruptFile('profiles', info.corruptFiles.single.file);
    await store.refreshCorruptionInfo();
    expect(await copy.exists(), isFalse);
    expect(store.corruptionCache!.any((i) => i.base == 'profiles'), isFalse);
    expect(
      tempDir1.listSync().whereType<File>().where(
            (f) => f.path
                .split(RegExp(r'[\\/]'))
                .last
                .startsWith('profiles.resolved-'),
          ),
      hasLength(1),
    );
  });
}

/// Снимок store. Списки — как наборы `toMap()`, чтобы сравнение не
/// зависело от порядка записей в файлах. `settings` — сам объект,
/// чтобы проверять property-поля; для побайтового сравнения
/// используйте `.toMap()`.
class _Snapshot {
  final List<Map<String, dynamic>> profiles;
  final List<Map<String, dynamic>> workouts;
  final List<Map<String, dynamic>> measurements;
  final List<Map<String, dynamic>> trainingDays;
  final SettingsEntry? settings;

  _Snapshot({
    required this.profiles,
    required this.workouts,
    required this.measurements,
    required this.trainingDays,
    required this.settings,
  });
}

/// Снимок **активного профиля** store. Внимание: `store.workouts`
/// и т.п. — геттеры, отфильтрованные по `currentProfileId`. Для
/// мультипрофильного теста это надо учитывать (см. комментарий в
/// теле теста); здесь мы сидируем только активный профиль.
_Snapshot _snapshot(AppDataStore store) {
  return _Snapshot(
    profiles: store.profiles.map((p) => p.toMap()).toList(),
    workouts: store.workouts.map((w) => w.toMap()).toList(),
    measurements: store.measurements.map((m) => m.toMap()).toList(),
    trainingDays: store.trainingDays.map((d) => d.toMap()).toList(),
    settings: store.settings,
  );
}

const String _workoutsFile = 'workouts.json';

List<int> utf8Encode(String s) => const Utf8Encoder().convert(s);