import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/widgets/record_dynamics_chart.dart';

void main() {
  group('prChartDistance', () {
    test('порог 24 px считается по двум осям, а не только по X', () {
      expect(prChartDistance(const Offset(0, 0), const Offset(100, 0)), 100);
      // Та же X-полоса, но далеко по Y: промах.
      expect(prChartDistance(const Offset(0, 0), const Offset(0, 100)), 100);
      expect(
        prChartDistance(const Offset(0, 0), const Offset(10, 10)),
        closeTo(14.14, 0.01),
      );
    });
  });

  group('prChartBounds', () {
    test('обычный рост: запас 15% с обеих сторон', () {
      final bounds = prChartBounds([100, 110]);
      expect(bounds.minY, 98.5);
      expect(bounds.maxY, 111.5);
    });

    test('экстремальное конечное значение не даёт бесконечности', () {
      final bounds = prChartBounds([double.maxFinite, double.maxFinite - 1]);
      expect(bounds.maxY.isFinite, isTrue);
      expect(bounds.maxY, greaterThan(bounds.minY));
    });
  });
}
