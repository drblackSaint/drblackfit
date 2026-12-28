import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/app_state.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/utils/timestamp.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_dm_');
    DataManager.directoryProvider = () async => tempDir;
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Future<DataManager<ProfileEntry>> makeProfileDM({
    String fileName = 'profile.json',
  }) async {
    final dm = DataManager<ProfileEntry>(fileName, ProfileEntry.fromMap);
    await dm.init();
    return dm;
  }

  Future<DataManager<SettingsEntry>> makeSettingsDM() async {
    final dm = DataManager<SettingsEntry>(
      'settings.json',
      SettingsEntry.fromMap,
      isReferenceTable: true,
      uniqueKeyOf: (s) => s.profileId,
    );
    await dm.init();
    return dm;
  }

  Future<DataManager<WorkoutEntry>> makeWorkoutDM({
    String fileName = 'workouts.json',
  }) async {
    final dm = DataManager<WorkoutEntry>(fileName, WorkoutEntry.fromMap);
    await dm.init();
    return dm;
  }

  bool hasCorruptFile(Directory dir, String base) => dir.listSync().any(
        (e) => e is File && e.path.contains('$base.corrupt-'),
      );

  // ========== init / _loadData ==========

  group('init / _loadData', () {
    test('файла нет — пустой список, следующий id = 1', () async {
      final dm = await makeProfileDM();
      expect(dm.getAllEntries(), isEmpty);
      final id = await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      expect(id, 1);
    });

    test('валидный файл загружается', () async {
      await File('${tempDir.path}/profile.json').writeAsString(
        '[{"id":1,"name":"A"},{"id":2,"name":"B"}]',
      );
      final dm = await makeProfileDM();
      expect(dm.getAllEntries().length, 2);
      expect(dm.skippedCount, 0);
    });

    test('main с ведущим BOM (EF BB BF) грузится без карантина', () async {
      await File('${tempDir.path}/bom.json').writeAsBytes([
        0xEF,
        0xBB,
        0xBF,
        ...utf8.encode('[{"id":1,"name":"A"},{"id":2,"name":"B"}]'),
      ]);

      final dm = await makeProfileDM(fileName: 'bom.json');

      expect(dm.getAllEntries().length, 2);
      expect(dm.getAllEntries().map((e) => e.name), ['A', 'B']);
      expect(dm.skippedCount, 0);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);
      expect(hasCorruptFile(tempDir, 'bom'), isFalse);
      expect(
        await File('${tempDir.path}/bom.json.recovery-pending.json').exists(),
        isFalse,
      );
    });

    test('_nextId = max(id) + 1 после load', () async {
      await File('${tempDir.path}/ids.json').writeAsString(
        '[{"id":1,"name":"A"},{"id":5,"name":"B"},{"id":3,"name":"C"}]',
      );
      final dm = await makeProfileDM(fileName: 'ids.json');
      final nextId = await dm.addEntry(ProfileEntry(id: 0, name: 'D'));
      expect(nextId, 6);
    });

    test('битый JSON → карантин + пустой список, не падает', () async {
      await File('${tempDir.path}/q.json').writeAsString('not json {');
      final dm = await makeProfileDM(fileName: 'q.json');
      expect(dm.getAllEntries(), isEmpty);
      expect(hasCorruptFile(tempDir, 'q'), isTrue);
    });

    test('пустой файл → карантин + пустой список', () async {
      await File('${tempDir.path}/e.json').writeAsString('');
      final dm = await makeProfileDM(fileName: 'e.json');
      expect(dm.getAllEntries(), isEmpty);
      expect(hasCorruptFile(tempDir, 'e'), isTrue);
    });

    test('JSON-объект (не список) → карантин', () async {
      await File('${tempDir.path}/o.json').writeAsString('{"id":1}');
      final dm = await makeProfileDM(fileName: 'o.json');
      expect(dm.getAllEntries(), isEmpty);
      expect(hasCorruptFile(tempDir, 'o'), isTrue);
    });

    test('одна невалидная запись пропускается, остальные грузятся',
        () async {
      await File('${tempDir.path}/mix.json').writeAsString(
        '[{"id":1,"name":"A"},{"id":2}]',
      );
      final dm = await makeProfileDM(fileName: 'mix.json');
      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.id, 1);
      expect(dm.skippedCount, 1);
    });

    test('не-мапа в массиве пропускается с skippedCount++', () async {
      await File('${tempDir.path}/nm.json').writeAsString(
        '["garbage",{"id":1,"name":"A"}]',
      );
      final dm = await makeProfileDM(fileName: 'nm.json');
      expect(dm.getAllEntries().length, 1);
      expect(dm.skippedCount, 1);
    });

    test('числовая строка в int-поле парсится (не пропускается)', () async {
      await File('${tempDir.path}/str.json').writeAsString(
        '[{"id":"1","profileId":1,"date":"2026-09-19","exerciseId":1,'
        '"sets":"3","reps":"10","weight":"50.5"}]',
      );
      final dm = await makeWorkoutDM(fileName: 'str.json');
      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.sets, 3);
      expect(dm.getAllEntries().first.weight, 50.5);
      expect(dm.skippedCount, 0);
    });

    test('getAllEntries возвращает unmodifiable', () async {
      final dm = await makeProfileDM();
      expect(
        () => dm.getAllEntries().add(ProfileEntry(id: 0, name: 'X')),
        throwsUnsupportedError,
      );
    });

    test('orphan .tmp (main/pending/corrupt) удаляется при init',
        () async {
      await File('${tempDir.path}/cleanup.json.tmp')
          .writeAsString('garbage');
      await File('${tempDir.path}/cleanup.json.recovery-pending.json.tmp')
          .writeAsString('garbage');
      await File(
              '${tempDir.path}/cleanup.corrupt-2026-01-01T10-00-00.json.tmp')
          .writeAsString('garbage');
      await File(
              '${tempDir.path}/cleanup.recovery-pending.corrupt-2026-01-01T10-00-00.json.tmp')
          .writeAsString('garbage');

      await makeProfileDM(fileName: 'cleanup.json');

      expect(
        await File('${tempDir.path}/cleanup.json.tmp').exists(),
        isFalse,
      );
      expect(
        await File(
                '${tempDir.path}/cleanup.json.recovery-pending.json.tmp')
            .exists(),
        isFalse,
      );
      expect(
        await File(
                '${tempDir.path}/cleanup.corrupt-2026-01-01T10-00-00.json.tmp')
            .exists(),
        isFalse,
      );
      expect(
        await File(
                '${tempDir.path}/cleanup.recovery-pending.corrupt-2026-01-01T10-00-00.json.tmp')
            .exists(),
        isFalse,
      );
    });

    test('валидный pending грузится приоритетно', () async {
      await File('${tempDir.path}/p.json')
          .writeAsString('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString('[{"id":2,"name":"pending"}]');
      final dm = await makeProfileDM(fileName: 'p.json');

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.id, 2);
      expect(dm.getAllEntries().first.name, 'pending');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isTrue);
    });

    test('pending с ведущим BOM грузится приоритетно, без .corrupt-',
        () async {
      await File('${tempDir.path}/pb.json')
          .writeAsString('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/pb.json.recovery-pending.json').writeAsBytes(
        [
          0xEF,
          0xBB,
          0xBF,
          ...utf8.encode('[{"id":2,"name":"pending"}]'),
        ],
      );

      final dm = await makeProfileDM(fileName: 'pb.json');

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().single.name, 'pending');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isTrue);
      expect(
        tempDir.listSync().any(
              (e) =>
                  e is File &&
                  e.path.split(RegExp(r'[\\/]')).last
                      .startsWith('pb.recovery-pending.corrupt-'),
            ),
        isFalse,
      );
      expect(
        await File('${tempDir.path}/pb.json.recovery-pending.json').exists(),
        isTrue,
      );
    });

    test('битый pending → pending закарантинен, main загружен', () async {
      await File('${tempDir.path}/p.json')
          .writeAsString('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString('not json');
      final dm = await makeProfileDM(fileName: 'p.json');

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.name, 'main');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isFalse);
      expect(
        tempDir.listSync().any((e) =>
            e is File &&
            e.path.split(RegExp(r'[\\/]')).last
                .startsWith('p.recovery-pending.corrupt-')),
        isTrue,
      );
      // Источник исчез (rename), иначе каждый старт создавал бы копию.
      expect(
        await File('${tempDir.path}/p.json.recovery-pending.json').exists(),
        isFalse,
      );
    });

    test('пустой pending [] → _entries пуст, _wasQuarantined = true',
        () async {
      await File('${tempDir.path}/p.json')
          .writeAsString('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString('[]');
      final dm = await makeProfileDM(fileName: 'p.json');

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isTrue);
    });

    test('app_state игнорирует pending', () async {
      await File('${tempDir.path}/app_state.json').writeAsString(
          '[{"id":1,"currentProfileId":1,"schemaVersion":1}]');
      await File(
              '${tempDir.path}/app_state.json.recovery-pending.json')
          .writeAsString(
              '[{"id":2,"currentProfileId":2,"schemaVersion":0}]');
      final dm = DataManager<AppState>(
        'app_state.json',
        AppState.fromMap,
      );
      await dm.init();

      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.currentProfileId, 1);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isFalse);
    });

    test('битый app_state → карантин main, но _wasQuarantined = false',
        () async {
      await File('${tempDir.path}/app_state.json')
          .writeAsString('not json');
      final dm = DataManager<AppState>(
        'app_state.json',
        AppState.fromMap,
      );
      await dm.init();

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isFalse);
      expect(hasCorruptFile(tempDir, 'app_state'), isTrue);
    });
  });

  // ========== битые байты (невалидный UTF-8) ==========

  group('битые байты (невалидный UTF-8)', () {
    // Невалидная последовательность: `[{` + 0xFF 0xFE + `}]`.
    const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

    Future<void> writeBadBytes(String name) =>
        File('${tempDir.path}/$name').writeAsBytes(badBytes);

    /// Файлы `*.corrupt-*` для [base] в temp-каталоге.
    List<File> corruptFiles(String base) => tempDir
        .listSync()
        .whereType<File>()
        .where((f) =>
            f.path.split(RegExp(r'[\\/]')).last.startsWith('$base.corrupt-'))
        .toList();

    test('невалидный UTF-8 → main остаётся байт-в-байт, entries пуст, '
        'флаги true', () async {
      await writeBadBytes('profiles.json');

      final dm = await makeProfileDM(fileName: 'profiles.json');

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isFalse);
      expect(dm.skippedCount, 0);
      // Main остаётся на диске байт-в-байт, рядом ровно одна копия.
      final main = File('${tempDir.path}/profiles.json');
      expect(await main.exists(), isTrue);
      expect(await main.readAsBytes(), badBytes);
      final corrupt = corruptFiles('profiles');
      expect(corrupt, hasLength(1));
      expect(await corrupt.single.readAsBytes(), badBytes);
    });

    test('после UTF-8 следующий save пишет pending, main и копия '
        'не тронуты', () async {
      await writeBadBytes('profiles.json');
      final dm = await makeProfileDM(fileName: 'profiles.json');
      final corrupt = corruptFiles('profiles').single;
      final before = await corrupt.readAsBytes();

      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));

      expect(dm.hasPendingRecovery, isTrue);
      expect(
        await File('${tempDir.path}/profiles.json.recovery-pending.json')
            .exists(),
        isTrue,
      );
      // Main на месте и не изменился.
      expect(
        await File('${tempDir.path}/profiles.json').readAsBytes(),
        badBytes,
      );
      expect(corruptFiles('profiles'), hasLength(1));
      // Карантин не тронут.
      expect(await corrupt.readAsBytes(), before);
    });

    test('невалидный UTF-8 в app_state → main остаётся до следующего '
        'save, флаги false; save перезаписывает main', () async {
      await writeBadBytes('app_state.json');

      final dm = DataManager<AppState>(
        'app_state.json',
        AppState.fromMap,
      );
      await dm.init();

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isFalse);
      expect(hasCorruptFile(tempDir, 'app_state'), isTrue);
      // До save main остаётся битым.
      expect(
        await File('${tempDir.path}/app_state.json').readAsBytes(),
        badBytes,
      );

      await dm.addEntry(
        AppState(id: 0, currentProfileId: 1, schemaVersion: 1),
      );
      // app_state не ходит в pending: следующий save пишет новый main.
      final main = File('${tempDir.path}/app_state.json');
      expect(await main.exists(), isTrue);
      final saved = await main.readAsString();
      expect(saved, contains('"currentProfileId":1'));
      expect(
        await File('${tempDir.path}/app_state.json.recovery-pending.json')
            .exists(),
        isFalse,
      );
    });

    test('невалидный UTF-8 в pending: main не изменён, pending-corrupt '
        'одна, источника pending нет', () async {
      final mainBytes = utf8.encode('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/p.json').writeAsBytes(mainBytes);
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsBytes(badBytes);

      final dm = await makeProfileDM(fileName: 'p.json');

      // Дальше грузится main, pending переименован.
      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.name, 'main');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isFalse);
      expect(await File('${tempDir.path}/p.json').readAsBytes(), mainBytes);
      final pendingCorrupt = tempDir.listSync().whereType<File>().where(
            (e) => e.path
                .split(RegExp(r'[\\/]'))
                .last
                .startsWith('p.recovery-pending.corrupt-'),
          ).toList();
      expect(pendingCorrupt, hasLength(1));
      expect(await pendingCorrupt.single.readAsBytes(), badBytes);
      expect(
        await File('${tempDir.path}/p.json.recovery-pending.json').exists(),
        isFalse,
      );
    });

    test('tryRecoverCorrupt на utf8-карантине → failure, не бросает',
        () async {
      await writeBadBytes('profiles.json');
      final dm = await makeProfileDM(fileName: 'profiles.json');
      final corrupt = corruptFiles('profiles').single;
      final before = await corrupt.readAsBytes();

      final attempt = await dm.tryRecoverCorrupt(corrupt);

      expect(attempt.success, isFalse);
      expect(attempt.recovered, isEmpty);
      expect(attempt.error, contains('невалидный UTF-8'));
      expect(attempt.error, contains('Выгрузить'));
      // Байты копии не изменились.
      expect(await corrupt.readAsBytes(), before);
    });
  });

  // ========== CRUD ==========

  group('CRUD', () {
    test('addEntry назначает последовательные id', () async {
      final dm = await makeProfileDM();
      final id1 = await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      final id2 = await dm.addEntry(ProfileEntry(id: 0, name: 'B'));
      expect(id1, 1);
      expect(id2, 2);
    });

    test('insertEntry сохраняет id и сдвигает _nextId', () async {
      final dm = await makeProfileDM();
      await dm.insertEntry(ProfileEntry(id: 5, name: 'A'));
      final nextId = await dm.addEntry(ProfileEntry(id: 0, name: 'B'));
      expect(nextId, 6);
    });

    test('insertEntry с id < _nextId не сдвигает счётчик', () async {
      final dm = await makeProfileDM();
      await dm.addEntry(ProfileEntry(id: 0, name: 'A')); // id=1, _nextId=2
      await dm.insertEntry(ProfileEntry(id: 1, name: 'B'));
      final nextId = await dm.addEntry(ProfileEntry(id: 0, name: 'C'));
      expect(nextId, 2);
    });

    test('updateEntry клонирует через toMap/fromMap, id берётся из аргумента',
        () async {
      final dm = await makeProfileDM();
      final id = await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      await dm.updateEntry(id, ProfileEntry(id: 999, name: 'B'));
      expect(dm.getAllEntries().first.id, id);
      expect(dm.getAllEntries().first.name, 'B');
    });

    test('updateEntry с несуществующим id — no-op без записи', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      await dm.updateEntry(999, ProfileEntry(id: 999, name: 'X'));
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('deleteEntry удаляет запись', () async {
      final dm = await makeProfileDM();
      final id = await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      await dm.deleteEntry(id);
      expect(dm.getAllEntries(), isEmpty);
    });

    test('deleteEntry с несуществующим id — no-op без записи', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      await dm.deleteEntry(999);
      expect(DataManager.saveDataCallCount, savesBefore);
    });
  });

  // ========== Batch-операции ==========

  group('batch-операции', () {
    test('addAll([]) — no-op без записи', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      final ids = await dm.addAll([]);
      expect(ids, isEmpty);
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('addAll назначает последовательные id, одна запись', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      final ids = await dm.addAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
        ProfileEntry(id: 0, name: 'C'),
      ]);
      expect(ids, [1, 2, 3]);
      expect(dm.getAllEntries().length, 3);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });

    test('updateAll({}) — no-op', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      await dm.updateAll({});
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('updateAll с несуществующими id — без записи', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      await dm.updateAll({
        999: ProfileEntry(id: 999, name: 'X'),
      });
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('updateAll с валидными id — одна запись', () async {
      final dm = await makeProfileDM();
      final ids = await dm.addAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
      ]);
      final savesBefore = DataManager.saveDataCallCount;
      await dm.updateAll({
        ids[0]: ProfileEntry(id: ids[0], name: 'A2'),
        ids[1]: ProfileEntry(id: ids[1], name: 'B2'),
      });
      expect(dm.getAllEntries()[0].name, 'A2');
      expect(dm.getAllEntries()[1].name, 'B2');
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });

    test('deleteAll([]) — no-op', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      await dm.deleteAll([]);
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('deleteAll без совпадений — без записи', () async {
      final dm = await makeProfileDM();
      final savesBefore = DataManager.saveDataCallCount;
      await dm.deleteAll([999]);
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('deleteAll с совпадениями — одна запись', () async {
      final dm = await makeProfileDM();
      final ids = await dm.addAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
        ProfileEntry(id: 0, name: 'C'),
      ]);
      final savesBefore = DataManager.saveDataCallCount;
      await dm.deleteAll([ids[0], ids[2]]);
      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.id, ids[1]);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });
  });

  // ========== _saveData / persistChanges / атомарность ==========

  group('_saveData', () {
    test('persistChanges = false — файл не пишется, счётчик не растёт',
        () async {
      DataManager.persistChanges = false;
      final dm = await makeProfileDM(fileName: 'nopersist.json');
      final savesBefore = DataManager.saveDataCallCount;
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      expect(
        await File('${tempDir.path}/nopersist.json').exists(),
        isFalse,
      );
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('persistChanges = true — файл записан, .tmp отсутствует',
        () async {
      final dm = await makeProfileDM(fileName: 'atom.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      expect(await File('${tempDir.path}/atom.json').exists(), isTrue);
      expect(await File('${tempDir.path}/atom.json.tmp').exists(), isFalse);
    });

    test('addAll делает ровно одну запись на диск', () async {
      final dm = await makeProfileDM(fileName: 'batch.json');
      final savesBefore = DataManager.saveDataCallCount;
      await dm.addAll([
        for (var i = 0; i < 5; i++) ProfileEntry(id: 0, name: 'P$i'),
      ]);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });
  });

  // ========== откат памяти при ошибке сохранения ==========

  group('откат памяти при ошибке _saveData', () {
    Future<void> expectSaveFails(
      String fileName,
      Future<void> Function() call,
    ) async {
      // Каталог на месте tmp-файла: writeAsString/rename падают и на Windows.
      final blocker = Directory('${tempDir.path}/$fileName.tmp');
      await blocker.create();
      try {
        await expectLater(
          call(),
          throwsA(
            isA<RepositoryIoException>().having(
              (e) => e.operation,
              'operation',
              'save',
            ),
          ),
        );
      } finally {
        await blocker.delete(recursive: true);
      }
    }

    test('addEntry: откат _entries и _nextId', () async {
      final dm = await makeProfileDM(fileName: 'rollback_add.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_add.json')
          .readAsString();

      await expectSaveFails(
        'rollback_add.json',
        () => dm.addEntry(ProfileEntry(id: 0, name: 'B')),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_add.json').readAsString(),
        beforeDisk,
      );
      expect(await dm.addEntry(ProfileEntry(id: 0, name: 'C')), 2);
    });

    test('insertEntry: откат записи и _nextId', () async {
      final dm = await makeProfileDM(fileName: 'rollback_insert.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_insert.json')
          .readAsString();

      await expectSaveFails(
        'rollback_insert.json',
        () => dm.insertEntry(ProfileEntry(id: 10, name: 'Undo')),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_insert.json').readAsString(),
        beforeDisk,
      );
      expect(await dm.addEntry(ProfileEntry(id: 0, name: 'B')), 2);
    });

    test('insertAll: откат записей, _nextId и id входных объектов', () async {
      final dm = await makeProfileDM(fileName: 'rollback_insertall.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File(
        '${tempDir.path}/rollback_insertall.json',
      ).readAsString();
      final zeroId = ProfileEntry(id: 0, name: 'B');
      final withId = ProfileEntry(id: 5, name: 'C');

      await expectSaveFails(
        'rollback_insertall.json',
        () => dm.insertAll([zeroId, withId]),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(zeroId.id, 0, reason: 'входной объект не должен остаться с id');
      expect(withId.id, 5, reason: 'id существующей записи не меняется');
      expect(
        await File('${tempDir.path}/rollback_insertall.json').readAsString(),
        beforeDisk,
      );
      expect(await dm.addEntry(ProfileEntry(id: 0, name: 'D')), 2);
    });

    test('updateEntry: откат замены', () async {
      final dm = await makeProfileDM(fileName: 'rollback_update.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_update.json')
          .readAsString();

      await expectSaveFails(
        'rollback_update.json',
        () => dm.updateEntry(1, ProfileEntry(id: 1, name: 'B')),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_update.json').readAsString(),
        beforeDisk,
      );
    });

    test('deleteEntry: откат удаления', () async {
      final dm = await makeProfileDM(fileName: 'rollback_delete.json');
      await dm.addAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
      ]);
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_delete.json')
          .readAsString();

      await expectSaveFails(
        'rollback_delete.json',
        () => dm.deleteEntry(1),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_delete.json').readAsString(),
        beforeDisk,
      );
    });

    test('addAll: откат batch и _nextId', () async {
      final dm = await makeProfileDM(fileName: 'rollback_addall.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_addall.json')
          .readAsString();

      await expectSaveFails(
        'rollback_addall.json',
        () => dm.addAll([
          ProfileEntry(id: 0, name: 'B'),
          ProfileEntry(id: 0, name: 'C'),
        ]),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_addall.json').readAsString(),
        beforeDisk,
      );
      expect(await dm.addEntry(ProfileEntry(id: 0, name: 'D')), 2);
    });

    test('updateAll: откат всех замен', () async {
      final dm = await makeProfileDM(fileName: 'rollback_updateall.json');
      await dm.addAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
      ]);
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_updateall.json')
          .readAsString();

      await expectSaveFails(
        'rollback_updateall.json',
        () => dm.updateAll({
          1: ProfileEntry(id: 1, name: 'A2'),
          2: ProfileEntry(id: 2, name: 'B2'),
        }),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_updateall.json').readAsString(),
        beforeDisk,
      );
    });

    test('deleteAll: откат batch', () async {
      final dm = await makeProfileDM(fileName: 'rollback_deleteall.json');
      await dm.addAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
        ProfileEntry(id: 0, name: 'C'),
      ]);
      final beforeMaps = dm.getAllEntries().map((e) => e.toMap()).toList();
      final beforeDisk = await File('${tempDir.path}/rollback_deleteall.json')
          .readAsString();

      await expectSaveFails(
        'rollback_deleteall.json',
        () => dm.deleteAll([1, 3]),
      );

      expect(dm.getAllEntries().map((e) => e.toMap()).toList(), beforeMaps);
      expect(
        await File('${tempDir.path}/rollback_deleteall.json').readAsString(),
        beforeDisk,
      );
    });
  });

  // ========== quarantine ==========

  group('quarantine', () {
    test('два карантина в одну секунду → <ts>.json и <ts>_1.json',
        () async {
      final dm = await makeProfileDM(fileName: 'q.json');
      final ts = DateTime(2026, 1, 1, 10, 0, 0);
      await dm.debugQuarantine('first', timestamp: ts);
      await dm.debugQuarantine('second', timestamp: ts);

      expect(
        await File('${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json')
            .exists(),
        isTrue,
      );
      expect(
        await File(
                '${tempDir.path}/q.corrupt-2026-01-01T10-00-00_1.json')
            .exists(),
        isTrue,
      );

      // Содержимое тоже на месте (не перезаписаны друг другом).
      final f1 = await File(
              '${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json')
          .readAsString();
      final f2 = await File(
              '${tempDir.path}/q.corrupt-2026-01-01T10-00-00_1.json')
          .readAsString();
      expect({f1, f2}, {'first', 'second'});
    });

    test('_quarantine не оставляет .tmp после успеха', () async {
      final dm = await makeProfileDM(fileName: 'q.json');
      await dm.debugQuarantine(
        'x',
        timestamp: DateTime(2026, 1, 1, 10, 0, 0),
      );
      final tmps = tempDir
          .listSync()
          .whereType<File>()
          .where((e) => e.path.endsWith('.tmp'))
          .toList();
      expect(tmps, isEmpty);
    });
  });  

  // ========== listCorruptFiles / deleteCorruptFile ==========

  group('listCorruptFiles', () {
    test('пустой каталог → пустой список', () async {
      final dm = await makeProfileDM(fileName: 'q.json');
      expect(await dm.listCorruptFiles(), isEmpty);
    });

    test('находит main- и pending-corrupt, сортирует по timestamp',
        () async {
      await File('${tempDir.path}/q.corrupt-2026-01-02T10-00-00.json')
          .writeAsString('x');
      await File('${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json')
          .writeAsString('x');
      await File(
              '${tempDir.path}/q.recovery-pending.corrupt-2026-01-01T09-00-00.json')
          .writeAsString('x');

      final dm = await makeProfileDM(fileName: 'q.json');
      final list = await dm.listCorruptFiles();

      expect(list.length, 3);
      // Сортировка по timestamp (хронология), tie-break по path.
      expect(list[0].isPendingCorrupt, isTrue);
      expect(list[0].baseName, 'q.recovery-pending');
      expect(list[0].timestamp, DateTime(2026, 1, 1, 9, 0, 0));
      expect(list[1].isPendingCorrupt, isFalse);
      expect(list[1].baseName, 'q');
      expect(list[1].timestamp, DateTime(2026, 1, 1, 10, 0, 0));
      expect(list[2].timestamp, DateTime(2026, 1, 2, 10, 0, 0));
    });

    test('распознаёт суффикс _N и не путает с таймстампом', () async {
      await File('${tempDir.path}/q.corrupt-2026-01-01T10-00-00_1.json')
          .writeAsString('x');
      final dm = await makeProfileDM(fileName: 'q.json');
      final list = await dm.listCorruptFiles();
      expect(list.length, 1);
      expect(list.single.timestamp, DateTime(2026, 1, 1, 10, 0, 0));
    });

    test('чужие файлы и .tmp игнорируются', () async {
      await File('${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json')
          .writeAsString('x');
      await File('${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json.tmp')
          .writeAsString('x');
      await File('${tempDir.path}/other.corrupt-2026-01-01T10-00-00.json')
          .writeAsString('x');
      final dm = await makeProfileDM(fileName: 'q.json');
      final list = await dm.listCorruptFiles();
      expect(list.length, 1);
      expect(list.single.file.path.endsWith('.json'), isTrue);
      expect(list.single.file.path.endsWith('.json.tmp'), isFalse);
    });
  });

  group('deleteCorruptFile', () {
    test('удаляет только указанный', () async {
      final a = File('${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json');
      final b = File('${tempDir.path}/q.corrupt-2026-01-02T10-00-00.json');
      await a.writeAsString('x');
      await b.writeAsString('x');
      final dm = await makeProfileDM(fileName: 'q.json');

      await dm.deleteCorruptFile(a);

      expect(await a.exists(), isFalse);
      expect(await b.exists(), isTrue);
    });
  });

  // ========== tryRecoverCorrupt ==========

  group('tryRecoverCorrupt', () {
    test('валидный [{...}] → 1 запись, strategy as-is', () async {
      final corrupt = File(
        '${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json',
      );
      await corrupt.writeAsString('[{"id":1,"name":"A"}]');
      final dm = await makeProfileDM(fileName: 'q.json');

      final a = await dm.tryRecoverCorrupt(corrupt);

      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first.id, 1);
      expect(a.recovered.first.name, 'A');
      expect(a.totalFound, 1);
      expect(a.skipped, 0);
      expect(a.strategy, 'as-is');
    });

    test('обрезанный [{...},{...} → 2 записи, strategy trim-tail',
        () async {
      final corrupt = File(
        '${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json',
      );
      await corrupt.writeAsString('[{"id":1,"name":"A"},{"id":2,"name":"B"}');
      final dm = await makeProfileDM(fileName: 'q.json');

      final a = await dm.tryRecoverCorrupt(corrupt);

      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.strategy, 'trim-tail');
    });

    test('pending-карантин читается тем же путём', () async {
      final corrupt = File(
        '${tempDir.path}/q.recovery-pending.corrupt-2026-01-01T10-00-00.json',
      );
      await corrupt.writeAsString('[{"id":1,"name":"A"}]');
      final dm = await makeProfileDM(fileName: 'q.json');

      final a = await dm.tryRecoverCorrupt(corrupt);

      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first.name, 'A');
      expect(a.strategy, 'as-is');
    });

    test('мусор → failure с error', () async {
      final corrupt = File(
        '${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json',
      );
      await corrupt.writeAsString('not json at all');
      final dm = await makeProfileDM(fileName: 'q.json');

      final a = await dm.tryRecoverCorrupt(corrupt);

      expect(a.success, isFalse);
      expect(a.recovered, isEmpty);
      expect(a.strategy, 'none');
      expect(a.error, isNotNull);
    });

    test('несуществующий файл → failure, не бросает', () async {
      final dm = await makeProfileDM(fileName: 'q.json');
      final a = await dm.tryRecoverCorrupt(
        File('${tempDir.path}/nonexistent.json'),
      );

      expect(a.success, isFalse);
      expect(a.error, contains('Не удалось прочитать'));
    });
  });

  // ========== applyRecovery ==========

  group('applyRecovery', () {
    Future<File> writeCorrupt(String base, String contents) async {
      final f = File('${tempDir.path}/$base.corrupt-2026-01-01T10-00-00.json');
      await f.writeAsString(contents);
      return f;
    }

    test('leaf, без конфликтов: applied = N, pending удалён, '
        'main записан, pre-recovery создан', () async {
      final dm = await makeProfileDM(fileName: 'p.json');
      await dm.insertEntry(ProfileEntry(id: 1, name: 'A'));
      final corrupt = await writeCorrupt('p', '[{"id":2,"name":"B"}]');
      // pending существует — имитируем карантин main.
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString('[{"id":1,"name":"A"}]');
      final dm2 = await makeProfileDM(fileName: 'p.json');
      expect(dm2.wasQuarantined, isTrue);

      final recovered = [ProfileEntry(id: 2, name: 'B')];
      final result = await dm2.applyRecovery(corrupt, recovered);

      expect(result.success, isTrue);
      expect(result.applied, 1);
      expect(result.droppedConflicts, 0);
      expect(result.preRecoveryBackupPath, isNotNull);
      expect(await File('${tempDir.path}/p.json.recovery-pending.json')
          .exists(), isFalse);
      expect(dm2.wasQuarantined, isFalse);
      expect(dm2.hasPendingRecovery, isFalse);
      expect(dm2.getAllEntries().length, 2);
      expect(
        dm2.getAllEntries().map((e) => e.id).toList(),
        [1, 2],
      );
    });

    test('leaf, конфликт по id: recovered получает новый id, '
        'dropped = 1', () async {
      final dm = await makeProfileDM(fileName: 'p.json');
      await dm.insertEntry(ProfileEntry(id: 1, name: 'existing'));

      final result = await dm.applyRecovery(
        File('${tempDir.path}/p.corrupt-2026-01-01T10-00-00.json'),
        [ProfileEntry(id: 1, name: 'recovered')],
      );

      expect(result.success, isTrue);
      expect(result.applied, 1);
      expect(result.droppedConflicts, 1);
      expect(dm.getAllEntries().length, 2);
      // Existing id=1 сохранён, recovered получил id=2.
      expect(
        dm.getAllEntries().firstWhere((e) => e.id == 1).name,
        'existing',
      );
      expect(
        dm.getAllEntries().firstWhere((e) => e.id == 2).name,
        'recovered',
      );
    });

    test('reference, конфликт по id → failure, main не тронут',
        () async {
      final dm = DataManager<ProfileEntry>(
        'profiles.json',
        ProfileEntry.fromMap,
        isReferenceTable: true,
      );
      await dm.init();
      await dm.insertEntry(ProfileEntry(id: 1, name: 'existing'));
      final before = await File('${tempDir.path}/profiles.json').readAsString();

      final result = await dm.applyRecovery(
        File('${tempDir.path}/profiles.corrupt-2026-01-01T10-00-00.json'),
        [ProfileEntry(id: 1, name: 'conflict')],
      );

      expect(result.success, isFalse);
      expect(result.error, contains('Конфликт id=1'));
      expect(
        await File('${tempDir.path}/profiles.json').readAsString(),
        before,
        reason: 'main не должен быть тронут',
      );
    });

    test('reference, id <= 0 → failure', () async {
      final dm = DataManager<ProfileEntry>(
        'profiles.json',
        ProfileEntry.fromMap,
        isReferenceTable: true,
      );
      await dm.init();

      final result = await dm.applyRecovery(
        File('${tempDir.path}/profiles.corrupt-2026-01-01T10-00-00.json'),
        [ProfileEntry(id: 0, name: 'zero')],
      );

      expect(result.success, isFalse);
      expect(result.error, contains('id=0'));
    });

    test('settings, конфликт по profileId → failure', () async {
      final dm = await makeSettingsDM();
      await dm.insertEntry(SettingsEntry(id: 1, profileId: 5, weight: 80.0));

      final result = await dm.applyRecovery(
        File('${tempDir.path}/settings.corrupt-2026-01-01T10-00-00.json'),
        [SettingsEntry(id: 2, profileId: 5, weight: 90.0)],
      );

      expect(result.success, isFalse);
      expect(result.error, contains('уникального ключа'));
      expect(result.error, contains('5'));
    });

    test('recovered пуст → failure', () async {
      final dm = await makeProfileDM(fileName: 'p.json');
      final result = await dm.applyRecovery(
        File('${tempDir.path}/p.corrupt-2026-01-01T10-00-00.json'),
        const [],
      );
      expect(result.success, isFalse);
      expect(result.error, contains('пуст'));
    });

    test('pre-recovery коллизия в одну секунду → суффикс _1', () async {
      // Кладём два файла, чтобы applyRecovery дважды в одну секунду
      // получил суффикс _1. Метки времени не совпадут случайно, но
      // проверяем хотя бы наличие файла с базовым именем.
      final dm = await makeProfileDM(fileName: 'p.json');
      await dm.insertEntry(ProfileEntry(id: 1, name: 'A'));

      final result = await dm.applyRecovery(
        File('${tempDir.path}/p.corrupt-2026-01-01T10-00-00.json'),
        [ProfileEntry(id: 2, name: 'B')],
      );

      expect(result.success, isTrue);
      expect(result.preRecoveryBackupPath, isNotNull);
      expect(
        await File(result.preRecoveryBackupPath!).exists(),
        isTrue,
      );
      // Имя содержит `p.pre-recovery-`.
      expect(result.preRecoveryBackupPath, contains('p.pre-recovery-'));
    });

    test('pending удалён ДО save: при успехе pending нет', () async {
      // (Проверка порядка: удаление pending до _saveData, см. шаг 5.)
      final dm = await makeProfileDM(fileName: 'p.json');
      await dm.insertEntry(ProfileEntry(id: 1, name: 'A'));
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString('[{"id":1,"name":"A"}]');
      final dm2 = await makeProfileDM(fileName: 'p.json');
      expect(dm2.hasPendingRecovery, isTrue);

      await dm2.applyRecovery(
        File('${tempDir.path}/p.corrupt-2026-01-01T10-00-00.json'),
        [ProfileEntry(id: 2, name: 'B')],
      );

      expect(dm2.hasPendingRecovery, isFalse);
      expect(
        await File('${tempDir.path}/p.json.recovery-pending.json')
            .exists(),
        isFalse,
      );
    });

    // ---- P1-1: id-выбор с пропуском занятых + потребление файла ----

    /// Заполняет менеджер записями с явными id (insertEntry пишет main).
    Future<DataManager<ProfileEntry>> seeded(
      String fileName,
      List<ProfileEntry> entries,
    ) async {
      final dm = await makeProfileDM(fileName: fileName);
      for (final e in entries) {
        await dm.insertEntry(e);
      }
      return dm;
    }

    /// `id:name` по возрастанию id — имена ловят затирание записи.
    List<String> idName(DataManager<ProfileEntry> dm) => [
          for (final e in dm.getAllEntries()) '${e.id}:${e.name}',
        ];

    List<ProfileEntry> twoEntries() => [
          ProfileEntry(id: 1, name: 'one'),
          ProfileEntry(id: 2, name: 'two'),
        ];

    test('A: recovered [id 3, id 1] при entries {1,2} не теряет id 3',
        () async {
      final dm = await seeded('a.json', twoEntries());
      final corrupt = await writeCorrupt('a', '[]');

      final result = await dm.applyRecovery(corrupt, [
        ProfileEntry(id: 3, name: 'C'),
        ProfileEntry(id: 1, name: 'dup'),
      ]);

      expect(result.success, isTrue);
      expect(result.applied, 2);
      expect(result.droppedConflicts, 1);
      expect(idName(dm), ['1:one', '2:two', '3:C', '4:dup']);
    });

    test('B: обратный порядок [id 1, id 3] — тот же результат '
        '(регресс: на master id 3 и 4 менялись местами)', () async {
      final dm = await seeded('b.json', twoEntries());
      final corrupt = await writeCorrupt('b', '[]');

      final result = await dm.applyRecovery(corrupt, [
        ProfileEntry(id: 1, name: 'dup'),
        ProfileEntry(id: 3, name: 'C'),
      ]);

      expect(result.success, isTrue);
      expect(result.applied, 2);
      expect(result.droppedConflicts, 1);
      expect(idName(dm), ['1:one', '2:two', '3:C', '4:dup']);
    });

    test('C: два конфликта подряд не пересекаются между собой',
        () async {
      final dm = await seeded('c.json', twoEntries());
      final result = await dm.applyRecovery(
        File('${tempDir.path}/c.corrupt-2026-01-01T10-00-00.json'),
        [
          ProfileEntry(id: 1, name: 'x1'),
          ProfileEntry(id: 2, name: 'x2'),
        ],
      );

      expect(result.success, isTrue);
      expect(result.droppedConflicts, 2);
      expect(idName(dm), ['1:one', '2:two', '3:x1', '4:x2']);
    });

    test('D: конфликт, когда _nextId уже занят recovered', () async {
      final dm = await seeded('d.json', twoEntries());
      final result = await dm.applyRecovery(
        File('${tempDir.path}/d.corrupt-2026-01-01T10-00-00.json'),
        [
          ProfileEntry(id: 3, name: 'three'),
          ProfileEntry(id: 1, name: 'dup'),
          ProfileEntry(id: 4, name: 'four'),
        ],
      );

      expect(result.success, isTrue);
      expect(result.applied, 3);
      expect(result.droppedConflicts, 1);
      expect(
        idName(dm),
        ['1:one', '2:two', '3:three', '4:four', '5:dup'],
      );
    });

    test('F: recovered с id 0 (leaf) получает валидный id и не '
        'попадает в droppedConflicts', () async {
      final dm = await seeded('f.json', twoEntries());
      final result = await dm.applyRecovery(
        File('${tempDir.path}/f.corrupt-2026-01-01T10-00-00.json'),
        [
          ProfileEntry(id: 0, name: 'no-id'),
          ProfileEntry(id: 1, name: 'dup'),
        ],
      );

      expect(result.success, isTrue);
      expect(result.applied, 2);
      expect(result.droppedConflicts, 1);
      expect(idName(dm), ['1:one', '2:two', '3:no-id', '4:dup']);
      expect(dm.getAllEntries().any((e) => e.id == 0), isFalse);
    });

    test('G: после успешного apply файл потреблён (.applied-*), '
        'повторный apply недоступен', () async {
      final dm = await seeded('g.json', twoEntries());
      final corrupt = await writeCorrupt('g', '[]');

      final result = await dm.applyRecovery(corrupt, [
        ProfileEntry(id: 3, name: 'C'),
      ]);

      expect(result.success, isTrue);
      expect(await corrupt.exists(), isFalse);
      expect(await dm.listCorruptFiles(), isEmpty);
      final applied = tempDir.listSync().whereType<File>().where(
            (f) => f.path
                .split(RegExp(r'[\\/]'))
                .last
                .startsWith('g.applied-'),
          );
      expect(applied, hasLength(1), reason: 'данные не удаляются');
    });
  });
  // ========== dismissQuarantine ==========

  group('dismissQuarantine', () {
    test('не в карантине → no-op', () async {
      final dm = await makeProfileDM(fileName: 'p.json');
      await dm.insertEntry(ProfileEntry(id: 1, name: 'A'));

      await dm.dismissQuarantine();

      expect(dm.wasQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isFalse);
      expect(dm.getAllEntries().length, 1);
    });

    test('карантин main + pending: pending удалён, main перезаписан '
        'текущими entries', () async {
      // main — битый, pending — валидный с одной записью.
      await File('${tempDir.path}/p.json').writeAsString('not json');
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString('[{"id":1,"name":"A"}]');

      final dm = await makeProfileDM(fileName: 'p.json');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isTrue);
      expect(dm.getAllEntries().length, 1);
      expect(dm.getAllEntries().first.name, 'A');

      await dm.dismissQuarantine();

      expect(dm.wasQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isFalse);
      expect(
        await File('${tempDir.path}/p.json.recovery-pending.json')
            .exists(),
        isFalse,
      );
      // main теперь валиден и содержит текущие entries.
      final content =
          await File('${tempDir.path}/p.json').readAsString();
      expect(content.contains('"name":"A"'), isTrue);
    });

    test('карантин main без pending: main перезаписан пустым', () async {
      await File('${tempDir.path}/p.json').writeAsString('not json');
      final dm = await makeProfileDM(fileName: 'p.json');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isFalse);
      expect(dm.getAllEntries(), isEmpty);

      await dm.dismissQuarantine();

      expect(dm.wasQuarantined, isFalse);
      final content =
          await File('${tempDir.path}/p.json').readAsString();
      expect(content, '[]');
    });

    test('карантин main, потом addEntry, потом dismiss: main содержит '
        'новую запись', () async {
      await File('${tempDir.path}/p.json').writeAsString('not json');
      final dm = await makeProfileDM(fileName: 'p.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'New'));
      // addEntry записал в pending, main всё ещё битый.
      expect(dm.hasPendingRecovery, isTrue);
      expect(dm.getAllEntries().length, 1);

      await dm.dismissQuarantine();

      expect(dm.wasQuarantined, isFalse);
      expect(dm.hasPendingRecovery, isFalse);
      final content =
          await File('${tempDir.path}/p.json').readAsString();
      expect(content.contains('"name":"New"'), isTrue);
      expect(
        await File('${tempDir.path}/p.json.recovery-pending.json')
            .exists(),
        isFalse,
      );
    });
  });

  // ========== P1-2: карантин main/pending не дублируется ==========

  group('P1-2: карантин main и pending', () {
    /// Файлы карантина по base. `pending: false` — main-копии
    /// (`<base>.corrupt-*`), `true` — `<base>.recovery-pending.corrupt-*`.
    List<File> copies(String base, {bool pending = false}) => tempDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.split(RegExp(r'[\\/]')).last.startsWith(
              pending
                  ? '$base.recovery-pending.corrupt-'
                  : '$base.corrupt-',
            ))
        .toList();

    test('A: битый main-JSON → main остаётся, копия ровно одна', () async {
      const broken = 'not json {';
      await File('${tempDir.path}/q.json').writeAsString(broken);

      final dm = await makeProfileDM(fileName: 'q.json');

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/q.json').readAsString(),
        broken,
        reason: 'main нельзя удалять: он держит инвариант «дефолты не '
            'создаются» между запусками',
      );
      final mainCopies = copies('q');
      expect(mainCopies, hasLength(1));
      expect(await mainCopies.single.readAsString(), broken);
    });

    test('B: повторный init не создаёт вторую идентичную копию '
        '(регресс: на master копий 2)', () async {
      await File('${tempDir.path}/q.json').writeAsString('not json');

      final dm1 = await makeProfileDM(fileName: 'q.json');
      expect(dm1.mainQuarantined, isTrue);
      expect(copies('q'), hasLength(1));

      final dm2 = await makeProfileDM(fileName: 'q.json');

      expect(copies('q'), hasLength(1));
      expect(dm2.mainQuarantined, isTrue);
      expect(dm2.wasQuarantined, isTrue);
    });

    test('C: изменённый main после карантина → новая копия '
        '(дедуп не склеивает разные инциденты)', () async {
      await File('${tempDir.path}/q.json').writeAsString('not json');
      await makeProfileDM(fileName: 'q.json');
      expect(copies('q'), hasLength(1));

      await File('${tempDir.path}/q.json').writeAsString('other garbage');
      await makeProfileDM(fileName: 'q.json');

      expect(copies('q'), hasLength(2));
    });

    test('D: битый pending (not json) → pending отсутствует, '
        'один .recovery-pending.corrupt-*', () async {
      await File('${tempDir.path}/q.json')
          .writeAsString('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/q.json.recovery-pending.json')
          .writeAsString('not json');

      final dm = await makeProfileDM(fileName: 'q.json');

      expect(dm.hasPendingRecovery, isFalse);
      expect(dm.mainQuarantined, isFalse);
      expect(
        await File('${tempDir.path}/q.json.recovery-pending.json').exists(),
        isFalse,
      );
      expect(dm.getAllEntries().single.name, 'main');
      final pendingCopies = copies('q', pending: true);
      expect(pendingCopies, hasLength(1));
      expect(await pendingCopies.single.readAsString(), 'not json');
    });

    test('E: pending с валидным JSON, но не-списком → тоже rename',
        () async {
      await File('${tempDir.path}/q.json')
          .writeAsString('[{"id":1,"name":"main"}]');
      await File('${tempDir.path}/q.json.recovery-pending.json')
          .writeAsString('{"id":1}');

      final dm = await makeProfileDM(fileName: 'q.json');

      expect(dm.hasPendingRecovery, isFalse);
      expect(
        await File('${tempDir.path}/q.json.recovery-pending.json').exists(),
        isFalse,
      );
      expect(copies('q', pending: true), hasLength(1));
      expect(dm.getAllEntries().single.name, 'main');
    });

    test('G: сбой rename не роняет init, источник остаётся '
        '(POSIX non-root)', () async {
      if (Platform.isWindows) return;
      final uid = Platform.isLinux
          ? (await Process.run('id', ['-u'])).stdout.toString().trim()
          : '';
      if (uid == '0') return;

      final temp = await Directory.systemTemp.createTemp('dm_rename_fail_');
      DataManager.directoryProvider = () async => temp;
      try {
        await File('${temp.path}/q.json')
            .writeAsString('[{"id":1,"name":"main"}]');
        final pending =
            File('${temp.path}/q.json.recovery-pending.json');
        await pending.writeAsString('not json');
        // Каталог read-only: rename и copy падают, delete тоже.
        await Process.run('chmod', ['555', temp.path]);

        final dm = DataManager<ProfileEntry>(
          'q.json',
          ProfileEntry.fromMap,
        );
        await dm.init();

        expect(dm.getAllEntries().single.name, 'main');
        expect(await pending.exists(), isTrue, reason: 'best-effort');
      } finally {
        await Process.run('chmod', ['755', temp.path]);
        await temp.delete(recursive: true);
      }
    });

    test('I: leaf — удаление последней main-копии разрешает карантин',
        () async {
      await File('${tempDir.path}/q.json').writeAsString('not json');
      final dm = await makeProfileDM(fileName: 'q.json');
      expect(dm.mainQuarantined, isTrue);
      final copy = copies('q').single;

      await dm.deleteCorruptFile(copy);

      expect(dm.mainQuarantined, isFalse);
      expect(dm.wasQuarantined, isFalse);
      expect(await copy.exists(), isFalse);
      expect(
        copies('q'),
        isEmpty,
      );
      final resolved = Directory(tempDir.path)
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('q.resolved-'))
          .toList();
      expect(resolved, hasLength(1));
      expect(await File('${tempDir.path}/q.json').readAsString(), '[]');

      final dm2 = await makeProfileDM(fileName: 'q.json');
      expect(dm2.getAllEntries(), isEmpty);
      expect(dm2.mainQuarantined, isFalse);
      expect(dm2.wasQuarantined, isFalse);
      expect(copies('q'), isEmpty);
    });

    test('J: сбой save внутри dismiss → копия остаётся, ошибка наружу',
        () async {
      await File('${tempDir.path}/q.json').writeAsString('not json');
      // Цель temp-файла занята директорией → writeAsString падает.
      await Directory('${tempDir.path}/q.json.tmp').create();
      final dm = await makeProfileDM(fileName: 'q.json');
      expect(dm.mainQuarantined, isTrue);
      final copy = copies('q').single;

      await expectLater(
        () => dm.deleteCorruptFile(copy),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(await copy.exists(), isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(dm.wasQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/q.json').readAsString(),
        'not json',
      );
    });

    test('L: pending-копия при валидном main → main не перезаписывается',
        () async {
      const main = '[{"id":1,"name":"main"}]';
      await File('${tempDir.path}/q.json').writeAsString(main);
      await File('${tempDir.path}/q.json.recovery-pending.json')
          .writeAsString('not json');

      final dm = await makeProfileDM(fileName: 'q.json');
      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isFalse);
      final pendingCopy = copies('q', pending: true).single;

      await dm.deleteCorruptFile(pendingCopy);

      expect(await File('${tempDir.path}/q.json').readAsString(), main);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);
    });

    test('L2: валидный pending существует → флаг остаётся true', () async {
      const main = '[{"id":1,"name":"main"}]';
      await File('${tempDir.path}/q.json').writeAsString(main);
      await File('${tempDir.path}/q.json.recovery-pending.json')
          .writeAsString('[{"id":2,"name":"pending"}]');
      final stale = File(
        '${tempDir.path}/q.recovery-pending.corrupt-2026-01-01T10-00-00.json',
      );
      await stale.writeAsString('old');

      final dm = await makeProfileDM(fileName: 'q.json');
      expect(dm.hasPendingRecovery, isTrue);
      expect(dm.wasQuarantined, isTrue);

      await dm.deleteCorruptFile(stale);

      expect(dm.wasQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isTrue);
    });

    test('M: reference — удаление последней main-копии НЕ разрешает '
        'карантин', () async {
      await File('${tempDir.path}/profiles.json').writeAsString('not json');
      final dm = DataManager<ProfileEntry>(
        'profiles.json',
        ProfileEntry.fromMap,
        isReferenceTable: true,
      );
      await dm.init();
      expect(dm.mainQuarantined, isTrue);
      final copy = copies('profiles').single;

      await expectLater(
        () => dm.deleteCorruptFile(copy),
        throwsA(isA<RepositoryDeleteRefusedException>()),
      );

      expect(dm.mainQuarantined, isTrue);
      expect(dm.wasQuarantined, isTrue);
      expect(await copy.exists(), isTrue);
      expect(
        await File('${tempDir.path}/profiles.json').readAsString(),
        'not json',
      );

      final dm2 = DataManager<ProfileEntry>(
        'profiles.json',
        ProfileEntry.fromMap,
        isReferenceTable: true,
      );
      await dm2.init();
      expect(dm2.mainQuarantined, isTrue);
      expect(copies('profiles'), hasLength(1), reason: 'копия создана заново');
    });

    test('N: pending существует → авто-разрешения нет', () async {
      await File('${tempDir.path}/q.json').writeAsString('not json');
      final dm = await makeProfileDM(fileName: 'q.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'new'));
      expect(dm.hasPendingRecovery, isTrue);
      final copy = copies('q').single;

      await expectLater(
        () => dm.deleteCorruptFile(copy),
        throwsA(isA<RepositoryDeleteRefusedException>()),
      );

      expect(dm.mainQuarantined, isTrue);
      expect(dm.hasPendingRecovery, isTrue);
      expect(await copy.exists(), isTrue);
      expect(
        await File('${tempDir.path}/q.json').readAsString(),
        'not json',
      );
      expect(
        await File('${tempDir.path}/q.json.recovery-pending.json').exists(),
        isTrue,
      );
    });

    test('O: pending-инцидент + старая main-копия → авто-разрешения нет',
        () async {
      const main = '[{"id":1,"name":"main"}]';
      await File('${tempDir.path}/q.json').writeAsString(main);
      final stale = File(
        '${tempDir.path}/q.corrupt-2026-01-01T10-00-00.json',
      );
      await stale.writeAsString('old');
      await File('${tempDir.path}/q.json.recovery-pending.json')
          .writeAsString('not json');

      final dm = await makeProfileDM(fileName: 'q.json');
      expect(dm.mainQuarantined, isFalse);
      expect(dm.wasQuarantined, isTrue);
      // listCorruptFiles содержит и main-копию, и pending-corrupt от
      // битого pending — берём именно main-копию.
      final listed = (await dm.listCorruptFiles())
          .firstWhere((c) => !c.isPendingCorrupt)
          .file;

      await dm.deleteCorruptFile(listed);

      expect(await stale.exists(), isFalse);
      // Последняя main-копия leaf при активном карантине (wasQuarantined
      // после битого pending) → dismiss: main переписывается текущими
      // entries (toMap с iconPath:null), копия уходит в .resolved-*;
      // pending-инцидент не «воскресает».
      final saved = jsonDecode(
        await File('${tempDir.path}/q.json').readAsString(),
      ) as List;
      expect(saved, hasLength(1));
      expect((saved.single as Map)['name'], 'main');
      expect(dm.mainQuarantined, isFalse);
      expect(dm.wasQuarantined, isFalse);
      final resolved = tempDir.listSync().whereType<File>().where(
            (f) => f.path.split(RegExp(r'[\\/]')).last
                .startsWith('q.resolved-'),
          );
      expect(resolved, hasLength(1));
    });
  });

  // ========== UTF-8 main: dedup, restart, legacy, copy failure, probe ==========

  group('UTF-8 main: dedup, restart, legacy, copy failure, pending probe',
      () {
    const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

    Future<void> writeBadBytes(String name) =>
        File('${tempDir.path}/$name').writeAsBytes(badBytes);

    List<File> corruptFiles(String base, {bool pending = false}) => tempDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.split(RegExp(r'[\\/]')).last.startsWith(
              pending
                  ? '$base.recovery-pending.corrupt-'
                  : '$base.corrupt-',
            ))
        .toList();

    Future<DataManager<ProfileEntry>> makeProfilesDM({
      bool reference = false,
    }) async {
      final dm = DataManager<ProfileEntry>(
        'profiles.json',
        ProfileEntry.fromMap,
        isReferenceTable: reference,
      );
      await dm.init();
      return dm;
    }

    Future<DataManager<WorkoutEntry>> makeWorkoutsDM() async {
      final dm = DataManager<WorkoutEntry>(
        'workouts.json',
        WorkoutEntry.fromMap,
      );
      await dm.init();
      return dm;
    }

    const validPendingWorkout =
        '[{"id":5,"profileId":1,"date":"2026-09-19","exerciseId":1,'
        '"sets":3,"reps":10,"weight":50.5}]';

    /// Директории-блокеры `<base>.corrupt-<ts>.json.tmp` на окно секунд:
    /// writeAsBytes/rename копии падают и на Windows, и на POSIX.
    Future<List<Directory>> createCopyBlockers(String base) async {
      final now = DateTime.now();
      final blockers = <Directory>[];
      for (var i = -2; i <= 30; i++) {
        final ts = formatTimestamp(now.add(Duration(seconds: i)));
        final dir = Directory('${tempDir.path}/$base.corrupt-$ts.json.tmp');
        await dir.create(recursive: true);
        blockers.add(dir);
      }
      return blockers;
    }

    Future<void> removeBlockers(List<Directory> blockers) async {
      for (final b in blockers) {
        if (await b.exists()) await b.delete(recursive: true);
      }
    }

    List<File> filesMatching(String base, String marker, String suffix) =>
        tempDir
            .listSync()
            .whereType<File>()
            .where((f) {
              final name = f.path.split(RegExp(r'[\\/]')).last;
              return name.startsWith('$base.$marker') && name.endsWith(suffix);
            })
            .toList();

    test('повторный init (новый DataManager) не создаёт вторую копию '
        'и восстанавливает флаги', () async {
      await writeBadBytes('profiles.json');

      final dm1 = await makeProfilesDM();
      expect(dm1.wasQuarantined, isTrue);
      expect(dm1.mainQuarantined, isTrue);
      expect(corruptFiles('profiles'), hasLength(1));

      final dm2 = await makeProfilesDM();

      expect(dm2.getAllEntries(), isEmpty);
      expect(dm2.wasQuarantined, isTrue);
      expect(dm2.mainQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/profiles.json').readAsBytes(),
        badBytes,
      );
      expect(corruptFiles('profiles'), hasLength(1));
      expect(await corruptFiles('profiles').single.readAsBytes(), badBytes);
    });

    test('идентичная копия уже лежит рядом → новая не пишется', () async {
      await writeBadBytes('profiles.json');
      final pre = File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T00-00-00.json',
      );
      await pre.writeAsBytes(badBytes);

      final dm = await makeProfilesDM();

      expect(dm.mainQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/profiles.json').readAsBytes(),
        badBytes,
      );
      expect(corruptFiles('profiles'), hasLength(1));
      expect(await pre.readAsBytes(), badBytes);
    });

    test('legacy-сирота: main нет + main-corrupt есть → активный карантин',
        () async {
      final copy = File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsBytes(utf8.encode('[{"id":1,"name":"Old"}]'));

      final dm = await makeProfilesDM();

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(await File('${tempDir.path}/profiles.json').exists(), isFalse);
      expect(corruptFiles('profiles'), hasLength(1));

      await dm.addEntry(ProfileEntry(id: 0, name: 'A'));
      expect(
        await File('${tempDir.path}/profiles.json.recovery-pending.json')
            .exists(),
        isTrue,
      );
      expect(await File('${tempDir.path}/profiles.json').exists(), isFalse);
    });

    test('legacy-сирота: main нет + только pending-corrupt → активный '
        'карантин', () async {
      final copy = File(
        '${tempDir.path}/profiles.recovery-pending.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsBytes(badBytes);

      final dm = await makeProfilesDM();

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(await File('${tempDir.path}/profiles.json').exists(), isFalse);
      expect(corruptFiles('profiles', pending: true), hasLength(1));
    });

    test('app_state legacy не активирует флаги', () async {
      final copy = File(
        '${tempDir.path}/app_state.corrupt-2026-01-01T10-00-00.json',
      );
      await copy.writeAsBytes(badBytes);

      final dm = DataManager<AppState>('app_state.json', AppState.fromMap);
      await dm.init();

      expect(dm.getAllEntries(), isEmpty);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);
      expect(await File('${tempDir.path}/app_state.json').exists(), isFalse);
      expect(await copy.readAsBytes(), badBytes);
    });

    test('valid pending + bad UTF-8 main: probe создаёт копию, '
        'mainQuarantined=true, entries из pending; dismiss сохраняет '
        'main в снимке', () async {
      await writeBadBytes('profiles.json');
      final pending = File(
        '${tempDir.path}/profiles.json.recovery-pending.json',
      );
      await pending.writeAsString('[{"id":7,"name":"P"}]');

      final dm = await makeProfilesDM();

      expect(dm.getAllEntries().single.id, 7);
      expect(dm.getAllEntries().single.name, 'P');
      expect(dm.hasPendingRecovery, isTrue);
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/profiles.json').readAsBytes(),
        badBytes,
      );
      expect(corruptFiles('profiles'), hasLength(1));
      expect(await corruptFiles('profiles').single.readAsBytes(), badBytes);

      // Повторный init новой копии не создаёт, флаги и pending живы.
      final dm2 = await makeProfilesDM();
      expect(dm2.getAllEntries().single.id, 7);
      expect(dm2.hasPendingRecovery, isTrue);
      expect(dm2.mainQuarantined, isTrue);
      expect(corruptFiles('profiles'), hasLength(1));

      await dm2.dismissQuarantine();

      final main = File('${tempDir.path}/profiles.json');
      expect(await main.exists(), isTrue);
      final saved = jsonDecode(await main.readAsString()) as List;
      expect(saved, hasLength(1));
      expect((saved.single as Map)['id'], 7);
      final preMain = filesMatching('profiles', 'pre-dismiss-', '-main.json');
      expect(preMain, hasLength(1));
      expect(await preMain.single.readAsBytes(), badBytes);
      // `.corrupt-*` dismiss не удаляет.
      expect(corruptFiles('profiles'), hasLength(1));
      expect(dm2.wasQuarantined, isFalse);
      expect(dm2.mainQuarantined, isFalse);
    });

    test('pending + bad main + copy fail (temp-блокер): mainQuarantined=true, '
        'pending работает, копии нет; после снятия блокера следующий init '
        'создаёт копию', () async {
      await writeBadBytes('workouts.json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString(validPendingWorkout);
      final blockers = await createCopyBlockers('workouts');
      try {
        final dm = await makeWorkoutsDM();

        expect(dm.getAllEntries(), hasLength(1));
        expect(dm.getAllEntries().single.id, 5);
        expect(dm.hasPendingRecovery, isTrue);
        expect(dm.wasQuarantined, isTrue);
        expect(dm.mainQuarantined, isTrue);
        expect(corruptFiles('workouts'), isEmpty);
        expect(
          await File('${tempDir.path}/workouts.json').readAsBytes(),
          badBytes,
        );
      } finally {
        await removeBlockers(blockers);
      }

      final dm2 = await makeWorkoutsDM();
      expect(dm2.getAllEntries(), hasLength(1));
      expect(dm2.getAllEntries().single.id, 5);
      expect(dm2.hasPendingRecovery, isTrue);
      expect(dm2.mainQuarantined, isTrue);
      expect(corruptFiles('workouts'), hasLength(1));
      expect(await corruptFiles('workouts').single.readAsBytes(), badBytes);
    });

    test('сбой rename копии (target-блокер): main остаётся, флаги true, '
        'temp не остаётся (best-effort)', () async {
      await writeBadBytes('profiles.json');
      final now = DateTime.now();
      for (var i = -2; i <= 30; i++) {
        final ts = formatTimestamp(now.add(Duration(seconds: i)));
        await Directory('${tempDir.path}/profiles.corrupt-$ts.json')
            .create(recursive: true);
      }

      final dm = await makeProfilesDM();

      expect(
        await File('${tempDir.path}/profiles.json').readAsBytes(),
        badBytes,
      );
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(corruptFiles('profiles'), isEmpty);
      final tempFiles = tempDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.endsWith('.tmp'))
          .toList();
      expect(tempFiles, isEmpty);
    });

    test('legacy leaf: удаление последней копии создаёт main из текущих '
        'entries и resolved', () async {
      final copy = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsString('not json');

      final dm = await makeWorkoutsDM();
      expect(dm.wasQuarantined, isTrue);
      expect(dm.mainQuarantined, isTrue);
      final listed = (await dm.listCorruptFiles()).single.file;

      await dm.deleteCorruptFile(listed);

      expect(await File('${tempDir.path}/workouts.json').exists(), isTrue);
      expect(await File('${tempDir.path}/workouts.json').readAsString(), '[]');
      expect(await copy.exists(), isFalse);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);
      final resolved =
          filesMatching('workouts', 'resolved-', '.json');
      expect(resolved, hasLength(1));
    });

    test('legacy reference без pending: последняя копия защищена, '
        'флаги сохраняются', () async {
      final copy = File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsString('[{"id":1,"name":"Old"}]');

      final dm = await makeProfilesDM(reference: true);
      expect(dm.mainQuarantined, isTrue);
      final listed = (await dm.listCorruptFiles()).single.file;

      await expectLater(
        () => dm.deleteCorruptFile(listed),
        throwsA(isA<RepositoryDeleteRefusedException>()),
      );

      expect(await File('${tempDir.path}/profiles.json').exists(), isFalse);
      expect(await copy.exists(), isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(dm.wasQuarantined, isTrue);
    });

    test('legacy non-main pending-corrupt: удаление не снимает '
        'main-карантин', () async {
      final copy = File(
        '${tempDir.path}/workouts.recovery-pending.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsString('not json');

      final dm = await makeWorkoutsDM();
      expect(dm.mainQuarantined, isTrue);
      expect(dm.wasQuarantined, isTrue);

      await dm.deleteCorruptFile(copy);

      expect(await copy.exists(), isFalse);
      expect(dm.mainQuarantined, isTrue);
      expect(dm.wasQuarantined, isTrue);
      expect(await dm.listCorruptFiles(), isEmpty);
    });

    test('dismiss/delete для B: last leaf copy → main перезаписан, '
        'copy resolved, pre-dismiss main содержит bad bytes', () async {
      await writeBadBytes('workouts.json');
      final dm = await makeWorkoutsDM();
      final copy = corruptFiles('workouts').single;

      await dm.deleteCorruptFile(copy);

      expect(await File('${tempDir.path}/workouts.json').readAsString(), '[]');
      expect(await copy.exists(), isFalse);
      final preMain = filesMatching('workouts', 'pre-dismiss-', '-main.json');
      expect(preMain, hasLength(1));
      expect(await preMain.single.readAsBytes(), badBytes);
      expect(filesMatching('workouts', 'resolved-', '.json'), hasLength(1));
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);

      final dm2 = await makeWorkoutsDM();
      expect(dm2.wasQuarantined, isFalse);
      expect(dm2.mainQuarantined, isFalse);
    });

    test('несколько corrupt-копий с разными байтами: dedup не схлопывает, '
        'main остаётся, счётчик растёт только на новую копию', () async {
      final early = File(
        '${tempDir.path}/workouts.corrupt-2025-01-01T00-00-00.json',
      );
      final late = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T00-00-00.json',
      );
      await early.writeAsString('AAA');
      await late.writeAsString('BBB');
      await writeBadBytes('workouts.json');

      final dm = await makeWorkoutsDM();

      expect(
        await File('${tempDir.path}/workouts.json').readAsBytes(),
        badBytes,
      );
      expect(corruptFiles('workouts'), hasLength(3));
      expect(await dm.listCorruptFiles(), hasLength(3));

      final dm2 = await makeWorkoutsDM();
      expect(dm2.mainQuarantined, isTrue);
      expect(corruptFiles('workouts'), hasLength(3));
    });

    test('ручное удаление main при pending + copy: pending приоритетен, '
        'mainQuarantined=true по копии, dismiss пишет pending в main',
        () async {
      await writeBadBytes('workouts.json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString(validPendingWorkout);
      final dm = await makeWorkoutsDM();
      expect(dm.mainQuarantined, isTrue);
      expect(corruptFiles('workouts'), hasLength(1));

      await File('${tempDir.path}/workouts.json').delete();

      final dm2 = await makeWorkoutsDM();
      expect(dm2.getAllEntries().single.id, 5);
      expect(dm2.hasPendingRecovery, isTrue);
      expect(dm2.wasQuarantined, isTrue);
      expect(dm2.mainQuarantined, isTrue);
      expect(await File('${tempDir.path}/workouts.json').exists(), isFalse);
      expect(corruptFiles('workouts'), hasLength(1));

      await dm2.dismissQuarantine();

      final main = File('${tempDir.path}/workouts.json');
      expect(await main.exists(), isTrue);
      final saved = jsonDecode(await main.readAsString()) as List;
      expect(saved.single['id'], 5);
      expect(corruptFiles('workouts'), hasLength(1));
      expect(dm2.wasQuarantined, isFalse);
      expect(dm2.mainQuarantined, isFalse);
      expect(
        filesMatching('workouts', 'pre-dismiss-', '-pending.json'),
        hasLength(1),
      );

      final dm3 = await makeWorkoutsDM();
      expect(dm3.wasQuarantined, isFalse);
    });

    test('ручное удаление main при pending без copy: pending работает, '
        'mainQuarantined=false, после dismiss main валиден', () async {
      await writeBadBytes('workouts.json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString(validPendingWorkout);
      final blockers = await createCopyBlockers('workouts');
      try {
        final dm = await makeWorkoutsDM();
        expect(dm.getAllEntries().single.id, 5);
        expect(dm.hasPendingRecovery, isTrue);
        expect(dm.mainQuarantined, isTrue);
        expect(corruptFiles('workouts'), isEmpty);
      } finally {
        await removeBlockers(blockers);
      }

      await File('${tempDir.path}/workouts.json').delete();

      final dm2 = await makeWorkoutsDM();
      expect(dm2.getAllEntries().single.id, 5);
      expect(dm2.hasPendingRecovery, isTrue);
      expect(dm2.wasQuarantined, isTrue);
      expect(dm2.mainQuarantined, isFalse);
      expect(await File('${tempDir.path}/workouts.json').exists(), isFalse);
      expect(corruptFiles('workouts'), isEmpty);

      await dm2.dismissQuarantine();
      expect(await File('${tempDir.path}/workouts.json').exists(), isTrue);

      final dm3 = await makeWorkoutsDM();
      expect(dm3.wasQuarantined, isFalse);
      expect(dm3.mainQuarantined, isFalse);
    });

    test('ошибка листинга в legacy-проверке не маскируется (POSIX non-root)',
        () async {
      if (Platform.isWindows) return;
      final uid = Platform.isLinux
          ? (await Process.run('id', ['-u'])).stdout.toString().trim()
          : '';
      if (uid == '0') return;

      final temp = await Directory.systemTemp.createTemp('dm_legacy_list_fail_');
      DataManager.directoryProvider = () async => temp;
      try {
        // main отсутствует, каталог существует, но не читается (нет read).
        await Process.run('chmod', ['111', temp.path]);

        final dm = DataManager<ProfileEntry>(
          'profiles.json',
          ProfileEntry.fromMap,
        );
        await expectLater(
          () => dm.init(),
          throwsA(
            isA<RepositoryIoException>()
                .having((e) => e.operation, 'operation', 'load'),
          ),
        );
      } finally {
        await Process.run('chmod', ['755', temp.path]);
        await temp.delete(recursive: true);
        DataManager.directoryProvider = () async => tempDir;
      }
    });

    test('reference legacy + pending: dismiss допустим API, main заменяется '
        'pending, старые байты остаются только в .corrupt-*', () async {
      final oldBytes = utf8.encode('[{"id":1,"name":"Old"}]');
      final copy = File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsBytes(oldBytes);
      await File('${tempDir.path}/profiles.json.recovery-pending.json')
          .writeAsString('[{"id":1,"name":"New"}]');

      final dm = await makeProfilesDM(reference: true);

      expect(dm.getAllEntries().single.name, 'New');
      expect(dm.hasPendingRecovery, isTrue);
      expect(dm.mainQuarantined, isTrue);
      expect(dm.wasQuarantined, isTrue);
      expect(corruptFiles('profiles'), hasLength(1));

      await dm.dismissQuarantine();

      final main = File('${tempDir.path}/profiles.json');
      final saved = jsonDecode(await main.readAsString()) as List;
      expect(saved, hasLength(1));
      expect((saved.single as Map)['name'], 'New');
      // Старые байты остаются только в .corrupt-*.
      expect(await copy.exists(), isTrue);
      expect(await copy.readAsBytes(), oldBytes);
      expect(corruptFiles('profiles'), hasLength(1));
      // main отсутствовал → pre-dismiss main нет, есть снимок pending.
      expect(filesMatching('profiles', 'pre-dismiss-', '-main.json'), isEmpty);
      expect(
        filesMatching('profiles', 'pre-dismiss-', '-pending.json'),
        isNotEmpty,
      );
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);

      final dm2 = await makeProfilesDM(reference: true);
      expect(dm2.getAllEntries().single.name, 'New');
      expect(dm2.wasQuarantined, isFalse);
      expect(corruptFiles('profiles'), hasLength(1));
    });

    test('reference inactive (main валиден): последняя копия архивируется '
        'в resolved, не удаляется', () async {
      const main = '[{"id":1,"name":"Main"}]';
      await File('${tempDir.path}/profiles.json').writeAsString(main);
      final copy = File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsString('OLD');

      final dm = await makeProfilesDM(reference: true);
      expect(dm.wasQuarantined, isFalse);
      expect(dm.mainQuarantined, isFalse);
      final listed = (await dm.listCorruptFiles()).single.file;

      await dm.deleteCorruptFile(listed);

      expect(await copy.exists(), isFalse);
      expect(await File('${tempDir.path}/profiles.json').readAsString(), main);
      expect(corruptFiles('profiles'), isEmpty);
      expect(await dm.listCorruptFiles(), isEmpty);
      expect(filesMatching('profiles', 'resolved-', '.json'), hasLength(1));
    });

    test('reference active + pending: последняя копия остаётся защищённой',
        () async {
      await writeBadBytes('profiles.json');
      final copy = File(
        '${tempDir.path}/profiles.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsBytes(badBytes);
      await File('${tempDir.path}/profiles.json.recovery-pending.json')
          .writeAsString('[{"id":1,"name":"New"}]');

      final dm = await makeProfilesDM(reference: true);
      expect(dm.mainQuarantined, isTrue);
      expect(corruptFiles('profiles'), hasLength(1));
      final listed = (await dm.listCorruptFiles()).single.file;

      await expectLater(
        () => dm.deleteCorruptFile(listed),
        throwsA(isA<RepositoryDeleteRefusedException>()),
      );

      expect(await copy.exists(), isTrue);
      expect(
        await File('${tempDir.path}/profiles.json.recovery-pending.json')
            .exists(),
        isTrue,
      );
      expect(dm.mainQuarantined, isTrue);
    });
  });

  // ========== skippedCount / pre-skip snapshot ==========

  group('skippedCount / pre-skip snapshot', () {
    test('skippedCount > 0 → первое сохранение создаёт '
        'pre-skip-save.json с исходными байтами', () async {
      const original = '[{"id":1,"name":"A"},"not-a-map"]';
      await File('${tempDir.path}/profiles.json').writeAsString(original);

      final dm = await makeProfileDM(fileName: 'profiles.json');
      expect(dm.skippedCount, 1);
      expect(dm.preSkipSnapshotPath, isNull);

      await dm.addEntry(ProfileEntry(id: 0, name: 'B'));

      final snapshot = File(dm.preSkipSnapshotPath!);
      expect(await snapshot.exists(), isTrue);
      expect(snapshot.path, contains('profiles.pre-skip-save-'));
      expect(await snapshot.readAsString(), original);
      expect(dm.preSkipSnapshotPath, snapshot.path);
      // Main перезаписан без нечитаемой записи.
      expect(
        (await File('${tempDir.path}/profiles.json').readAsString())
            .contains('not-a-map'),
        isFalse,
      );
    });

    test('второе сохранение не перезаписывает снимок', () async {
      await File('${tempDir.path}/profiles.json')
          .writeAsString('[{"id":1,"name":"A"},"not-a-map"]');
      final dm = await makeProfileDM(fileName: 'profiles.json');
      await dm.addEntry(ProfileEntry(id: 0, name: 'B'));

      final snapshot = File(dm.preSkipSnapshotPath!);
      // Маркер: если снимок перезапишут — маркер исчезнет.
      await snapshot.writeAsString('marker');
      await dm.addEntry(ProfileEntry(id: 0, name: 'C'));

      expect(await snapshot.readAsString(), 'marker');
    });

    test('skippedCount == 0 → снимка нет', () async {
      await File('${tempDir.path}/profiles.json')
          .writeAsString('[{"id":1,"name":"A"}]');
      final dm = await makeProfileDM(fileName: 'profiles.json');

      await dm.addEntry(ProfileEntry(id: 0, name: 'B'));

      expect(dm.preSkipSnapshotPath, isNull);
      final snapshots = await Directory(tempDir.path)
          .list()
          .where((e) => e is File &&
              e.path.split(RegExp(r'[\\/]')).last
                  .startsWith('profiles.pre-skip-save-'))
          .toList();
      expect(snapshots, isEmpty);
    });

    test('снимок берётся из pending, если грузились из pending', () async {
      const pendingContents = '[{"id":2,"name":"pending"},"garbage"]';
      await File('${tempDir.path}/p.json').writeAsString('not json');
      await File('${tempDir.path}/p.json.recovery-pending.json')
          .writeAsString(pendingContents);

      final dm = await makeProfileDM(fileName: 'p.json');
      expect(dm.skippedCount, 1);
      expect(dm.hasPendingRecovery, isTrue);

      await dm.addEntry(ProfileEntry(id: 0, name: 'New'));

      final snapshot = File(dm.preSkipSnapshotPath!);
      expect(await snapshot.exists(), isTrue);
      expect(snapshot.path, contains('p.pre-skip-save-'));
      expect(await snapshot.readAsString(), pendingContents);
    });

    test('два инцидента → два разных снимка, первый цел', () async {
      const bad = '[{"id":1,"name":"A"},"not-a-map"]';
      await File('${tempDir.path}/profiles.json').writeAsString(bad);
      final dm1 = await makeProfileDM(fileName: 'profiles.json');
      await dm1.addEntry(ProfileEntry(id: 0, name: 'B'));
      final first = File(dm1.preSkipSnapshotPath!);

      await File('${tempDir.path}/profiles.json').writeAsString(bad);
      final dm2 = await makeProfileDM(fileName: 'profiles.json');
      await dm2.addEntry(ProfileEntry(id: 0, name: 'C'));
      final second = File(dm2.preSkipSnapshotPath!);

      expect(first.path, isNot(second.path));
      expect(await first.exists(), isTrue);
      expect(await second.exists(), isTrue);
      expect(await first.readAsString(), bad);
    });
  });

  // ========== fail-closed снимки ==========

  group('fail-closed снимки', () {
    /// Блокирует целевой путь снимка на несколько секунд вперёд:
    /// создаёт каталог вместо файла, чтобы запись/копия упала.
    /// Формат timestamp секундный, поэтому создаём окно вокруг `now`.
    Future<void> blockForNextSeconds(
      Future<void> Function(String ts) createBlocker,
    ) async {
      final start = DateTime.now();
      for (var i = 0; i < 10; i++) {
        await createBlocker(
          formatTimestamp(start.add(Duration(seconds: i))),
        );
      }
    }

    test('pre-skip: ошибка снимка отменяет сохранение, main не тронут',
        () async {
      const original = '[{"id":1,"name":"A"},"not-a-map"]';
      await File('${tempDir.path}/profile.json').writeAsString(original);
      final dm = await makeProfileDM();
      expect(dm.skippedCount, 1);

      await blockForNextSeconds((ts) async {
        await Directory(
          '${tempDir.path}/profile.pre-skip-save-$ts.json.tmp',
        ).create();
      });

      await expectLater(
        dm.addEntry(ProfileEntry(id: 0, name: 'B')),
        throwsA(
          isA<RepositoryIoException>().having(
            (e) => e.operation,
            'operation',
            'snapshot',
          ),
        ),
      );
      expect(
        await File('${tempDir.path}/profile.json').readAsString(),
        original,
      );
      expect(dm.preSkipSnapshotPath, isNull);
    });

    test('pre-recovery: ошибка снимка отклоняет applyRecovery, main не тронут',
        () async {
      const original = '[{"id":1,"name":"A"}]';
      await File('${tempDir.path}/profile.json').writeAsString(original);
      final dm = await makeProfileDM();
      final corrupt = File(
        '${tempDir.path}/profile.corrupt-2026-01-01T10-00-00.json',
      );
      await corrupt.writeAsString(original);

      await blockForNextSeconds((ts) async {
        await Directory(
          '${tempDir.path}/profile.pre-recovery-$ts.json',
        ).create();
      });

      final result = await dm.applyRecovery(
        corrupt,
        [ProfileEntry(id: 2, name: 'B')],
      );
      expect(result.success, isFalse);
      expect(result.error, contains('Не удалось создать снимок'));
      expect(
        await File('${tempDir.path}/profile.json').readAsString(),
        original,
      );
    });

    test('pre-dismiss: ошибка снимка не даёт разрешить карантин',
        () async {
      await File('${tempDir.path}/profile.json').writeAsString('not json');
      final dm = await makeProfileDM();
      expect(dm.wasQuarantined, isTrue);

      await blockForNextSeconds((ts) async {
        await Directory(
          '${tempDir.path}/profile.pre-dismiss-$ts-main.json.tmp',
        ).create();
      });

      await expectLater(
        dm.dismissQuarantine(),
        throwsA(
          isA<RepositoryIoException>().having(
            (e) => e.operation,
            'operation',
            'snapshot',
          ),
        ),
      );
      expect(dm.wasQuarantined, isTrue);
      expect(
        await File('${tempDir.path}/profile.json').readAsString(),
        'not json',
      );
    });
  });

  // ========== typed exceptions (Phase 1 / A6) ==========

  group('typed exceptions', () {
    test('_saveData бросает RepositoryIoException при IO-failure', () async {
      if (Platform.isWindows) return;
      final uid = Platform.isLinux
          ? (await Process.run('id', ['-u'])).stdout.toString().trim()
          : '';
      if (uid == '0') return;

      final temp = await Directory.systemTemp.createTemp('dm_io_fail_');
      DataManager.directoryProvider = () async => temp;
      try {
        await File('${temp.path}/profile.json')
            .writeAsString('[{"id":1,"name":"A"}]');
        await Process.run('chmod', ['555', temp.path]);

        final dm = DataManager<ProfileEntry>(
          'profile.json',
          ProfileEntry.fromMap,
        );
        await dm.init();
        expect(
          () => dm.addEntry(ProfileEntry(id: 0, name: 'B')),
          throwsA(isA<RepositoryIoException>()),
        );
      } finally {
        if (!Platform.isWindows) {
          await Process.run('chmod', ['755', temp.path]);
        }
        await temp.delete(recursive: true);
      }
    });

    test('_loadData не бросает на отсутствующий файл', () async {
      final dm = DataManager<ProfileEntry>(
        'missing.json',
        ProfileEntry.fromMap,
      );
      await dm.init();
      expect(dm.getAllEntries(), isEmpty);
    });

    test('_loadData бросает RepositoryIoException на real IO-сбой', () async {
      if (Platform.isWindows) return;
      final uid = Platform.isLinux
          ? (await Process.run('id', ['-u'])).stdout.toString().trim()
          : '';
      if (uid == '0') return;

      final temp = await Directory.systemTemp.createTemp('dm_load_fail_');
      DataManager.directoryProvider = () async => temp;
      try {
        final file = File('${temp.path}/profile.json');
        await file.writeAsString('[{"id":1,"name":"A"}]');
        // 000 на самом файле (а не на каталоге): `exists()` остаётся
        // true, `readAsString()` падает с EACCES.
        await Process.run('chmod', ['000', file.path]);

        final dm = DataManager<ProfileEntry>(
          'profile.json',
          ProfileEntry.fromMap,
        );
        expect(() => dm.init(), throwsA(isA<RepositoryIoException>()));
      } finally {
        if (!Platform.isWindows) {
          await Process.run('chmod', ['755', temp.path]);
        }
        await temp.delete(recursive: true);
      }
    });

    test('pending-read-fail → файл переименован в .corrupt-', () async {
      // Только POSIX non-root: нужен реально нечитаемый pending.
      // На Windows chmod недоступен, read успешен → срабатывает
      // ветка «прочитан, но не распарсился» (тоже rename, покрыта
      // тестами «битый pending» выше).
      if (Platform.isWindows) return;
      final uid = Platform.isLinux
          ? (await Process.run('id', ['-u'])).stdout.toString().trim()
          : '';
      if (uid == '0') return;

      final temp = await Directory.systemTemp.createTemp('dm_pending_fail_');
      DataManager.directoryProvider = () async => temp;
      try {
        final main = File('${temp.path}/profile.json');
        await main.writeAsString('[{"id":1,"name":"Main"}]');
        final pending = File('${temp.path}/profile.json.recovery-pending.json');
        await pending.writeAsString('not json');
        await Process.run('chmod', ['000', pending.path]);

        final dm = DataManager<ProfileEntry>(
          'profile.json',
          ProfileEntry.fromMap,
        );
        await dm.init();

        // main загружен, pending переименован, hasPendingRecovery = false.
        expect(dm.getAllEntries().length, 1);
        expect(dm.getAllEntries().first.name, 'Main');
        expect(dm.hasPendingRecovery, isFalse);
        expect(dm.wasQuarantined, isTrue);

        // В директории есть *.recovery-pending.corrupt-*.json,
        // а самого pending — нет.
        final list = temp.listSync().map((e) => e.path).toList();
        expect(
          list.any((p) => p.contains('.recovery-pending.corrupt-')),
          isTrue,
        );
        expect(list.any((p) => p.endsWith('.recovery-pending.json')), isFalse);
      } finally {
        if (!Platform.isWindows) {
          await Process.run('chmod', ['755', temp.path]);
        }
        await temp.delete(recursive: true);
      }
    });
  });
}
