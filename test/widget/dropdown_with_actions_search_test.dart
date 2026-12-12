import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/dropdown_with_actions.dart';

const List<DropdownMenuItem<int>> _items = [
  DropdownMenuItem(value: 1, child: Text('Alpha')),
  DropdownMenuItem(value: 2, child: Text('Beta')),
  DropdownMenuItem(value: 3, child: Text('Gamma')),
];

const Map<int, String> _names = {1: 'Alpha', 2: 'Beta', 3: 'Gamma'};

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );

void main() {
  testWidgets('search == null → рендерится DropdownButtonFormField, sheet нет',
      (tester) async {
    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: _items,
        onChanged: (_) {},
      ),
    ));

    expect(find.byType(DropdownButtonFormField<int>), findsOneWidget);
    expect(find.byType(InputDecorator), findsOneWidget); // внутри dropdown
    expect(find.byType(TextField), findsNothing);

    // Тап не открывает sheet — TextField не появляется.
    await tester.tap(find.byType(DropdownButtonFormField<int>));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('search != null → рендерится InkWell+InputDecorator, тап открывает sheet',
      (tester) async {
    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: _items,
        onChanged: (_) {},
        search: const DropdownSearchConfig<int>(
          labelBuilder: _labelBuilder,
          title: 'Выбор',
        ),
      ),
    ));

    expect(find.byType(DropdownButtonFormField<int>), findsNothing);
    expect(find.byType(InputDecorator), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget); // отображается выбранное

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();

    expect(find.text('Выбор'), findsOneWidget); // заголовок sheet'а
    expect(find.byType(TextField), findsOneWidget); // поиск в sheet

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });

  testWidgets('выбор в sheet → onChanged с выбранным значением',
      (tester) async {
    int? picked;
    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: _items,
        onChanged: (v) => picked = v,
        search: const DropdownSearchConfig<int>(
          labelBuilder: _labelBuilder,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Beta'));
    await tester.pumpAndSettle();

    expect(picked, 2);
  });

  testWidgets('«+» в sheet → onAdd вызван', (tester) async {
    var addCalled = false;
    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: _items,
        onChanged: (_) {},
        onAdd: () async {
          addCalled = true;
        },
        search: const DropdownSearchConfig<int>(
          labelBuilder: _labelBuilder,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Добавить'));
    await tester.pumpAndSettle();

    expect(addCalled, isTrue);
  });

  testWidgets('«✎» в sheet → onEdit вызван', (tester) async {
    var editCalled = false;
    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: _items,
        onChanged: (_) {},
        onEdit: () async {
          editCalled = true;
        },
        search: const DropdownSearchConfig<int>(
          labelBuilder: _labelBuilder,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Редактировать'));
    await tester.pumpAndSettle();

    expect(editCalled, isTrue);
  });

  testWidgets('«Отмена» в sheet → onChanged не вызван', (tester) async {
    int? picked;
    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: _items,
        onChanged: (v) => picked = v,
        search: const DropdownSearchConfig<int>(
          labelBuilder: _labelBuilder,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();

    expect(picked, isNull);
  });

  // ==================== Сортировка ====================

  testWidgets('non-search: элементы сортируются по Text, null — сверху',
      (tester) async {
    final items = <DropdownMenuItem<int?>>[
      const DropdownMenuItem<int?>(value: null, child: Text('Без категории')),
      const DropdownMenuItem<int?>(value: 1, child: Text('Яблоко')),
      const DropdownMenuItem<int?>(value: 2, child: Text('Ёлка')),
      const DropdownMenuItem<int?>(value: 3, child: Text('Абрикос')),
    ];

    await tester.pumpWidget(_wrap(
      DropdownWithActions<int?>(
        label: 'X',
        value: null,
        items: items,
        onChanged: (_) {},
      ),
    ));

    final dropdown = tester.widget<DropdownButton<int?>>(
      find.byType(DropdownButton<int?>),
    );
    final labels =
        dropdown.items!.map((i) => (i.child as Text).data).toList();
    expect(labels, ['Без категории', 'Абрикос', 'Ёлка', 'Яблоко']);
  });

  testWidgets('non-search: регистр и ё не влияют на порядок',
      (tester) async {
    final items = <DropdownMenuItem<int>>[
      const DropdownMenuItem(value: 1, child: Text('яблоко')),
      const DropdownMenuItem(value: 2, child: Text('Ёлка')),
      const DropdownMenuItem(value: 3, child: Text('Абрикос')),
    ];

    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: items,
        onChanged: (_) {},
      ),
    ));

    final dropdown = tester.widget<DropdownButton<int>>(
      find.byType(DropdownButton<int>),
    );
    final labels =
        dropdown.items!.map((i) => (i.child as Text).data).toList();
    // «ёлка» → «елка» < «яблоко», «абрикос» < «елка».
    expect(labels, ['Абрикос', 'Ёлка', 'яблоко']);
  });

  testWidgets('search sheet: элементы сортируются по labelBuilder',
      (tester) async {
    final items = <DropdownMenuItem<int>>[
      const DropdownMenuItem(value: 1, child: Text('Яблоко')),
      const DropdownMenuItem(value: 2, child: Text('Ёлка')),
      const DropdownMenuItem(value: 3, child: Text('Абрикос')),
    ];
    const names = {1: 'Яблоко', 2: 'Ёлка', 3: 'Абрикос'};

    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: items,
        onChanged: (_) {},
        search: DropdownSearchConfig<int>(
          labelBuilder: (v) => names[v]!,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();

    final tiles =
        tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    final titles = tiles.map((t) => (t.title as Text).data).toList();
    expect(titles, ['Абрикос', 'Ёлка', 'Яблоко']);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });

  testWidgets('search sheet: фильтрация сохраняет отсортированный порядок',
      (tester) async {
    final items = <DropdownMenuItem<int>>[
      const DropdownMenuItem(value: 1, child: Text('Яблоко')),
      const DropdownMenuItem(value: 2, child: Text('Ягодный микс')),
      const DropdownMenuItem(value: 3, child: Text('Абрикос')),
      const DropdownMenuItem(value: 4, child: Text('Банан')),
    ];
    const names = {
      1: 'Яблоко',
      2: 'Ягодный микс',
      3: 'Абрикос',
      4: 'Банан',
    };

    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: items,
        onChanged: (_) {},
        search: DropdownSearchConfig<int>(
          labelBuilder: (v) => names[v]!,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();

    // До фильтра: Абрикос, Банан, Яблоко, Ягодный микс.
    // После фильтра «я»: Яблоко, Ягодный микс (порядок сохранён).
    await tester.enterText(find.byType(TextField), 'я');
    await tester.pumpAndSettle();

    final tiles =
        tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    final titles = tiles.map((t) => (t.title as Text).data).toList();
    expect(titles, ['Яблоко', 'Ягодный микс']);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });

  testWidgets('search sheet: ё не уезжает в конец',
      (tester) async {
    final items = <DropdownMenuItem<int>>[
      const DropdownMenuItem(value: 1, child: Text('Яблоко')),
      const DropdownMenuItem(value: 2, child: Text('Ёлка')),
      const DropdownMenuItem(value: 3, child: Text('Ежевика')),
    ];
    const names = {1: 'Яблоко', 2: 'Ёлка', 3: 'Ежевика'};

    await tester.pumpWidget(_wrap(
      DropdownWithActions<int>(
        label: 'X',
        value: 1,
        items: items,
        onChanged: (_) {},
        search: DropdownSearchConfig<int>(
          labelBuilder: (v) => names[v]!,
          title: 'Выбор',
        ),
      ),
    ));

    await tester.tap(find.byType(InputDecorator));
    await tester.pumpAndSettle();

    final tiles =
        tester.widgetList<ListTile>(find.byType(ListTile)).toList();
    final titles = tiles.map((t) => (t.title as Text).data).toList();
    // Без нормализации «Ёлка» (U+0451) была бы после «Яблоко» (U+044F).
    expect(titles, ['Ежевика', 'Ёлка', 'Яблоко']);

    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
  });
}

String _labelBuilder(int v) => _names[v] ?? '?';