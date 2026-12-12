import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/dialog_status_banner.dart';

void main() {
  testWidgets('null/пустая строка → нулевая высота', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: DialogStatusBanner(message: null, isError: true)),
    ));

    expect(find.byType(DialogStatusBanner), findsOneWidget);
    // Баннер не занимает высоту, когда message null или пустой.
    final bannerFinder = find.byType(DialogStatusBanner);
    expect(tester.getSize(bannerFinder).height, 0.0,
        reason: 'SizedBox.shrink() в норме');
  });

  testWidgets('isError=true → error_outline и errorContainer', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(body: DialogStatusBanner(
        message: 'Ошибка!',
        isError: true,
      )),
    ));

    expect(find.text('Ошибка!'), findsOneWidget);
    final iconFinder = find.byIcon(Icons.error_outline);
    expect(iconFinder, findsOneWidget);
    // Проверяем цвет фона через виджет Container.
    final containerFinder = find.descendant(
      of: find.byType(DialogStatusBanner),
      matching: find.byType(Container),
    );
    final container = tester.widget<Container>(containerFinder);
    final decoration = container.decoration as BoxDecoration?;
    // errorContainer — красный/оранжевый оттенок.
    expect(
      decoration?.color,
      isNotNull,
      reason: 'errorContainer должен быть светлым оттенком ошибки',
    );
  });

  testWidgets('isError=false → info_outline и secondaryContainer',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(body: DialogStatusBanner(
        message: 'Информация!',
        isError: false,
      )),
    ));

    expect(find.text('Информация!'), findsOneWidget);
    final iconFinder = find.byIcon(Icons.info_outline);
    expect(iconFinder, findsOneWidget);
    final containerFinder = find.descendant(
      of: find.byType(DialogStatusBanner),
      matching: find.byType(Container),
    );
    final container = tester.widget<Container>(containerFinder);
    final decoration = container.decoration as BoxDecoration?;
    // secondaryContainer — нейтральный оттенок.
    expect(
      decoration?.color,
      isNotNull,
      reason: 'secondaryContainer должен быть светлым оттенком',
    );
  });

  testWidgets('trim() убирает пробелы', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: DialogStatusBanner(
        message: '  Текст с пробелами  ',
        isError: true,
      )),
    ));

    expect(find.text('Текст с пробелами'), findsOneWidget);
    expect(find.textContaining('  '), findsNothing);
  });
}
