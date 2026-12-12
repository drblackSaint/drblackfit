import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/measurement_category_entry.dart';
import 'package:drblackfit/utils/exchange/entities/measurement_category_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late MeasurementCategorySheet sheet;
  const ctx = SheetResolveContext();

  setUp(() {
    sheet = MeasurementCategorySheet();
  });

  test('sectionName / importOrder / headers', () {
    expect(sheet.sectionName, 'measurement_categories');
    expect(sheet.importOrder, 10);
    expect(sheet.headers, ['id', 'name', 'target_value']);
  });

  test('toRow: targetValue 52.5 → "52,5"', () {
    final row = sheet.toRow(
      MeasurementCategoryEntry(id: 1, name: 'Талия', targetValue: 52.5),
      ctx,
    );
    expect(row, ['1', 'Талия', '52,5']);
  });

  test('toRow: targetValue 0.0 → "0"', () {
    final row = sheet.toRow(
      MeasurementCategoryEntry(id: 1, name: 'Талия'),
      ctx,
    );
    expect(row, ['1', 'Талия', '0']);
  });

  test('fromRow: round-trip', () {
    final entry = sheet.fromRow(
      {'id': '3', 'name': 'Талия', 'target_value': '52,5'},
      ctx,
      2,
    );
    expect(entry.id, 3);
    expect(entry.targetValue, 52.5);
  });

  test('fromRow: пустой target_value → 0.0', () {
    final entry = sheet.fromRow(
      {'id': '3', 'name': 'Талия', 'target_value': ''},
      ctx,
      2,
    );
    expect(entry.targetValue, 0.0);
  });

  test('отрицательный target_value → error', () {
    final errors = sheet.validateRow(
      {'id': '1', 'name': 'A', 'target_value': '-5'},
      ctx,
      2,
    );
    expect(errors, hasLength(1));
    expect(errors.first.message, contains('target_value'));
  });

  test('невалидный target_value → error', () {
    final errors = sheet.validateRow(
      {'id': '1', 'name': 'A', 'target_value': 'abc'},
      ctx,
      2,
    );
    expect(errors, hasLength(1));
  });
}