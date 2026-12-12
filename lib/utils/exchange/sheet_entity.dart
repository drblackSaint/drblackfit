import '../../data/base_entry.dart';
import '../../data/workout_entry.dart';
import '../../repositories/app_data_store.dart';

/// Ошибка формата/парсинга, выбрасывается [PayloadReader] и
/// `SheetEntity<T>.fromRow` при невозможности разобрать данные.
///
/// `rowNumber` — человеко-читаемый номер строки (для CSV — 1-based
/// включая заголовок, для XLSX — номер строки на листе). `null` —
/// ошибка не привязана к строке (например, битый ZIP).
class SheetParseException implements Exception {
  final String message;
  final int? rowNumber;

  SheetParseException(this.message, {this.rowNumber});

  @override
  String toString() => rowNumber != null
      ? 'SheetParseException[$rowNumber]: $message'
      : 'SheetParseException: $message';
}

/// Уровень [ImportError]. `error` блокирует импорт, `warning` — нет.
enum ImportErrorSeverity { error, warning }

/// Ошибка валидации или предупреждение для одной секции / строки.
///
/// Возвращается `SheetEntity<T>.validateRow` (PR4) и агрегируется в
/// `ImportPreview` / `ImportResult`. UI группирует по `sectionName`.
class ImportError {
  final String sectionName;
  final int? rowNumber;
  final String message;
  final ImportErrorSeverity severity;

  const ImportError({
    required this.sectionName,
    required this.message,
    required this.severity,
    this.rowNumber,
  });

  factory ImportError.error(
    String sectionName,
    String message, {
    int? rowNumber,
  }) =>
      ImportError(
        sectionName: sectionName,
        message: message,
        severity: ImportErrorSeverity.error,
        rowNumber: rowNumber,
      );

  factory ImportError.warning(
    String sectionName,
    String message, {
    int? rowNumber,
  }) =>
      ImportError(
        sectionName: sectionName,
        message: message,
        severity: ImportErrorSeverity.warning,
        rowNumber: rowNumber,
      );

  bool get isError => severity == ImportErrorSeverity.error;

  @override
  String toString() {
    final loc = rowNumber != null ? '[$sectionName:$rowNumber]' : '[$sectionName]';
    return '$loc ${severity.name}: $message';
  }
}

/// Контекст резолвинга ссылок и валидации при экспорте и импорте.
///
/// Строится один раз в `previewImport` / `applyImport` (PR4) или
/// `DataExporter` (PR3) и передаётся в `SheetEntity<T>`-методы.
///
/// Содержит:
///  * снимки id справочников в БД и в файле (для FK-резолва, «DB ∪ file»);
///  * order-множества по датам для валидации `WorkoutEntry.order`
///    (см. A–E §3.2 — эффективное множество, не наивное объединение);
///  * карты id→имя (для читаемости CSV при экспорте, не для матчинга);
///  * cardio-маппинги для проверки «кардио-упражнение с силовыми полями»
///    (см. A–E §2.2 — учитывая упражнения/категории, объявленные в файле);
///  * id→profileId для профиль-владеющих сущностей (см. A–E §1.4 —
///    cross-profile коллизии id);
///  * данные активного профиля.
class SheetResolveContext {
  // --- Снимок id в БД (до импорта). ---
  final Set<int> dbExerciseIds;
  final Set<int> dbCategoryIds;
  final Set<int> dbDayCategoryIds;
  final Set<int> dbMeasurementCategoryIds;
  final Set<int> dbProfileIds;

  // --- id, объявленные в файле (cross-section FK внутри файла). ---
  final Set<int> fileExerciseIds;
  final Set<int> fileCategoryIds;
  final Set<int> fileDayCategoryIds;
  final Set<int> fileMeasurementCategoryIds;

  // --- order: `date (yyyy-MM-dd) → [order]`. ---
  /// Orders активного профиля по датам — **мультимножество**: дубли
  /// `order` в БД возможны через `restoreWorkout`, и миграция
  /// `_migrateOldOrdersIfNeeded` их «чинит». Для проверки коллизий
  /// (`_checkOrderCollisions`) достаточно множества, для прогноза
  /// перенумерации (`_checkOrderRenumbering`) кратность важна.
  final Map<String, List<int>> dbWorkoutOrdersByDate;
  final Map<String, Set<int>> fileWorkoutOrdersByDate;

