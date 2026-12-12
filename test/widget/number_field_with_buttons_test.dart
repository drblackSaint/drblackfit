import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/widgets/number_field_with_buttons.dart';

void main() {
  testWidgets('«+» с курсором в середине сохраняет позицию',
      (tester) async {
    final controller = TextEditingController(text: '50.5');
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberFieldWithButtons(
          controller: controller,
          label: 'Вес',
          isDecimal: true,
          step: 1,
          min: 0,
          onChanged: (_) {},
        ),
      ),
    ));

    controller.selection = const TextSelection.collapsed(offset: 2);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();

    expect(controller.text, '51.5');
    expect(controller.selection.baseOffset, 2);
  });

  testWidgets('«+» без валидной selection ставит курсор в конец',
      (tester) async {
    final controller = TextEditingController(text: '5');
    addTearDown(controller.dispose);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: NumberFieldWithButtons(
          controller: controller,
          label: 'Повторы',
          step: 1,
          onChanged: (_) {},
        ),
      ),
    ));

    await tester.tap(find.byIcon(Icons.add));
    await tester.pump();

    expect(controller.text, '6');
    expect(controller.selection.baseOffset, 1);
  });
}
