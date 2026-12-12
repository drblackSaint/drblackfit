import '../../../data/workout_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `workouts` — записи журнала.
/// CSV: `id; date; exercise_id; exercise; category; sets; reps;
/// weight; target_weight; intensity; duration; calories; is_extra;
/// is_exec; order; comment; profile`.
///
/// FK `exercise_id` участвует в матчинге/валидации; `exercise` и
/// `category` — только для читаемости (на импорте игнорируются).
/// `profile` — имя активного профиля; строки чужого профиля
/// блокируют импорт (plan §6.1).
class WorkoutSheet extends SheetEntity<WorkoutEntry> {
  @override
  String get sectionName => 'workouts';

  @override
  int get importOrder => 40;

  @override
  List<String> get headers => const [
        'id',
        'date',
        'exercise_id',
        'exercise',
        'category',
        'sets',
        'reps',
        'weight',
        'target_weight',
        'intensity',
        'duration',
        'calories',
        'is_extra',
        'is_exec',
        'order',
        'comment',
        'profile',
      ];

  @override
  List<WorkoutEntry> getEntries(AppDataStore store) => store.workouts;

  @override
  List<String> toRow(WorkoutEntry entry, SheetResolveContext ctx) {
    final categoryId = ctx.exerciseIdToCategoryId[entry.exerciseId];
    final categoryName =
        categoryId != null ? (ctx.categoryNames[categoryId] ?? '') : '';
    return [
      csvFormatInt(entry.id),
      csvFormatDate(entry.date),
      csvFormatInt(entry.exerciseId),
      ctx.exerciseNames[entry.exerciseId] ?? '',
      categoryName,
      csvFormatInt(entry.sets),
      csvFormatInt(entry.reps),
      csvFormatDouble(entry.weight),
      csvFormatDouble(entry.targetWeight),
      csvFormatInt(entry.intensity),
      csvFormatInt(entry.duration),
      csvFormatDouble(entry.calories),
      csvFormatBool(entry.isExtra),
      csvFormatBool(entry.isExec),
      csvFormatInt(entry.order),
      entry.comment,
      ctx.currentProfileName,
    ];
  }

  @override
  List<ImportError> validateRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    final errors = <ImportError>[];

