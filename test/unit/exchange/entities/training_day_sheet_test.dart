import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/utils/exchange/entities/training_day_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late TrainingDaySheet sheet;

  setUp(() {
    sheet = TrainingDaySheet();
  });

  const ctx = SheetResolveContext(
    dbExerciseIds: {10, 20},
    dbDayCategoryIds: {1},
    exerciseNames: {10: 'Жим', 20: 'Тяга'},
    dayCategoryNames: {1: 'Push'},
    currentProfileName: 'Основной',
  );

  TrainingDayEntry sampleDay({int exercisesCount = 2}) => TrainingDayEntry(
        id: 5,
        name: 'PushDay',
        categoryId: 1,
        comment: 'rest later',
        exercises: [
          for (var i = 0; i < exercisesCount; i++)
            PlannedExercise(
              id: 0,
              exerciseId: 10 + i * 10,
              sets: 3,
              reps: 8,
              weight: 50.0,
              position: i + 1,
            ),
        ],
      );

  test('sectionName / importOrder / idColumn / headers', () {
    expect(sheet.sectionName, 'trainingdays');
    expect(sheet.importOrder, 30);
    expect(sheet.idColumn, 'day_id');
    expect(sheet.headers, contains('day_id'));
    expect(sheet.headers, contains('position'));
    expect(sheet.headers, contains('exercise_id'));
  });

  test('toRow бросает UnimplementedError', () {
    expect(() => sheet.toRow(sampleDay(), ctx), throwsUnimplementedError);
  });

  test('toRows: N упражнений → N строк', () {
    final rows = sheet.toRows(sampleDay(exercisesCount: 2), ctx);
    expect(rows, hasLength(2));
    expect(rows[0][5], '1'); // position
    expect(rows[1][5], '2');
    expect(rows[0][6], '10'); // exercise_id
    expect(rows[1][6], '20');
    expect(rows[0][7], 'Жим');
    expect(rows[1][7], 'Тяга');
  });

  test('toRows: пустой день → sentinel-строка', () {
    final rows = sheet.toRows(sampleDay(exercisesCount: 0), ctx);
    expect(rows, hasLength(1));
    final row = rows.first;
    expect(row[0], '5'); // day_id
    expect(row[1], 'PushDay');
    expect(row[5], '0'); // position
    expect(row[6], '0'); // exercise_id
    expect(row[7], ''); // exercise — пусто
  });

  test('fromRows: round-trip', () {
    final original = sampleDay(exercisesCount: 2);
    final rawRows = sheet.toRows(original, ctx);
    final maps = [
      for (final raw in rawRows)
        {
          for (var i = 0; i < sheet.headers.length; i++)
            sheet.headers[i]: raw[i],
        },
    ];
    final restored = sheet.fromRows(maps, ctx, 2);
    expect(restored.id, 5);
    expect(restored.name, 'PushDay');
    expect(restored.categoryId, 1);
    expect(restored.comment, 'rest later');
    expect(restored.exercises, hasLength(2));
    expect(restored.exercises[0].exerciseId, 10);
    expect(restored.exercises[1].exerciseId, 20);
  });

  test('fromRows: sentinel → day with empty exercises', () {
    final maps = [
      {
        'day_id': '5',
        'day_name': 'PushDay',
        'day_category_id': '1',
        'day_category': '',
        'day_comment': '',
        'position': '0',
        'exercise_id': '0',
        'exercise': '',
        'sets': '0',
        'reps': '0',
        'weight': '0',
        'target_weight': '0',
        'intensity': '0',
        'duration': '0',
        'profile': 'Основной',
      },
    ];
    final restored = sheet.fromRows(maps, ctx, 2);
    expect(restored.exercises, isEmpty);
    expect(restored.name, 'PushDay');
  });

  test('validateRows: согласованность day_name', () {
    final maps = [
      {
        ...{
          for (var i = 0; i < sheet.headers.length; i++)
            sheet.headers[i]: sheet.toRows(sampleDay(), ctx)[0][i],
        },
      },
      {
        ...{
          for (var i = 0; i < sheet.headers.length; i++)
            sheet.headers[i]: sheet.toRows(sampleDay(), ctx)[1][i],
        },
        'day_name': 'Другой день',
      },
    ];
    final errors = sheet.validateRows(maps, ctx, 2);
    expect(errors.any((e) => e.message.contains('day_name')), isTrue);
  });

  test('validateRows: дубликат position', () {
    final rows = sheet.toRows(sampleDay(exercisesCount: 2), ctx);
    final maps = [
      for (final raw in rows)
        {
          for (var i = 0; i < sheet.headers.length; i++)
            sheet.headers[i]: raw[i],
        },
    ];
    maps[1]['position'] = '1'; // дубликат
    final errors = sheet.validateRows(maps, ctx, 2);
    expect(errors.any((e) => e.message.contains('position=1')), isTrue);
  });

  test('validateRow: exercise_id=0 + position>0 → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRows(sampleDay(), ctx)[0][i],
    };
    map['exercise_id'] = '0';
    map['position'] = '5';
    final errors = sheet.validateRows([map], ctx, 2);
    expect(errors.any((e) => e.message.contains('sentinel')), isTrue);
  });

  test('validateRow: exercise_id>0 + position=0 → error', () {
    final map = {
      for (var i = 0; i < sheet.headers.length; i++)
        sheet.headers[i]: sheet.toRows(sampleDay(), ctx)[0][i],
    };
    map['position'] = '0';
    final errors = sheet.validateRows([map], ctx, 2);
    expect(errors.any((e) => e.message.contains('position=0')), isTrue);
  });

  test('fromRow бросает UnimplementedError', () {
    expect(() => sheet.fromRow({}, ctx, 2), throwsUnimplementedError);
  });

  // ---- P2-1: validateRows не бросает SheetParseException ----

  Map<String, String> mapFromRaw(List<String> raw) => {
        for (var i = 0; i < sheet.headers.length; i++)
          sheet.headers[i]: raw[i],
      };

  test('C: position="abc" → ровно одна ошибка, не бросает', () {
    final map = mapFromRaw(sheet.toRows(sampleDay(), ctx)[0]);
    map['position'] = 'abc';

    List<ImportError>? errors;
    expect(() => errors = sheet.validateRows([map], ctx, 2), returnsNormally);
    expect(errors!.where((e) => e.message.contains('position')).length, 1);
    expect(errors!.any((e) => e.rowNumber == 2), isTrue);
  });

  test('D: нечисловой position не мешает проверке дубликатов '
      '(position дублируется)', () {
    final rows = sheet.toRows(sampleDay(exercisesCount: 2), ctx);
    final maps = [for (final raw in rows) mapFromRaw(raw)];
    maps[1]['position'] = '1';
    final errors = sheet.validateRows(maps, ctx, 2);
    expect(errors.any((e) => e.message.contains('position=1')), isTrue);
  });

  test('F: trainingday cardio + sets="abc" → одна ошибка с точным '
      'rowNumber, не бросает', () {
    const cardioCtx = SheetResolveContext(
      dbExerciseIds: {10, 20},
      dbDayCategoryIds: {1},
      exerciseIdToCategoryId: {10: 1, 20: 1},
      categoryIdToCardio: {1: true}, // кардио
      currentProfileName: 'Основной',
    );
    final rows = sheet.toRows(sampleDay(exercisesCount: 2), cardioCtx);
    final maps = [for (final raw in rows) mapFromRaw(raw)];
    // Первая строка — без силовых полей (иначе cardio-ошибка добавит шум).
    maps[0].addAll({
      'sets': '0',
      'reps': '0',
      'weight': '0',
      'target_weight': '0',
    });
    // Вторая строка: нечисловое поле у кардио-упражнения.
    maps[1].addAll({
      'sets': 'abc',
      'reps': '0',
      'weight': '0',
      'target_weight': '0',
    });

    List<ImportError>? errors;
    expect(
      () => errors = sheet.validateRows(maps, cardioCtx, 2),
      returnsNormally,
    );
    expect(errors!.length, 1, reason: 'не дублировать ошибку поля');
    expect(errors!.single.rowNumber, 3,
        reason: 'номер физической строки, не первой строки группы');
    expect(errors!.single.message.contains('sets'), isTrue);
  });

  // ---- T8: пустой day_id — явная ошибка, а не «создать день» ----

  test('T8: пустой day_id → одна ошибка «day_id: обязательное поле», '
      'без групповых сообщений', () {
    final rows = sheet.toRows(sampleDay(), ctx);
    final maps = [
      mapFromRaw(rows[0])..['day_id'] = '',
      mapFromRaw(rows[1])..['day_id'] = ' ',
    ];
    // Разные day_name: до правки это давало «day_name не совпадает…»,
    // маскируя настоящую причину.
    maps[1]['day_name'] = 'Другой день';

    final errors = sheet.validateRows(maps, ctx, 2);

    final dayIdErrors =
        errors.where((e) => e.message.contains('day_id')).toList();
    expect(dayIdErrors, hasLength(1),
        reason: 'одно сообщение на группу, не по одному на строку');
    expect(dayIdErrors.single.message, contains('обязательное поле'));
    expect(dayIdErrors.single.rowNumber, 2);
    expect(
      errors.where((e) => e.message.contains('day_name')),
      isEmpty,
      reason: 'групповые проверки сняты вместе с ранним return',
    );
  });

  test('T8: явный day_id=0 остаётся валидным (конвенция «создать»)',
      () {
    final rows = sheet.toRows(sampleDay(), ctx);
    final maps = [
      mapFromRaw(rows[0])..['day_id'] = '0',
      mapFromRaw(rows[1])..['day_id'] = '0',
    ];

    final errors = sheet.validateRows(maps, ctx, 2);

    expect(errors, isEmpty);
  });
}