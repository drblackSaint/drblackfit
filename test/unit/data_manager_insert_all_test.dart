import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';

void main() {
  late Directory tempDir;
  late DataManager<ProfileEntry> dm;

  setUp(() async {
    DataManager.saveDataCallCount = 0;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_insert_all_');
    DataManager.directoryProvider = () async => tempDir;
    dm = DataManager<ProfileEntry>('profile.json', ProfileEntry.fromMap);
    await dm.init();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  /// Засеять DM существующими id, чтобы `_nextId` соответствовал плану.
  Future<void> seed({required int nextIdStart}) async {
    if (nextIdStart <= 1) return;
    // Кладём запись с id = nextIdStart - 1, чтобы _nextId стал nextIdStart.
    await dm.insertEntry(ProfileEntry(id: nextIdStart - 1, name: 'seed'));
    expect(dm.getAllEntries().last.id, nextIdStart - 1);
  }

  group('контракт A–E §5.3', () {
    test('[] → no-op, _nextId не меняется, saveData не растёт', () async {
      await seed(nextIdStart: 50);
      final savesBefore = DataManager.saveDataCallCount;
      await dm.insertAll([]);
      expect(DataManager.saveDataCallCount, savesBefore);
      // Следующий addEntry даёт 50.
      final next = await dm.addEntry(ProfileEntry(id: 0, name: 'x'));
      expect(next, 50);
    });

    test('[id=0, id=0] @ _nextId=50 → [50, 51], одна запись', () async {
      await seed(nextIdStart: 50);
      final savesBefore = DataManager.saveDataCallCount;

      final a = ProfileEntry(id: 0, name: 'A');
      final b = ProfileEntry(id: 0, name: 'B');
      await dm.insertAll([a, b]);

      expect(a.id, 50);
      expect(b.id, 51);
      expect(DataManager.saveDataCallCount, savesBefore + 1);

      final next = await dm.addEntry(ProfileEntry(id: 0, name: 'C'));
      expect(next, 52);
    });

    test(
        '[id=0, id=100, id=0] @ _nextId=50 → id=[101, 100, 102], '
        '_nextId=103 (в плане A–E §5.4 для этого случая указано 102 — '
        'опечатка: 102 занят, следующий свободный = 103)',
        () async {
      await seed(nextIdStart: 50);

      final a = ProfileEntry(id: 0, name: 'A');
      final b = ProfileEntry(id: 100, name: 'B');
      final c = ProfileEntry(id: 0, name: 'C');
      await dm.insertAll([a, b, c]);

      expect(a.id, 101);
      expect(b.id, 100);
      expect(c.id, 102);

      final next = await dm.addEntry(ProfileEntry(id: 0, name: 'D'));
      expect(next, 103);
    });

    test('[id=100, id=0] @ _nextId=200 → id=[100, 200]', () async {
      await seed(nextIdStart: 200);

      final a = ProfileEntry(id: 100, name: 'A');
      final b = ProfileEntry(id: 0, name: 'B');
      await dm.insertAll([a, b]);

      expect(a.id, 100);
      expect(b.id, 200);

      final next = await dm.addEntry(ProfileEntry(id: 0, name: 'C'));
      expect(next, 201);
    });

    test('[id=100, id=100] → ArgumentError (дубликат в batch)', () async {
      await seed(nextIdStart: 50);
      final savesBefore = DataManager.saveDataCallCount;

      expect(
        () => dm.insertAll([
          ProfileEntry(id: 100, name: 'A'),
          ProfileEntry(id: 100, name: 'B'),
        ]),
        throwsArgumentError,
      );
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('id=50 при существующем id=50 → ArgumentError', () async {
      await seed(nextIdStart: 50); // запись с id=49, _nextId=50
      await dm.insertEntry(ProfileEntry(id: 50, name: 'existing'));
      final savesBefore = DataManager.saveDataCallCount;

      expect(
        () => dm.insertAll([ProfileEntry(id: 50, name: 'collision')]),
        throwsArgumentError,
      );
      expect(DataManager.saveDataCallCount, savesBefore);
    });

    test('[id=0, id=0, id=0] @ _nextId=10 → [10, 11, 12]', () async {
      await seed(nextIdStart: 10);

      final a = ProfileEntry(id: 0, name: 'A');
      final b = ProfileEntry(id: 0, name: 'B');
      final c = ProfileEntry(id: 0, name: 'C');
      await dm.insertAll([a, b, c]);

      expect(a.id, 10);
      expect(b.id, 11);
      expect(c.id, 12);

      final next = await dm.addEntry(ProfileEntry(id: 0, name: 'D'));
      expect(next, 13);
    });

    test('порядок в _entries = порядку входа (mix with/without id)',
        () async {
      await seed(nextIdStart: 50);
      await dm.insertAll([
        ProfileEntry(id: 0, name: 'A'), // → 50
        ProfileEntry(id: 100, name: 'B'), // 100
        ProfileEntry(id: 0, name: 'C'), // → 101
      ]);

      final names =
          dm.getAllEntries().where((e) => e.name != 'seed').map((e) => e.name).toList();
      expect(names, ['A', 'B', 'C']);
    });
  });

  group('persistChanges / совместимость с остальными batch-операциями', () {
    test('insertAll пишет файл ровно один раз', () async {
      await seed(nextIdStart: 1);
      final savesBefore = DataManager.saveDataCallCount;
      await dm.insertAll([
        ProfileEntry(id: 0, name: 'A'),
        ProfileEntry(id: 0, name: 'B'),
        ProfileEntry(id: 100, name: 'C'),
      ]);
      expect(DataManager.saveDataCallCount, savesBefore + 1);
    });

    test('persistChanges = false → файл не пишется, id всё равно присваиваются',
        () async {
      DataManager.persistChanges = false;
      final a = ProfileEntry(id: 0, name: 'A');
      await dm.insertAll([a]);
      expect(a.id, 1);
      expect(
        await File('${tempDir.path}/profile.json').exists(),
        isFalse,
      );
    });
  });

  group('next batch после insertAll', () {
    test('addAll после insertAll продолжает нумерацию', () async {
      await dm.insertAll([
        ProfileEntry(id: 0, name: 'A'), // 1
        ProfileEntry(id: 0, name: 'B'), // 2
      ]);
      final ids = await dm.addAll([
        ProfileEntry(id: 0, name: 'C'),
        ProfileEntry(id: 0, name: 'D'),
      ]);
      expect(ids, [3, 4]);
    });
  });
}