    // id
    try {
      final id = csvParseInt(row['id'], field: 'id');
      if (id != null && id < 0) {
        errors.add(ImportError.error(
          sectionName, 'id: отрицательное значение', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    // date
    try {
      final date = csvParseDate(row['date'], field: 'date');
      if (date == null) {
        errors.add(ImportError.error(
          sectionName, 'date: обязательное поле', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    // exercise_id + FK + cardio-мисматч
    int? exerciseId;
    try {
      exerciseId = csvParseInt(row['exercise_id'], field: 'exercise_id');
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
    if (exerciseId != null) {
      if (exerciseId <= 0) {
        errors.add(ImportError.error(
          sectionName,
          'exercise_id: должен быть > 0',
          rowNumber: rowNumber,
        ));
      } else if (!ctx.dbExerciseIds.contains(exerciseId) &&
          !ctx.fileExerciseIds.contains(exerciseId)) {
        errors.add(ImportError.error(
          sectionName,
          'exercise_id=$exerciseId не найдено (ни в БД, ни в файле)',
          rowNumber: rowNumber,
        ));
      } else {
        _checkCardioMismatch(row, ctx, exerciseId, rowNumber, errors);
      }
    }

    // числовые поля ≥ 0
    _checkNonNegativeInt(row, 'sets', rowNumber, errors);
    _checkNonNegativeInt(row, 'reps', rowNumber, errors);
    _checkNonNegativeInt(row, 'intensity', rowNumber, errors);
    _checkNonNegativeInt(row, 'duration', rowNumber, errors);
    _checkNonNegativeDouble(row, 'weight', rowNumber, errors);
    _checkNonNegativeDouble(row, 'target_weight', rowNumber, errors);
    _checkNonNegativeDouble(row, 'calories', rowNumber, errors);

    // order
    try {
      final order = csvParseInt(row['order'], field: 'order');
      if (order != null && order < 1) {
        errors.add(ImportError.error(
          sectionName, 'order: должен быть ≥ 1', rowNumber: rowNumber,
        ));
      }
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }

    // bool
    _checkBool(row, 'is_extra', rowNumber, errors);
    _checkBool(row, 'is_exec', rowNumber, errors);

    // profile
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

  void _checkCardioMismatch(
    Map<String, String> row,
    SheetResolveContext ctx,
    int exerciseId,
    int rowNumber,
    List<ImportError> errors,
  ) {
    final cardio = ctx.isExerciseCardio(exerciseId);
    if (cardio != true) return;
    // A–E §2.4: ошибка, только если хотя бы одно силовое поле != 0.
    //
    // Парсинг — в try: нечисловое поле не должно бросать
    // `SheetParseException` из `validateRows`/`previewImport`
    // (иначе глобальный SnackBar вместо диалога ошибок). Ошибку по
    // полю добавит `_checkNonNegative*` ниже с точным `rowNumber`.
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

  void _checkBool(
    Map<String, String> row,
    String field,
    int rowNumber,
    List<ImportError> errors,
  ) {
    try {
      csvParseBool(row[field], field: field);
    } on SheetParseException catch (e) {
      errors.add(ImportError.error(sectionName, e.message, rowNumber: rowNumber));
    }
  }

  @override
  WorkoutEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    final id = csvParseInt(row['id'], field: 'id') ?? 0;
    final sets = csvParseInt(row['sets'], field: 'sets') ?? 0;
    // Файл — источник истины для `is_exec` (см. `05-features.md
    // § Data exchange`): значение ставится ровно как в файле.
    final fileIsExec = csvParseBool(row['is_exec'], field: 'is_exec') ?? false;

    // Колонки `completed_sets` в exchange нет (решение 6 плана): прогресс
    // по подходам берётся только из БД и сохраняется, если он совместим
    // с `is_exec` файла. Новая запись из файла — всегда 0: истории
    // подходов в файле нет, и `is_exec=true` не повод считать все
    // подходы выполненными.
    final existing = id > 0 ? ctx.dbWorkoutById[id] : null;
    final fromDb = sets > 0 ? (existing?.completedSets ?? 0) : 0;
    final int completedSets;
    if (existing == null) {
      completedSets = 0;
    } else if (fileIsExec) {
      // Файл помечает «выполнено» → все подходы выполнены.
      completedSets = sets > 0 ? sets : 0;
    } else if (sets > 0 && fromDb >= sets) {
      // Файл снимает «выполнено», а в БД все подходы выполнены: сохранить
      // прогресс нельзя, не нарушив `is_exec` → начинаем заново.
      completedSets = 0;
    } else {
      // Частичный прогресс переживает импорт; `sets` файла мог
      // уменьшиться — обрезаем.
      completedSets = fromDb.clamp(0, sets > 0 ? sets : 0).toInt();
    }

    // Создание с нуля из CSV (не копия существующего объекта) — конструктор.
    return WorkoutEntry(
      id: id,
      // ctx.currentProfileId > 0 — импорт в активный профиль;
      // иначе (тестовый/пустой контекст) — sentinel -1, как раньше.
      profileId: ctx.currentProfileId > 0 ? ctx.currentProfileId : -1,
      date: csvParseDate(row['date'], field: 'date')!,
      exerciseId: csvParseInt(row['exercise_id'], field: 'exercise_id')!,
      sets: sets,
      reps: csvParseInt(row['reps'], field: 'reps') ?? 0,
      weight: csvParseDouble(row['weight'], field: 'weight') ?? 0.0,
      calories: csvParseDouble(row['calories'], field: 'calories') ?? 0.0,
      isExtra: csvParseBool(row['is_extra'], field: 'is_extra') ?? false,
      isExec: fileIsExec,
      completedSets: completedSets,
      order: csvParseInt(row['order'], field: 'order') ?? 0,
      targetWeight:
          csvParseDouble(row['target_weight'], field: 'target_weight') ?? 0.0,
      intensity: csvParseInt(row['intensity'], field: 'intensity') ?? 0,
      duration: csvParseInt(row['duration'], field: 'duration') ?? 0,
      comment: row['comment'] ?? '',
    );
  }
}