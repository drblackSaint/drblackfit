import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/utils/exchange/entities/exercise_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late ExerciseSheet sheet;

  setUp(() {
    sheet = ExerciseSheet();
  });

  const ctx = SheetResolveContext(
    dbCategoryIds: {1, 2, 3},
    fileCategoryIds: {100},
  );

  test('sectionName / importOrder / headers', () {
    expect(sheet.sectionName, 'exercises');
    expect(sheet.importOrder, 20);
    expect(sheet.headers, ['id', 'name', 'category_id', 'category']);
  });

  test('toRow: category — имя из ctx', () {
    final ctxWithNames = SheetResolveContext(
      dbCategoryIds: {1},
      categoryNames: {1: 'Спина'},
    );
    final row = sheet.toRow(
      ExerciseEntry(id: 5, name: 'Тяга', categoryId: 1),
      ctxWithNames,
    );
    expect(row, ['5', 'Тяга', '1', 'Спина']);
  });

  test('toRow: категории нет в ctx → пустое имя', () {
    final row = sheet.toRow(
      ExerciseEntry(id: 5, name: 'Тяга', categoryId: 999),
      ctx,
    );
    expect(row, ['5', 'Тяга', '999', '']);
  });

  test('fromRow: category игнорируется (используется category_id)', () {
    final entry = sheet.fromRow(
      {
        'id': '5',
        'name': 'Тяга',
        'category_id': '1',
        'category': 'WrongName',
      },
      ctx,
      2,
    );
    expect(entry.id, 5);
    expect(entry.categoryId, 1);
    expect(entry.name, 'Тяга');
  });

  group('validateRow', () {
    test('валидная строка: category_id в DB → []', () {
      final errors = sheet.validateRow(
        {'id': '5', 'name': 'A', 'category_id': '1', 'category': ''},
        ctx,
        2,
      );
      expect(errors, isEmpty);
    });

    test('валидная строка: category_id в file → []', () {
      final errors = sheet.validateRow(
        {'id': '5', 'name': 'A', 'category_id': '100', 'category': ''},
        ctx,
        2,
      );
      expect(errors, isEmpty);
    });

    test('category_id=0 валидно', () {
      final errors = sheet.validateRow(
        {'id': '5', 'name': 'A', 'category_id': '0', 'category': ''},
        ctx,
        2,
      );
      expect(errors, isEmpty);
    });

    test('category_id не найден → error', () {
      final errors = sheet.validateRow(
        {'id': '5', 'name': 'A', 'category_id': '999', 'category': ''},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('category_id'));
    });

    test('пустой name → error', () {
      final errors = sheet.validateRow(
        {'id': '5', 'name': '', 'category_id': '0', 'category': ''},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
      expect(errors.first.message, contains('name'));
    });

    test('отрицательный category_id → error', () {
      final errors = sheet.validateRow(
        {'id': '5', 'name': 'A', 'category_id': '-1', 'category': ''},
        ctx,
        2,
      );
      expect(errors, hasLength(1));
    });
  });
}