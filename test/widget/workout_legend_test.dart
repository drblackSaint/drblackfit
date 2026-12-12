import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/workout_legend.dart';

void main() {
  testWidgets('силовая легенда: подходы, цель, 1ПМ, 5ПМ, тоннаж, рекорд',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: StrengthCardLegend()),
    ));

    expect(
      find.textContaining('3×10 | 50 кг', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('1ПМ', findRichText: true), findsOneWidget);
    expect(find.textContaining('5ПМ', findRichText: true), findsOneWidget);
    expect(find.textContaining('Тоннаж', findRichText: true), findsOneWidget);
    expect(find.textContaining('🏆', findRichText: true), findsOneWidget);
  });

  testWidgets('кардио легенда: интенсивность и длительность', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: CardioCardLegend()),
    ));

    expect(
      find.textContaining('Интенсивность 0–10', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('Длительность', findRichText: true),
      findsOneWidget,
    );
  });
}
