import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/pr_format.dart';
import 'package:drblackfit/utils/pr_records.dart';

void main() {
  PrRecord record(PrMetric metric, double value) => PrRecord(
    exerciseId: 1,
    metric: metric,
    value: value,
    weight: 100,
    reps: 5,
    sets: 3,
    date: '2026-01-01',
    workoutEntryId: 1,
    order: 1,
  );

  test('форматы совпадают с карточками', () {
    expect(
      formatPrValue(PrMetric.oneRm, record(PrMetric.oneRm, 116.666)),
      '116.67 кг',
    );
    expect(
      formatPrValue(PrMetric.weight, record(PrMetric.weight, 100)),
      '100 кг × 5',
    );
    expect(
      formatPrValue(PrMetric.tonnage, record(PrMetric.tonnage, 1500)),
      '1500.0 кг',
    );
    expect(formatPrDate('2026-01-01'), '01.01.2026');
    expect(formatPrDate('not-a-date'), 'not-a-date');
  });
}
