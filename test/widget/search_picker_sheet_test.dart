import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/search_picker_sheet.dart';

void main() {
  /// Открывает sheet в изолированном `MaterialApp`. Возвращает
  /// `Future<Object?>` — результат работы sheet'а (T / action / null).
  Future<Future<Object?>> openSheet(
    WidgetTester tester, {
    required List<String> items,
    String? selected,
    VoidCallback? onAdd,
    VoidCallback? onEdit,
  }) async {
    late BuildContext ctx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            ctx = context;
            return const Scaffold(body: SizedBox());
          },
        ),
      ),
    );
    final future = showSearchPickerSheet<String>(
      context: ctx,
      title: 'Выберите элемент',
      items: items,
      labelBuilder: (v) => v,
      selected: selected,
      onAdd: onAdd,
      onEdit: onEdit,
    );
    await tester.pumpAndSettle();
    return future;
  }

  testWidgets('открытие: видны title, поиск, все элементы', (tester) async {
    final future = await openSheet(tester, items: ['Alpha', 'Beta', 'Gamma']);

    expect(find.text('Выберите элемент'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    expect(find.text('Gamma'), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    expect(await future, isNull);
  });

  testWidgets('поиск «жим» фильтрует (case-insensitive)', (tester) async {
    final future = await openSheet(
      tester,
      items: ['Жим лёжа', 'Приседания', 'ЖИМ стоя'],
    );

    await tester.enterText(find.byType(TextField), 'жим');
    await tester.pumpAndSettle();

    expect(find.text('Жим лёжа'), findsOneWidget);
    expect(find.text('ЖИМ стоя'), findsOneWidget);
    expect(find.text('Приседания'), findsNothing);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('поиск «жим лежа» находит «Жим лёжа» (ё→е)', (tester) async {
    final future = await openSheet(
      tester,
      items: ['Жим лёжа', 'Приседания'],
    );

    await tester.enterText(find.byType(TextField), 'жим лежа');
    await tester.pumpAndSettle();

    expect(find.text('Жим лёжа'), findsOneWidget);
    expect(find.text('Приседания'), findsNothing);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('поиск «гантели» находит «Жим лёжа (гантели)» (contains)',
      (tester) async {
    final future = await openSheet(
      tester,
      items: ['Жим лёжа (гантели)', 'Приседания'],
    );

    await tester.enterText(find.byType(TextField), 'гантели');
    await tester.pumpAndSettle();

    expect(find.text('Жим лёжа (гантели)'), findsOneWidget);
    expect(find.text('Приседания'), findsNothing);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('пустой результат → «Ничего не найдено»', (tester) async {
    final future = await openSheet(tester, items: ['Alpha', 'Beta']);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pumpAndSettle();

    expect(find.text('Ничего не найдено'), findsOneWidget);
    expect(find.text('Alpha'), findsNothing);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('тап на элемент → возвращает T', (tester) async {
    final future = await openSheet(tester, items: ['Alpha', 'Beta', 'Gamma']);

    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();

    expect(await future, 'Beta');
  });

  testWidgets('«Отмена» → возвращает null', (tester) async {
    final future = await openSheet(tester, items: ['Alpha']);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    expect(await future, isNull);
  });

  testWidgets('«+» → SearchPickerAction.add', (tester) async {
    final future = await openSheet(
      tester,
      items: ['Alpha'],
      onAdd: () {},
    );

    await tester.tap(find.byTooltip('Добавить'));
    await tester.pumpAndSettle();

    expect(await future, SearchPickerAction.add);
  });

  testWidgets('«✎» при selected и onEdit → SearchPickerAction.edit',
      (tester) async {
    final future = await openSheet(
      tester,
      items: ['Alpha', 'Beta'],
      selected: 'Alpha',
      onEdit: () {},
    );

    await tester.tap(find.byTooltip('Редактировать'));
    await tester.pumpAndSettle();

    expect(await future, SearchPickerAction.edit);
  });

  testWidgets('«✎» при onEdit == null — disabled', (tester) async {
    final future = await openSheet(
      tester,
      items: ['Alpha'],
      selected: 'Alpha',
      onEdit: null,
    );

    final editBtn = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.edit),
        matching: find.byType(IconButton),
      ).first,
    );
    expect(editBtn.onPressed, isNull);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

    testWidgets('выбранный элемент в конце списка виден после открытия',
      (tester) async {
    final items = List.generate(
      30,
      (i) => 'Item ${i.toString().padLeft(2, '0')}',
    );
    final future = await openSheet(
      tester,
      items: items,
      selected: 'Item 29',
    );

    // Если скролл сработал, элемент в зоне hit-test.
    // Если нет — он за пределами viewport, hitTestable пуст.
    expect(find.text('Item 29').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('выбранный в середине списка — прокручен к верхней кромке',
      (tester) async {
    final items =
        List.generate(30, (i) => 'Item ${i.toString().padLeft(2, '0')}');
    final future =
        await openSheet(tester, items: items, selected: 'Item 15');

    expect(find.text('Item 15').hitTestable(), findsOneWidget);
    // Сосед тоже виден — скролл не «перепрыгнул» через элемент.
    expect(find.text('Item 16').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('выбранный первый — скролл остаётся на верху', (tester) async {
    final items =
        List.generate(30, (i) => 'Item ${i.toString().padLeft(2, '0')}');
    final future =
        await openSheet(tester, items: items, selected: 'Item 00');

    expect(find.text('Item 00').hitTestable(), findsOneWidget);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });

  testWidgets('selected == null — открытие без прокрутки', (tester) async {
    final items =
        List.generate(30, (i) => 'Item ${i.toString().padLeft(2, '0')}');
    final future = await openSheet(tester, items: items, selected: null);

    // Верхние элементы видны, нижние — за пределами viewport.
    expect(find.text('Item 00').hitTestable(), findsOneWidget);
    expect(find.text('Item 29').hitTestable(), findsNothing);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await future;
  });  
}