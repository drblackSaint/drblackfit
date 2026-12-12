import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/utils/exchange/entities/category_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late CategorySheet sheet;
  const ctx = SheetResolveContext();

  setUp(() {
    sheet = CategorySheet();
  });

  test('sectionName = categories, importOrder = 10', () {
    expect(sheet.sectionName, 'categories');
    expect(sheet.importOrder, 10);
  });

  test('headers = [id, name, cardio]', () {
    expect(sheet.headers, ['id', 'name', 'cardio']);
  });

  test('toRow: cardio=1 → true', () {
    final row = sheet.toRow(
      CategoryEntry(id: 1, name: 'Спина', cardio: 0),
      ctx,
    );
    expect(row, ['1', 'Спина', 'false']);
  });

  test('toRow: cardio=1 → true', () {
    final row = sheet.toRow(
      CategoryEntry(id: 2, name: 'Кардио', cardio: 1),
      ctx,
    );
    expect(row, ['2', 'Кардио', 'true']);
  });

  test('fromRow: round-trip', () {
    final entry = sheet.fromRow(
      {'id': '5', 'name': 'Ноги', 'cardio': 'true'},
      ctx,
      2,
    );
    expect(entry.id, 5);
    expect(entry.name, 'Ноги');
    expect(entry.cardio, 1);
  });

  test('fromRow: cardio пустой → 0', () {
    final entry = sheet.fromRow(
      {'id': '5', 'name': 'Ноги', 'cardio': ''},
      ctx,
      2,
    );
    expect(entry.cardio, 0);
  });

  group('validateRow', () {
    test('валидная строка → []', () {
      final errors = sheet.validateRow(
        {'id': '1', 'name': 'Спина', 'cardio': 'false'},
        ctx,
        2,
      );
      expect(errors, isEmpty);
    });

    test('пустой name → error', () {
      final errors = sheet.validateRow(
        {'id': '1', 'name': '', 'cardio': 'false'},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('name'));
      expect(errors.first.isError, isTrue);
    });

    test('отрицательный id → error', () {
      final errors = sheet.validateRow(
        {'id': '-1', 'name': 'A', 'cardio': 'false'},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('id'));
    });

    test('невалидный id → error', () {
      final errors = sheet.validateRow(
        {'id': 'abc', 'name': 'A', 'cardio': 'false'},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
    });

    test('невалидный cardio → error', () {
      final errors = sheet.validateRow(
        {'id': '1', 'name': 'A', 'cardio': 'yes'},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('cardio'));
    });

    test('пустой cardio → валидно (дефолт false)', () {
      final errors = sheet.validateRow(
        {'id': '1', 'name': 'A', 'cardio': ''},
        ctx,
        2,
      );
      expect(errors, isEmpty);
    });
  });
}