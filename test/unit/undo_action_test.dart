import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/utils/undo_action.dart';

void main() {
  group('UndoAction', () {
    test('execute вызывает onRestore для каждого элемента по порядку',
        () async {
      final calls = <int>[];
      final action = UndoAction<int>(
        items: [1, 2, 3],
        message: 'test',
        onRestore: (item) async => calls.add(item),
        onRefresh: () async {},
      );

      await action.execute();

      expect(calls, [1, 2, 3]);
    });

    test('execute вызывает onRefresh ровно один раз после onRestore',
        () async {
      var restoreCount = 0;
      var refreshCount = 0;
      final action = UndoAction<int>(
        items: [1, 2],
        message: 'test',
        onRestore: (_) async => restoreCount++,
        onRefresh: () async {
          // К моменту refresh все restore уже должны быть выполнены.
          expect(restoreCount, 2);
          refreshCount++;
        },
      );

      await action.execute();

      expect(restoreCount, 2);
      expect(refreshCount, 1);
    });

    test('execute пробрасывает исключение из onRestore', () async {
      final action = UndoAction<int>(
        items: [1, 2],
        message: 'test',
        onRestore: (item) async {
          if (item == 2) throw StateError('boom');
        },
        onRefresh: () async {},
      );

      await expectLater(action.execute(), throwsA(isA<StateError>()));
    });

    test('execute с пустым items только вызывает onRefresh', () async {
      var refreshCount = 0;
      final action = UndoAction<int>(
        items: const [],
        message: 'empty',
        onRestore: (_) async {},
        onRefresh: () async => refreshCount++,
      );

      await action.execute();

      expect(refreshCount, 1);
    });

    test('message доступен через интерфейс UndoableAction', () {
      final UndoableAction action = UndoAction<int>(
        items: [1],
        message: 'Custom message',
        onRestore: (_) async {},
        onRefresh: () async {},
      );

      expect(action.message, 'Custom message');
    });
  });
}