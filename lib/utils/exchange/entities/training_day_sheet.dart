import '../../../data/planned_exercise.dart';
import '../../../data/training_day_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `trainingdays` — тренировочные дни.
///
/// Одна `TrainingDayEntry` = N строк в файле (по одной на
/// `PlannedExercise`) **или** одна sentinel-строка для пустого дня
/// (`exercise_id = 0, position = 0`, остальные поля дня заполнены).
///
/// CSV: `day_id; day_name; day_category_id; day_category; day_comment;
/// position; exercise_id; exercise; sets; reps; weight; target_weight;
/// intensity; duration; profile`.
///
/// FK `day_category_id`, `exercise_id` участвуют в матчинге;
/// `day_category` / `exercise` — только для читаемости.
///
/// **Группировка на импорте**: строки с одним `day_id` собираются в
/// одну `TrainingDayEntry`. Согласованность `day_*`-полей и
/// уникальность `position` в группе проверяется в [validateRows].
class TrainingDaySheet extends SheetEntity<TrainingDayEntry> {
  @override
  String get sectionName => 'trainingdays';

  @override
  int get importOrder => 30;

  @override
  String get idColumn => 'day_id';

  @override
  List<String> get headers => const [
        'day_id',
        'day_name',
        'day_category_id',
        'day_category',
        'day_comment',
        'position',
        'exercise_id',
        'exercise',
        'sets',
        'reps',
        'weight',
        'target_weight',
        'intensity',
        'duration',
        'profile',
      ];

  @override
  List<TrainingDayEntry> getEntries(AppDataStore store) => store.trainingDays;

  @override
  List<String> toRow(TrainingDayEntry entry, SheetResolveContext ctx) {
    throw UnimplementedError(
      'TrainingDaySheet.toRow: use toRows — одна TrainingDayEntry = N строк',
    );
  }

  @override
  List<List<String>> toRows(TrainingDayEntry entry, SheetResolveContext ctx) {
    final categoryName = ctx.dayCategoryNames[entry.categoryId] ?? '';
    final dayHeader = [
      csvFormatInt(entry.id),
      entry.name,
      csvFormatInt(entry.categoryId),
      categoryName,
      entry.comment,
    ];
    final tail = [ctx.currentProfileName];

    if (entry.exercises.isEmpty) {
      // Sentinel пустого дня.
      return [
        [...dayHeader, '0', '0', '', '0', '0', '0', '0', '0', '0', ...tail],
      ];
    }

    return [
      for (final planned in entry.exercises)
        [
          ...dayHeader,
          csvFormatInt(planned.position),
          csvFormatInt(planned.exerciseId),
          ctx.exerciseNames[planned.exerciseId] ?? '',
          csvFormatInt(planned.sets),
          csvFormatInt(planned.reps),
          csvFormatDouble(planned.weight),
          csvFormatDouble(planned.targetWeight),
          csvFormatInt(planned.intensity),
          csvFormatInt(planned.duration),
          ...tail,
        ],
    ];
  }