  /// Снимок записей журнала БД по id (все профили, unfiltered).
  /// Нужен для построения эффективного множества orders при валидации
  /// (A–E §3.3–3.4): из `dbWorkoutOrdersByDate` нужно уметь удалить
  /// orders тех записей, что будут обновлены импортом.
  final Map<int, WorkoutEntry> dbWorkoutById;

  // --- id→имя (для читаемости CSV при экспорте; в матчинге не участвуют). ---
  final Map<int, String> exerciseNames;
  final Map<int, String> categoryNames;
  final Map<int, String> dayCategoryNames;
  final Map<int, String> measurementCategoryNames;
  final Map<int, String> profileNames;

  // --- Cardio (A–E §2.2). ---
  /// `id категории → cardio`. DB ∪ file; file приоритетнее.
  final Map<int, bool> categoryIdToCardio;

  /// `id упражнения → id категории`. DB ∪ file; file приоритетнее.
  final Map<int, int> exerciseIdToCategoryId;

  /// Derived: `id упражнения → является ли кардио`.
  /// Заполняется одновременно с [categoryIdToCardio] и
  /// [exerciseIdToCategoryId]; читать через [isExerciseCardio].
  final Map<int, bool> exerciseIdToIsCardio;

  // --- Cross-profile коллизии id (A–E §1.4). ---
  final Map<int, int> dbWorkoutIdToProfileId;
  final Map<int, int> dbMeasurementIdToProfileId;
  final Map<int, int> dbTrainingDayIdToProfileId;

  // --- Активный профиль. ---
  final int currentProfileId;
  final String currentProfileName;

  const SheetResolveContext({
    this.dbExerciseIds = const {},
    this.dbCategoryIds = const {},
    this.dbDayCategoryIds = const {},
    this.dbMeasurementCategoryIds = const {},
    this.dbProfileIds = const {},
    this.fileExerciseIds = const {},
    this.fileCategoryIds = const {},
    this.fileDayCategoryIds = const {},
    this.fileMeasurementCategoryIds = const {},
    this.dbWorkoutOrdersByDate = const {},
    this.fileWorkoutOrdersByDate = const {},
    this.dbWorkoutById = const {},
    this.exerciseNames = const {},
    this.categoryNames = const {},
    this.dayCategoryNames = const {},
    this.measurementCategoryNames = const {},
    this.profileNames = const {},
    this.categoryIdToCardio = const {},
    this.exerciseIdToCategoryId = const {},
    this.exerciseIdToIsCardio = const {},
    this.dbWorkoutIdToProfileId = const {},
    this.dbMeasurementIdToProfileId = const {},
    this.dbTrainingDayIdToProfileId = const {},
    this.currentProfileId = 0,
    this.currentProfileName = '',
  });

  /// Возвращает `true`/`false`, если упражнение найдено в DB ∪ file;
  /// `null` — если не найдено ни в БД, ни в файле (FK не резолвится).
  ///
  /// `false` также, если категория упражнения не найдена (защита от
  /// битых ссылок в БД; не должно случаться при валидном хранилище).
  bool? isExerciseCardio(int exerciseId) {
    final catId = exerciseIdToCategoryId[exerciseId];
    if (catId == null) return null;
    return categoryIdToCardio[catId] ?? false;
  }
}

/// Одна секция (сущность) в схеме файла обмена.
///
/// Реализации — по одной на сущность, в `lib/utils/exchange/entities/`
/// (PR3). `SheetRegistry` собирает их в стабильный список, `DataExporter`
/// обходит по возрастанию [importOrder].
abstract class SheetEntity<T extends BaseEntry> {
  /// Имя секции в `SheetPayload` (совпадает с именем CSV-файла в ZIP,
  /// без `.csv`, и с именем листа XLSX). Например: `workouts`, `exercises`.
  String get sectionName;

