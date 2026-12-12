import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:share_plus/share_plus.dart';
import 'dart:convert';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';
import 'package:drblackfit/constants.dart';

/// Интеграционный round-trip: реальные данные → реальный ZIP →
/// реальная распаковка → реальный `reloadAll()`.
///
/// До этого файла каждая из половин тестировалась изолированно:
/// `backup_manager_test.dart` — на `performRestoreCore` с моками и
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
///  4. `performRestoreCore` с `reload: store2.reloadAll`.
///  5. Проверяем: outcome == success, auto-backup создан, store2
///     содержит **те же** данные, что store1, побайтово по `toMap()`.
void main() {
  late Directory tempDir1;
  late Directory tempDir2;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    DataManager.persistChanges = true;
    DataManager.saveDataCallCount = 0;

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

    final outcome = await BackupManager.performRestoreCore(
      zipPath: zipFile.path,
      archiveName: 'round_trip.zip',
      reload: store2.reloadAll,
      confirm: () async => true,
      hadData: true,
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

      final outcome = await BackupManager.performRestoreCore(
        zipPath: evilZip.path,
        archiveName: 'evil.zip',
        reload: store1.reloadAll,
        confirm: () async => true,
        hadData: true,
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
    'restore при pending: performRestoreCore с hasPendingRecovery '
    'из store даёт pendingRecoveryExists, auto-backup не создан',
    () async {
      DataManager.directoryProvider = () async => tempDir1;
      await File('${tempDir1.path}/$kWorkoutsFileName')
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
      final outcome = await BackupManager.performRestoreCore(
        zipPath: zipFile.path,
        archiveName: 'restore.zip',
        reload: store.reloadAll,
        confirm: () async => true,
        hadData: true,
        hasPendingRecovery: store.hasAnyPendingRecovery,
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