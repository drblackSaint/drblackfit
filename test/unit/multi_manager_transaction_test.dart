import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/repositories/multi_manager_transaction.dart';

import '../support/store_fakes.dart';

CategoryEntry cat(int id, [String? name]) =>
    CategoryEntry(id: id, name: name ?? 'c$id');

void main() {
  group('MultiManagerTransaction', () {
    test('успешный body: без лишних записей, снимок очищен', () async {
      final a = StatefulRepository<CategoryEntry>(entries: [cat(1)]);
      final b = StatefulRepository<CategoryEntry>(entries: [cat(2)]);
      final tx = MultiManagerTransaction([a, b])..begin();

      final result = await tx.run(() async {
        await a.deleteAll([1]);
        await b.deleteAll([2]);
        return 42;
      });

      expect(result, 42);
      expect(a.getAllEntries(), isEmpty);
      expect(b.getAllEntries(), isEmpty);
      expect(a.writes, 1);
      expect(b.writes, 1);

      // Снимок очищен: повторный rollback ничего не делает и не пишет.
      expect(await tx.rollback(), isFalse);
      expect(a.writes, 1);
      expect(b.writes, 1);
      expect(a.getAllEntries(), isEmpty);
    });

    test('сбой на 2-м менеджере: все восстановлены, порядок обратный', () async {
      final log = <String>[];
      final a = StatefulRepository<CategoryEntry>(
        entries: [cat(1)],
        log: log,
        label: 'a',
      );
      final b = StatefulRepository<CategoryEntry>(
        entries: [cat(2)],
        failOnWrite: 1,
        log: log,
        label: 'b',
      );
      final c = StatefulRepository<CategoryEntry>(
        entries: [cat(3)],
        log: log,
        label: 'c',
      );
      final tx = MultiManagerTransaction([a, b, c])..begin();

      await expectLater(
        tx.run(() async {
          await a.deleteAll([1]);
          await b.deleteAll([2]);
          await c.deleteAll([3]);
        }),
        throwsA(isA<RepositoryIoException>()),
      );

      expect(a.getAllEntries().map((e) => e.id), [1]);
      expect(b.getAllEntries().map((e) => e.id), [2]);
      expect(c.getAllEntries().map((e) => e.id), [3]);

      // c не менялся → записи нет; откат b, затем a (обратный порядок).
      expect(log, [
        'a.deleteAll',
        'b.deleteAll',
        'b.insertAll',
        'a.insertAll',
      ]);
    });

    test('сбой до первой записи: откат ничего не пишет', () async {
      final log = <String>[];
      final a = StatefulRepository<CategoryEntry>(
        entries: [cat(1)],
        log: log,
        label: 'a',
      );
      final tx = MultiManagerTransaction([a])..begin();

      await expectLater(
        tx.run(() async => throw StateError('до записи')),
        throwsA(isA<StateError>()),
      );

      expect(log, isEmpty);
      expect(a.getAllEntries().map((e) => e.id), [1]);
    });

    test('restore: insert → update → delete', () async {
      final log = <String>[];
      final a = StatefulRepository<CategoryEntry>(
        entries: [cat(1), cat(2)],
        log: log,
        label: 'a',
      );
      final tx = MultiManagerTransaction([a])..begin();

      await a.deleteAll([1]);
      await a.updateAll({2: cat(2, 'changed')});
      await a.insertEntry(cat(3));

      expect(await tx.rollback(), isTrue);

      expect(log, [
        'a.deleteAll',
        'a.updateAll',
        'a.insertEntry',
        'a.insertAll',
        'a.updateAll',
        'a.deleteAll',
      ]);
      expect(a.getAllEntries().map((e) => e.id), unorderedEquals([1, 2]));
      expect(
        a.getAllEntries().firstWhere((e) => e.id == 2).name,
        'c2',
      );
    });
  });
}
