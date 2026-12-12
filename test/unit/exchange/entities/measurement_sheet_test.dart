import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/measurement_entry.dart';
import 'package:drblackfit/utils/exchange/entities/measurement_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late MeasurementSheet sheet;

  setUp(() {
    sheet = MeasurementSheet();
  });

  const ctx = SheetResolveContext(
    dbMeasurementCategoryIds: {1, 2},
    measurementCategoryNames: {1: 'Талия'},
    currentProfileName: 'Основной',
  );

  MeasurementEntry sample() => MeasurementEntry(
        id: 1,
        categoryId: 1,
        value: 82.5,
        date: '2026-10-29',
      );

  test('sectionName / importOrder / headers', () {
    expect(sheet.sectionName, 'measurements');
    expect(sheet.importOrder, 50);
    expect(sheet.headers, contains('measurement_category_id'));
    expect(sheet.headers, contains('category'));
    expect(sheet.headers, contains('profile'));
  });

  test('toRow: полный набор', () {
    final row = sheet.toRow(sample(), ctx);
    expect(row[0], '1');
    expect(row[1], '29.10.2026');
    expect(row[2], '1');
    expect(row[3], 'Талия');
    expect(row[4], '82,5');
    expect(row[5], '');
    expect(row[6], 'Основной');
  });

  test('fromRow: пустой comment → null', () {
    final map = <String, String>{
      'id': '1',
      'date': '29.10.2026',
      'measurement_category_id': '1',
      'category': '',
      'value': '82,5',
      'comment': '',
      'profile': 'Основной',
    };
    final restored = sheet.fromRow(map, ctx, 2);
    expect(restored.value, 82.5);
    expect(restored.comment, isNull);
    expect(restored.profileId, -1);
  });

  test('fromRow: непустой comment', () {
    final map = <String, String>{
      'id': '1',
      'date': '29.10.2026',
      'measurement_category_id': '1',
      'category': '',
      'value': '82,5',
      'comment': 'утром',
      'profile': 'Основной',
    };
    expect(sheet.fromRow(map, ctx, 2).comment, 'утром');
  });

  test('category_id не найден → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(), ctx)[i],
    };
    map['measurement_category_id'] = '999';
    final errors = sheet.validateRow(map, ctx, 2);
    expect(errors.any((e) => e.message.contains('measurement_category_id=999')),
        isTrue);
  });

  test('отрицательный value → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(), ctx)[i],
    };
    map['value'] = '-5';
    final errors = sheet.validateRow(map, ctx, 2);
    expect(errors.any((e) => e.message.contains('value')), isTrue);
  });

  test('чужой profile → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(), ctx)[i],
    };
    map['profile'] = 'Другой';
    expect(sheet.validateRow(map, ctx, 2).any((e) => e.message.contains('profile')),
        isTrue);
  });
}