import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/utils/exchange/entities/workout_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late WorkoutSheet sheet;

  setUp(() {
    sheet = WorkoutSheet();
  });

  const ctx = SheetResolveContext(
    dbExerciseIds: {10, 20},
    dbCategoryIds: {1},
    exerciseIdToCategoryId: {10: 1, 20: 1},
    categoryIdToCardio: {1: false},
    exerciseNames: {10: 'Жим'},
    categoryNames: {1: 'Грудь'},
    currentProfileName: 'Основной',
  );

  WorkoutEntry sample({
    int id = 1,
    int exerciseId = 10,
    int sets = 3,
  }) =>
      WorkoutEntry(
        id: id,
        date: '2026-10-29',
        exerciseId: exerciseId,
        sets: sets,
        reps: 8,
        weight: 50.5,
      );

  test('sectionName / importOrder / headers', () {
    expect(sheet.sectionName, 'workouts');
    expect(sheet.importOrder, 40);
    expect(sheet.headers, contains('exercise_id'));
    expect(sheet.headers, contains('category'));
    expect(sheet.headers, contains('profile'));
    // Решение 6 плана: колонки прогресса по подходам в exchange нет.
    expect(sheet.headers, isNot(contains('completed_sets')));
    expect(sheet.headers, isNot(contains('completedSets')));
  });

  test('toRow: полный набор полей', () {
    final row = sheet.toRow(sample(), ctx);
    expect(row[0], '1'); // id
    expect(row[1], '29.10.2026'); // date
    expect(row[2], '10'); // exercise_id
    expect(row[3], 'Жим'); // exercise
    expect(row[4], 'Грудь'); // category
    expect(row[5], '3'); // sets
    expect(row[6], '8'); // reps
    expect(row[7], '50,5'); // weight
    expect(row[16], 'Основной'); // profile
  });

  test('fromRow: round-trip', () {
    final original = sample();
    final row = sheet.toRow(original, ctx);
    final map = <String, String>{};
    for (var i = 0; i < sheet.headers.length; i++) {
      map[sheet.headers[i]] = row[i];
    }
    final restored = sheet.fromRow(map, ctx, 2);
    expect(restored.date, original.date);
    expect(restored.exerciseId, original.exerciseId);
    expect(restored.weight, original.weight);
    expect(restored.profileId, -1);
  });

  test('cardio-мисматч: силовые поля на кардио → error', () {
    const cardioCtx = SheetResolveContext(
      dbExerciseIds: {10},
      dbCategoryIds: {1},
      exerciseIdToCategoryId: {10: 1},
      categoryIdToCardio: {1: true}, // кардио!
      currentProfileName: 'Основной',
    );
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(sets: 3), ctx)[i],
    };
    map['exercise_id'] = '10';
    map['sets'] = '3'; // силовое поле > 0 на кардио
    final errors = sheet.validateRow(map, cardioCtx, 2);
    expect(errors.any((e) => e.message.contains('кардио')), isTrue);
  });

  test('cardio с нулевыми силовыми полями → валидно', () {
    const cardioCtx = SheetResolveContext(
      dbExerciseIds: {10},
      exerciseIdToCategoryId: {10: 1},
      categoryIdToCardio: {1: true},
      currentProfileName: 'Основной',
    );
    final map = <String, String>{
      'id': '1',
      'date': '29.10.2026',
      'exercise_id': '10',
      'exercise': '',
      'category': '',
      'sets': '0',
      'reps': '0',
      'weight': '0',
      'target_weight': '0',
      'intensity': '5',
      'duration': '30',
      'calories': '0',
      'is_extra': 'false',
      'is_exec': 'false',
      'order': '1',
      'comment': '',
      'profile': 'Основной',
    };
    expect(sheet.validateRow(map, cardioCtx, 2), isEmpty);
  });

  test('чужой profile → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(), ctx)[i],
    };
    map['profile'] = 'Другой';
    final errors = sheet.validateRow(map, ctx, 2);
    expect(errors.any((e) => e.message.contains('profile')), isTrue);
  });

  test('exercise_id не найден → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(exerciseId: 999), ctx)[i],
    };
    map['exercise_id'] = '999';
    final errors = sheet.validateRow(map, ctx, 2);
    expect(errors.any((e) => e.message.contains('exercise_id=999')), isTrue);
  });

  test('order < 1 → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(), ctx)[i],
    };
    map['order'] = '0';
    final errors = sheet.validateRow(map, ctx, 2);
    expect(errors.any((e) => e.message.contains('order')), isTrue);
  });

  test('невалидный date → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRow(sample(), ctx)[i],
    };
    map['date'] = 'garbage';
    final errors = sheet.validateRow(map, ctx, 2);
    expect(errors.any((e) => e.message.contains('date')), isTrue);
  });

  // ---- P2-1: validateRow не бросает SheetParseException ----

  const cardioCtx = SheetResolveContext(
    dbExerciseIds: {10},
    dbCategoryIds: {1},
    exerciseIdToCategoryId: {10: 1},
    categoryIdToCardio: {1: true}, // кардио
    currentProfileName: 'Основной',
  );

  Map<String, String> rowMap({Map<String, String> overrides = const {}}) {
    final map = <String, String>{
      'id': '1',
      'date': '29.10.2026',
      'exercise_id': '10',
      'exercise': 'Жим',
      'category': 'Грудь',
      'sets': '3',
      'reps': '8',
      'weight': '50,5',
      'target_weight': '0',
      'intensity': '0',
      'duration': '0',
      'calories': '0',
      'is_extra': 'false',
      'is_exec': 'false',
      'order': '1',
      'comment': '',
      'profile': 'Основной',
    };
    map.addAll(overrides);
    return map;
  }

  test('A: cardio + sets="abc" → ImportError с rowNumber, не бросает',
      () {
    List<ImportError>? errors;
    expect(
      () => errors = sheet.validateRow(
        rowMap(overrides: {'sets': 'abc'}),
        cardioCtx,
        7,
      ),
      returnsNormally,
    );
    expect(errors!.any((e) => e.message.contains('sets')), isTrue);
    expect(errors!.any((e) => e.rowNumber == 7), isTrue);
    // Cardio-ошибку не дублируем: строка уже невалидна по числу.
    expect(errors!.any((e) => e.message.contains('кардио')), isFalse);
  });

  test('B: cardio + weight="1,5" — запятая парсится, cardio-ошибка одна',
      () {
    final errors = sheet.validateRow(
      rowMap(overrides: {'sets': '0', 'reps': '0', 'weight': '1,5'}),
      cardioCtx,
      2,
    );
    expect(errors.where((e) => e.message.contains('кардио')).length, 1);
  });

  test('I: cardio + sets="1e999" и weight="1e999" → ImportError, не бросает',
      () {
    for (final field in ['sets', 'weight']) {
      List<ImportError>? errors;
      expect(
        () => errors = sheet.validateRow(
          rowMap(overrides: {field: '1e999'}),
          cardioCtx,
          3,
        ),
        returnsNormally,
      );
      expect(errors!.any((e) => e.message.contains(field)), isTrue);
    }
  });

  test('J: 1e20 / 1e300 / maxInt → ImportError, не бросает', () {
    final cases = <String, String>{
      'sets': '1e20',
      'id': '1e20',
      'weight': '1e300',
    };
    cases.forEach((field, value) {
      List<ImportError>? errors;
      expect(
        () => errors = sheet.validateRow(
          rowMap(overrides: {field: value}),
          ctx,
          4,
        ),
        returnsNormally,
        reason: '$field=$value',
      );
      expect(errors!.any((e) => e.message.contains(field)), isTrue,
          reason: '$field=$value');
    });

    final errors = sheet.validateRow(
      rowMap(overrides: {'id': '9223372036854775807'}),
      ctx,
      4,
    );
    expect(errors.any((e) => e.message.contains('id')), isTrue);
  });

  // ---- Прогресс по подходам при импорте (§ 3.6 плана) ----
  //
  // Колонки `completed_sets` нет: файл — источник истины для `is_exec`,
  // а прогресс существующей записи берётся из БД (`ctx.dbWorkoutById`) и
  // сохраняется только в совместимом состоянии.

  WorkoutEntry dbEntry({
    int id = 1,
    int sets = 3,
    int completedSets = 0,
    bool isExec = false,
  }) =>
      WorkoutEntry(
        id: id,
        date: '2026-10-29',
        exerciseId: 10,
        sets: sets,
        reps: 8,
        weight: 50.5,
        isExec: isExec,
        completedSets: completedSets,
        order: 1,
      );

  SheetResolveContext ctxWith(Map<int, WorkoutEntry> db) =>
      SheetResolveContext(
        dbExerciseIds: const {10},
        dbCategoryIds: const {1},
        exerciseIdToCategoryId: const {10: 1},
        categoryIdToCardio: const {1: false},
        dbWorkoutById: db,
        currentProfileName: 'Основной',
      );

  test('fromRow: новая запись — прогресс 0 даже при is_exec=true', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '0', 'is_exec': 'true'}),
      ctxWith(const {}),
      2,
    );
    expect(entry.isExec, isTrue, reason: 'файл — источник истины');
    expect(entry.completedSets, 0,
        reason: 'истории подходов в файле нет (решение 6)');
  });

  test('fromRow: существующая частичная запись 2/3 сохраняет прогресс', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '1', 'is_exec': 'false'}),
      ctxWith({1: dbEntry(completedSets: 2)}),
      2,
    );
    expect(entry.isExec, isFalse);
    expect(entry.completedSets, 2);
  });

  test('fromRow: существующая полная 3/3 + is_exec=false → прогресс 0', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '1', 'is_exec': 'false'}),
      ctxWith({1: dbEntry(completedSets: 3, isExec: true)}),
      2,
    );
    expect(entry.isExec, isFalse);
    expect(entry.completedSets, 0,
        reason: 'нельзя иметь "выполнено", снятое файлом, с полным прогрессом');
  });

  test('fromRow: существующая 2/3 + is_exec=true → все подходы', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '1', 'is_exec': 'true'}),
      ctxWith({1: dbEntry(completedSets: 2)}),
      2,
    );
    expect(entry.isExec, isTrue);
    expect(entry.completedSets, 3);
  });

  test('fromRow: легаси isExec=true/c=0 + is_exec=true нормализуется в sets',
      () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '1', 'is_exec': 'true'}),
      ctxWith({1: dbEntry(completedSets: 0, isExec: true)}),
      2,
    );
    expect(entry.isExec, isTrue);
    expect(entry.completedSets, 3);
  });

  test('fromRow: файл уменьшил sets — прогресс обрезается', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '1', 'sets': '2', 'is_exec': 'false'}),
      ctxWith({1: dbEntry(sets: 5, completedSets: 4)}),
      2,
    );
    expect(entry.sets, 2);
    // Обрезка достигла sets, а файл снимает is_exec → начинаем заново.
    expect(entry.completedSets, 0);
    expect(entry.isExec, isFalse);
  });

  test('fromRow: файл уменьшил sets — частичный прогресс остаётся', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {'id': '1', 'sets': '3', 'is_exec': 'false'}),
      ctxWith({1: dbEntry(sets: 5, completedSets: 2)}),
      2,
    );
    expect(entry.sets, 3);
    expect(entry.completedSets, 2);
  });

  test('fromRow: кардио (sets=0) — прогресс 0', () {
    final entry = sheet.fromRow(
      rowMap(overrides: {
        'id': '1',
        'sets': '0',
        'reps': '0',
        'weight': '0',
        'target_weight': '0',
        'is_exec': 'true',
      }),
      ctxWith({1: dbEntry(completedSets: 3)}),
      2,
    );
    expect(entry.sets, 0);
    expect(entry.completedSets, 0);
  });
}