import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/utils/delete_controller.dart';

void main() {
  group('DeleteController', () {
    Widget wrap(Widget child) => MaterialApp(
          home: Scaffold(body: child),
        );

    Future<BuildContext> pumpAndGetContext(WidgetTester tester) async {
      late BuildContext ctx;
      await tester.pumpWidget(wrap(Builder(builder: (context) {
        ctx = context;
        return const SizedBox();
      })));
      return ctx;
    }

    Future<void> drainSnackBarTimers(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    }

    testWidgets('при пустом items возвращает false и не показывает диалог',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async => calls.add('delete:$i'),
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
      );

      final ok = await controller.delete(
        items: const [],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено',
      );
      await tester.pumpAndSettle();

      expect(ok, isFalse);
      expect(calls, isEmpty);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('отмена в диалоге: ничего не удаляется, возврат false',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async => calls.add('delete:$i'),
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
      );

      final future = controller.delete(
        items: [1],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено',
      );
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();

      final ok = await future;
      expect(ok, isFalse);
      expect(calls, isEmpty);
    });

    testWidgets(
        'подтверждение: вызывает deleteOne для каждого, затем refresh, '
        'затем показывает Undo', (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async => calls.add('delete:$i'),
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
      );

      final future = controller.delete(
        items: [1, 2, 3],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено: 3',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      final ok = await future;
      expect(ok, isTrue);
      expect(calls, ['delete:1', 'delete:2', 'delete:3', 'refresh']);
      expect(find.text('Удалено: 3'), findsOneWidget);
      expect(find.text('Отменить'), findsOneWidget);
      await drainSnackBarTimers(tester);
    });

    testWidgets('с withUndo: false — SnackBar не показывается',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async => calls.add('delete:$i'),
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
      );

      final future = controller.delete(
        items: [1],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено',
        withUndo: false,
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      final ok = await future;
      expect(ok, isTrue);
      expect(calls, ['delete:1', 'refresh']);
      expect(find.text('Отменить'), findsNothing);
    });

    testWidgets('нажатие «Отменить» восстанавливает удалённые элементы',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async => calls.add('delete:$i'),
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
      );

      final future = controller.delete(
        items: [1, 2],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено: 2',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      await future;

      calls.clear();

      await tester.tap(find.text('Отменить'));
      await tester.pumpAndSettle();

      expect(calls, ['restore:1', 'restore:2', 'refresh']);

      await drainSnackBarTimers(tester);
    });

    testWidgets('bulkDelete используется вместо N × deleteOne',
        (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async => calls.add('delete:$i'),
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
        bulkDelete: (items) async =>
            calls.add('bulkDelete:${items.join(",")}'),
      );

      final future = controller.delete(
        items: [1, 2, 3],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено: 3',
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();
      final ok = await future;

      expect(ok, isTrue);
      expect(calls, ['bulkDelete:1,2,3', 'refresh']);
      await drainSnackBarTimers(tester);
    });

    testWidgets(
        'partial delete: ошибка на 2-м из 3 — 1 удалён, 3 не тронут, '
        'возврат false', (tester) async {
      final ctx = await pumpAndGetContext(tester);
      final calls = <String>[];

      final controller = DeleteController<int>(
        context: ctx,
        deleteOne: (i) async {
          calls.add('delete:$i');
          if (i == 2) {
            throw const RepositoryIoException(
              fileName: 'x.json',
              operation: 'save',
            );
          }
        },
        restoreOne: (i) async => calls.add('restore:$i'),
        refresh: () async => calls.add('refresh'),
      );

      final future = controller.delete(
        items: [1, 2, 3],
        title: 'Удалить?',
        content: 'Текст',
        successMessage: 'Удалено: 3',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Удалить'));
      await tester.pumpAndSettle();

      final ok = await future;
      expect(ok, isFalse);
      // partial delete: 3-й элемент не тронут, refresh не вызывался,
      // Undo не показан.
      expect(calls, ['delete:1', 'delete:2']);
      expect(find.textContaining('Проблема с диском'), findsOneWidget);
      expect(find.text('Отменить'), findsNothing);

      await drainSnackBarTimers(tester);
    });
    
  });
}