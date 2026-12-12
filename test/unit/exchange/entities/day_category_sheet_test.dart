import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/day_category_entry.dart';
import 'package:drblackfit/utils/exchange/entities/day_category_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late DayCategorySheet sheet;
  const ctx = SheetResolveContext();

  setUp(() {
    sheet = DayCategorySheet();
  });

  test('sectionName / importOrder / headers', () {
    expect(sheet.sectionName, 'day_categories');
    expect(sheet.importOrder, 10);
    expect(sheet.headers, ['id', 'name']);
  });

  test('toRow / fromRow round-trip', () {
    final row = sheet.toRow(DayCategoryEntry(id: 3, name: 'Push'), ctx);
    expect(row, ['3', 'Push']);
    final entry = sheet.fromRow({'id': '3', 'name': 'Push'}, ctx, 2);
    expect(entry.id, 3);
    expect(entry.name, 'Push');
  });

  test('пустой name валиден', () {
    final errors = sheet.validateRow({'id': '1', 'name': ''}, ctx, 2);
    expect(errors, isEmpty);
  });

  test('отрицательный id → error', () {
    final errors = sheet.validateRow({'id': '-1', 'name': 'A'}, ctx, 2);
    expect(errors, hasLength(1));
  });
}