  /// Топологический порядок применения при импорте:
  /// 10 — справочники (Category, DayCategory, MeasurementCategory),
  /// 20 — упражнения (зависят от Category),
  /// 25 — профили (export-only),
  /// 30 — тренировочные дни (зависят от Exercise, DayCategory),
  /// 40 — журнал (зависит от Exercise),
  /// 50 — измерения (зависят от MeasurementCategory).
  int get importOrder;

  /// Заголовки CSV/XLSX в фиксированном порядке.
  List<String> get headers;

  /// Имя колонки-id. По умолчанию `id`. `TrainingDaySheet` переопределяет
  /// на `day_id` (одна сущность = N строк, группировка по `day_id`).
  String get idColumn => 'id';

  /// Возвращает записи для экспорта или для поиска существующих
  /// при импорте. Для профиль-владеющих сущностей возвращает только
  /// активный профиль (`store.workouts`, `store.trainingDays`, …);
  /// для глобальных — все (`store.categories`, `store.exercises`, …).
  List<T> getEntries(AppDataStore store);

  /// Сериализует одну запись в строку (по одному значению на колонку
  /// из [headers]).
  List<String> toRow(T entry, SheetResolveContext ctx);

  /// Сериализует одну запись в N строк. По умолчанию — одна строка
  /// через [toRow]. `TrainingDaySheet` переопределяет: одна
  /// `TrainingDayEntry` → по строке на `PlannedExercise` (или одна
  /// строка-маркер для пустого дня).
  List<List<String>> toRows(T entry, SheetResolveContext ctx) =>
      [toRow(entry, ctx)];

  /// Проверяет N строк, образующих одну сущность. По умолчанию —
  /// конкатенация [validateRow] для каждой строки. `TrainingDaySheet`
  /// переопределяет: одна `TrainingDayEntry` = N строк (по одной на
  /// `PlannedExercise` или одна sentinel-строка для пустого дня),
  /// нужны межстрочные проверки (согласованность `day_*`-полей,
  /// уникальность `position` в группе).
  List<ImportError> validateRows(
    List<Map<String, String>> rows,
    SheetResolveContext ctx,
    int startRowNumber,
  ) =>
      [
        for (var i = 0; i < rows.length; i++)
          ...validateRow(rows[i], ctx, startRowNumber + i),
      ];

  /// Разбирает N строк в одну сущность. По умолчанию — одна строка
  /// через [fromRow]. `TrainingDaySheet` переопределяет: собирает
  /// `TrainingDayEntry` из N строк (по одной на `PlannedExercise`
  /// или одна sentinel-строка для пустого дня).
  T fromRows(
    List<Map<String, String>> rows,
    SheetResolveContext ctx,
    int startRowNumber,
  ) =>
      fromRow(rows.first, ctx, startRowNumber);

  /// Проверяет одну строку. `rowNumber` — 1-based номер строки
  /// (включая заголовок) для сообщений об ошибках.
  ///
  /// Возвращает пустой список, если строка валидна; ошибки
  /// (severity = error) блокируют импорт, предупреждения — нет.
  List<ImportError> validateRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  );

  /// Разбирает валидную строку в сущность. Бросает [SheetParseException]
  /// при невозможности (вызывающий код вызывает после [validateRow],
  /// повторная проверка типов не нужна, но контракт — бросать,
  /// а не молча терять данные).
  T fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  );

  /// Находит существующую запись по id из строки.
  ///
  /// Дефолт: `id` из [idColumn], поиск в [getEntries] по равенству id.
  /// Возвращает `null`, если id не задан (`0` / пусто) или не найден
  /// (create-сценарий). `id > 0` и найден — update-сценарий.
  T? findExisting(
    Map<String, String> row,
    AppDataStore store,
    SheetResolveContext ctx,
  ) {
    final raw = row[idColumn];
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final id = int.tryParse(trimmed);
    if (id == null || id == 0) return null;
    for (final entry in getEntries(store)) {
      if (entry.id == id) return entry;
    }
    return null;
  }
}