  @override
  List<ImportError> validateRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) =>
      _validateSingleRow(row, ctx, rowNumber);

  @override
  List<ImportError> validateRows(
    List<Map<String, String>> rows,
    SheetResolveContext ctx,
    int startRowNumber,
  ) {
    final errors = <ImportError>[];
    if (rows.isEmpty) return errors;

    // Пустой `day_id` — явная ошибка, а не «создать день».
    //
    // `csvParseInt('')` даёт `null`, а `fromRows` трактует его как
    // `day_id = 0` («создать»). Группировка (`_groupRowsWithIndex`)
    // при этом склеивает **все** строки с пустым ключом в один день,
    // поэтому файл с двумя днями без `day_id` падал невнятным
    // «day_name не совпадает с первой строкой дня».
    //
    // Проверка на уровне группы, а не в `_validateSingleRow`: иначе день
    // из 10 упражнений дал бы 10 одинаковых сообщений. Явный `0`
    // остаётся валидным (конвенция «day_id = 0 — создать»).
    final rawDayId = (rows.first['day_id'] ?? '').trim();
    if (rawDayId.isEmpty) {
      errors.add(ImportError.error(
        sectionName,
        'day_id: обязательное поле (пустое значение нельзя использовать '
        'как ключ дня)',
        rowNumber: startRowNumber,
      ));
      // Сознательно пропускаем групповые проверки — согласованность
      // `day_*` и уникальность `position` ниже. Это не потеря проверки:
      // ошибка `day_id` блокирует импорт, а без ключа дня групповые
      // сообщения только шумят (и раньше именно они маскировали причину).
      for (var i = 0; i < rows.length; i++) {
        errors.addAll(_validateSingleRow(rows[i], ctx, startRowNumber + i));
      }
      return errors;
    }

    // 1. Согласованность day_* полей в группе.
    final first = rows.first;
    final dayName = first['day_name'] ?? '';
    final dayCategoryId = first['day_category_id'] ?? '';
    final dayComment = first['day_comment'] ?? '';
    final profile = first['profile'] ?? '';

    for (var i = 0; i < rows.length; i++) {
      final row = rows[i];
      final rowNumber = startRowNumber + i;
      errors.addAll(_validateSingleRow(row, ctx, rowNumber));

      if (i > 0) {
        if ((row['day_name'] ?? '') != dayName) {
          errors.add(ImportError.error(
            sectionName,
            'day_name="$dayName" не совпадает с первой строкой дня',
            rowNumber: rowNumber,
          ));
        }
        if ((row['day_category_id'] ?? '') != dayCategoryId) {
          errors.add(ImportError.error(
            sectionName,
            'day_category_id не совпадает с первой строкой дня',
            rowNumber: rowNumber,
          ));
        }
        if ((row['day_comment'] ?? '') != dayComment) {
          errors.add(ImportError.error(
            sectionName,
            'day_comment не совпадает с первой строкой дня',
            rowNumber: rowNumber,
          ));
        }
        if ((row['profile'] ?? '') != profile) {
          errors.add(ImportError.error(
            sectionName,
            'profile не совпадает с первой строкой дня',
            rowNumber: rowNumber,
          ));
        }
      }
    }

    // 2. Уникальность position в группе (только для непустых строк).
    // Нечисловой `position` уже дал ImportError в `_validateSingleRow`
    // выше — здесь `continue`, чтобы не бросать `SheetParseException`
    // из `validateRows` (это уходило в глобальный SnackBar вместо
    // диалога ошибок).
    final positions = <int, int>{};
    for (var i = 0; i < rows.length; i++) {
      final int pos;
      try {
        pos = csvParseInt(rows[i]['position'], field: 'position') ?? 0;
      } on SheetParseException {
        continue; // ошибка уже добавлена в _validateSingleRow
      }
      if (pos <= 0) continue;
      if (positions.containsKey(pos)) {
        errors.add(ImportError.error(
          sectionName,
          'position=$pos дублируется в day_id (первая строка: '
          '${positions[pos]! + 1})',
          rowNumber: startRowNumber + i,
        ));
      } else {
        positions[pos] = i;
      }
    }

    return errors;
  }

  List<ImportError> _validateSingleRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    final errors = <ImportError>[];

    try {
      final id = csvParseInt(row['day_id'], field: 'day_id');
      if (id != null && id < 0) {
        errors.add(ImportError.error(
          sectionName, 'day_id: отрицательное значение', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    final dayName = row['day_name']?.trim() ?? '';
    if (dayName.isEmpty) {
      errors.add(ImportError.error(
        sectionName, 'day_name: обязательное поле', rowNumber: rowNumber,
      ));
    }

    try {
      final catId = csvParseInt(
        row['day_category_id'],
        field: 'day_category_id',
      ) ?? 0;
      if (catId < 0) {
        errors.add(ImportError.error(
          sectionName, 'day_category_id: отрицательное значение',
          rowNumber: rowNumber,
        ));
      } else if (catId > 0 &&
          !ctx.dbDayCategoryIds.contains(catId) &&
          !ctx.fileDayCategoryIds.contains(catId)) {
        errors.add(ImportError.error(
          sectionName,
          'day_category_id=$catId не найдена (ни в БД, ни в файле)',
          rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    int exerciseId = 0;
    int position = 0;
    // `false` — `position` не распарсился: ошибка формата уже добавлена,
    // семантику `position` (sentinel/`≥ 1`) не проверяем повторно,
    // иначе на одно поле приходится два ImportError.
    bool positionParsed = true;
    try {
      exerciseId = csvParseInt(row['exercise_id'], field: 'exercise_id') ?? 0;
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
    try {
      position = csvParseInt(row['position'], field: 'position') ?? 0;
    } on SheetParseException catch (e) {
      positionParsed = false;
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    if (exerciseId < 0) {
      errors.add(ImportError.error(
        sectionName, 'exercise_id: отрицательное значение', rowNumber: rowNumber,
      ));
    }
    if (position < 0) {
      errors.add(ImportError.error(
        sectionName, 'position: отрицательное значение', rowNumber: rowNumber,
      ));
    }

    // Sentinel: exercise_id == 0 && position == 0 → пустой день, валиден.
    if (exerciseId == 0 && position > 0) {
      errors.add(ImportError.error(
        sectionName,
        'position=$position при exercise_id=0 '
        '(sentinel должен иметь position=0)',
        rowNumber: rowNumber,
      ));
    } else if (positionParsed && exerciseId > 0 && position == 0) {
      errors.add(ImportError.error(
        sectionName,
        'position=0 при exercise_id=$exerciseId '
        '(для реального упражнения position должен быть ≥ 1)',
        rowNumber: rowNumber,
      ));
    } else if (exerciseId > 0) {
      // FK + cardio-мисматч.
      if (!ctx.dbExerciseIds.contains(exerciseId) &&
          !ctx.fileExerciseIds.contains(exerciseId)) {
        errors.add(ImportError.error(
          sectionName,
          'exercise_id=$exerciseId не найдено (ни в БД, ни в файле)',
          rowNumber: rowNumber,
        ));
      } else {
        // Кардио-мисматч — отдельным методом (как в `WorkoutSheet`),
        // чтобы его парсинг не выбрасывал `SheetParseException` наружу.
        // Возврат из `_validateSingleRow` здесь нельзя: ниже идут
        // `_checkNonNegative*` и проверка `profile`.
        if (ctx.isExerciseCardio(exerciseId) == true) {
          _checkCardioMismatch(row, rowNumber, errors);
        }
      }
    }

    // Числовые поля ≥ 0 (даже для sentinel-строки — но там они 0).
    _checkNonNegativeInt(row, 'sets', rowNumber, errors);
    _checkNonNegativeInt(row, 'reps', rowNumber, errors);
    _checkNonNegativeInt(row, 'intensity', rowNumber, errors);
    _checkNonNegativeInt(row, 'duration', rowNumber, errors);
    _checkNonNegativeDouble(row, 'weight', rowNumber, errors);
    _checkNonNegativeDouble(row, 'target_weight', rowNumber, errors);

    final profile = row['profile']?.trim() ?? '';
    if (profile.isNotEmpty && profile != ctx.currentProfileName) {
      errors.add(ImportError.error(
        sectionName,
        'profile="$profile" не соответствует активному '
        '"${ctx.currentProfileName}"',
        rowNumber: rowNumber,
      ));
    }

    return errors;
  }

  /// Кардио-упражнение не должно иметь силовых полей.
  ///
  /// Парсинг в `try`: нечисловое поле (`sets="abc"`, `weight="1e999"`)
  /// не должно бросать `SheetParseException` из `validateRows` —
  /// ошибку по полю с точным `rowNumber` добавит `_checkNonNegative*`
  /// в том же проходе `_validateSingleRow`.
  void _checkCardioMismatch(
    Map<String, String> row,
    int rowNumber,
    List<ImportError> errors,
  ) {
    final int sets;
    final int reps;
    final double weight;
    final double targetWeight;
    try {
      sets = csvParseInt(row['sets'], field: 'sets') ?? 0;
      reps = csvParseInt(row['reps'], field: 'reps') ?? 0;
      weight = csvParseDouble(row['weight'], field: 'weight') ?? 0.0;
      targetWeight =
          csvParseDouble(row['target_weight'], field: 'target_weight') ?? 0.0;
    } on SheetParseException {
      // Cardio-мисматч не проверяем: строка уже невалидна по числу.
      return;
    }
    if (sets > 0 || reps > 0 || weight > 0 || targetWeight > 0) {
      errors.add(ImportError.error(
        sectionName,
        'кардио-упражнение с силовыми полями '
        '(sets=$sets, reps=$reps, weight=$weight, targetWeight=$targetWeight)',
        rowNumber: rowNumber,
      ));
    }
  }

  void _checkNonNegativeInt(
    Map<String, String> row,
    String field,
    int rowNumber,
    List<ImportError> errors,
  ) {
    try {
      final v = csvParseInt(row[field], field: field);
      if (v != null && v < 0) {
        errors.add(ImportError.error(
          sectionName, '$field: отрицательное значение', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
  }

  void _checkNonNegativeDouble(
    Map<String, String> row,
    String field,
    int rowNumber,
    List<ImportError> errors,
  ) {
    try {
      final v = csvParseDouble(row[field], field: field);
      if (v != null && v < 0) {
        errors.add(ImportError.error(
          sectionName, '$field: отрицательное значение', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
  }

  @override
  TrainingDayEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    throw UnimplementedError(
      'TrainingDaySheet.fromRow: use fromRows — одна TrainingDayEntry = N строк',
    );
  }

  @override
  TrainingDayEntry fromRows(
    List<Map<String, String>> rows,
    SheetResolveContext ctx,
    int startRowNumber,
  ) {
    final first = rows.first;
    final dayId = csvParseInt(first['day_id'], field: 'day_id') ?? 0;
    final dayName = first['day_name']?.trim() ?? '';
    final categoryId =
        csvParseInt(first['day_category_id'], field: 'day_category_id') ?? 0;
    final comment = first['day_comment'] ?? '';

    final exercises = <PlannedExercise>[];
    for (final row in rows) {
      final exerciseId =
          csvParseInt(row['exercise_id'], field: 'exercise_id') ?? 0;
      final position = csvParseInt(row['position'], field: 'position') ?? 0;
      if (exerciseId == 0 && position == 0) continue; // sentinel пустого дня
      exercises.add(PlannedExercise(
        id: 0,
        exerciseId: exerciseId,
        sets: csvParseInt(row['sets'], field: 'sets') ?? 0,
        reps: csvParseInt(row['reps'], field: 'reps') ?? 0,
        weight: csvParseDouble(row['weight'], field: 'weight') ?? 0.0,
        position: position,
        targetWeight:
            csvParseDouble(row['target_weight'], field: 'target_weight') ?? 0.0,
        intensity: csvParseInt(row['intensity'], field: 'intensity') ?? 0,
        duration: csvParseInt(row['duration'], field: 'duration') ?? 0,
      ));
    }

    return TrainingDayEntry(
      id: dayId,
      profileId: ctx.currentProfileId > 0 ? ctx.currentProfileId : -1,
      name: dayName,
      exercises: exercises,
      categoryId: categoryId,
      comment: comment,
    );
  }
}