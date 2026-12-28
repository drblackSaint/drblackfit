import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../repositories/app_data_store.dart';
import '../data/planned_exercise.dart';
import '../data/workout_entry.dart';
import '../utils/calorie_calculator.dart';
import '../utils/iterable_lookup.dart';
import '../widgets/glass_button.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../dialogs/training_day_dialog.dart';
import '../widgets/progress_chart_screen.dart';
import '../widgets/empty_state.dart';
import '../widgets/workout_tips_banner.dart';
import '../widgets/date_grouping.dart';
import '../widgets/workout_legend.dart';
import '../dialogs/workout_entry_dialog.dart';
import '../utils/delete_controller.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../dialogs/rest_timer_dialog.dart';
import '../utils/rest_timer_controller.dart';
import '../utils/workout_execution.dart';
import '../utils/workout_grouping.dart';
import 'rest_timer_bar.dart';
import 'notifications_banner.dart';
import '../widgets/corruption_banner.dart';
import '../widgets/skipped_records_banner.dart';
import '../dialogs/corruption_dialog.dart';
import '../dialogs/skipped_records_dialog.dart';
import '../utils/pluralize.dart';
import '../constants.dart';
import 'confirm_delete_dialog.dart';

final RegExp _titleWhitespaceRe = RegExp(r'\s+');

/// Схлопывает пробелы и переносы строк в заголовке карточки до одного пробела.
String _normalizeTitleText(String value) =>
    value.replaceAll(_titleWhitespaceRe, ' ').trim();

/// Общий date picker журнала: диапазон 2000–2100, locale ru.
/// Используется в `_showChangeDateDialog` и внутри
/// `_RepeatDateDialog` — единая точка настройки диапазона.
Future<DateTime?> _showDatePickerRu({
  required BuildContext context,
  DateTime? initialDate,
}) {
  return showDatePicker(
    context: context,
    initialDate: initialDate ?? DateTime.now(),
    firstDate: DateTime(2000),
    lastDate: DateTime(2100),
    locale: kAppLocale,
  );
}

class WorkoutTable extends StatefulWidget {
  /// Если задан, журнал откроется на этой записи: её день будет раскрыт,
  /// запись подсвечена и прокручена в видимую область.
  final int? initialWorkoutEntryId;

  /// Тестовый шов выбора даты для диалогов добавления и повтора; `null` —
  /// обычный `showDatePicker`.
  final PickDate? pickDate;

  const WorkoutTable({super.key, this.initialWorkoutEntryId, this.pickDate});

  @override
  State<WorkoutTable> createState() => _WorkoutTableState();
}

class _WorkoutTableState extends State<WorkoutTable> {
  late AppDataStore _store;
  late RestTimerController _timer;
  List<WorkoutEntry> _entries = [];
  List<String> _exerciseNames = [];
  Map<int, String> _exerciseIdToName = {};
  Map<int, String> _exerciseIdToCategoryName = {};
  Map<int, bool> _exerciseIsCardio = {};
  final Set<int> _selectedIds = {};
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _targetEntryKey = GlobalKey();
  int? _highlightedWorkoutId;

  /// Индекс целевого года в `_yearGroups`: нужен, чтобы доскроллить до
  /// лениво построенного элемента года.
  int? _targetYearIndex;
  bool _isLoading = true;
  double _userWeight = 0.0;
  List<YearGroup<WorkoutEntry>> _yearGroups = [];
  final Set<String> _expandedYears = {};
  final Set<String> _expandedMonths = {};
  final Set<String> _expandedDays = {};

  /// Раскрытые группы упражнений: ключ `date|exerciseId`.
  final Set<String> _expandedExerciseGroups = {};
  Map<int, double> _exerciseMaxTonnage = {};

  /// Последний раскрытый или тапнутый день — «рабочий день».
  /// Используется как дата по умолчанию для новой записи.
  String? _lastExpandedDay;

  /// Дата текущего выделения. `null`, если ничего не выделено.
  /// Нужна, чтобы при тапе в другом дне снять прежнее выделение.
  String? _selectedDate;

  /// Таймер одиночного тапа; пока тикает — следующий тап по той же
  /// карточке трактуется как двойной.
  Timer? _cardSingleTapTimer;

  /// id записи, для которой тикает [_cardSingleTapTimer].
  int? _cardPendingSingleTapId;

  /// Записи, по которым прямо сейчас идёт запись статуса выполнения.
  ///
  /// Защита от параллельных двойных тапов: `_toggleExecution` асинхронный,
  /// два быстрых двойных тапа по одной карточке иначе перезаписали бы
  /// друг друга (оба прочитали бы одинаковый `completedSets`).
  final Set<int> _executionInFlight = {};

  // Снимки версий store. Пропускаем `_onStoreChanged`, если ни одна
  // из релевантных групп не менялась — избавляет от полной
  // пересборки группировки на каждый `notifyListeners` (switchProfile,
  // миграции, изменения других сущностей и т.д.).
  //
  // `_lastCurrentProfileId` — отдельно от версий: геттеры `workouts` /
  // `settings` фильтруют по `currentProfileId`, но версии при
  // `switchProfile` не инкрементируются (данные в менеджере те же).
  // Для Progress-экранов это правильно (они не привязаны к профилю),
  // а для журнала — критично.
  int _lastWorkoutsVersion = -1;
  int _lastExercisesVersion = -1;
  int _lastCategoriesVersion = -1;
  int _lastSettingsVersion = -1;
  int _lastCurrentProfileId = -1;
  int _lastCorruptionVersion = -1;

  bool get _canRepeat => _entries.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _store = Provider.of<AppDataStore>(context, listen: false);
    _timer = Provider.of<RestTimerController>(context, listen: false);
    _store.addListener(_onStoreChanged);
    _init();
  }

  Future<void> _openTimerDialog() async {
    await openRestTimerDialog(context);
  }

  void _onStoreChanged() {
    if (!mounted) return;

    final profileChanged = _lastCurrentProfileId != _store.currentProfileId;
    // При смене профиля записи-цели в `_entries` уже нет: подсветка и
    // индекс года иначе «висели» бы без адреса.
    if (profileChanged) {
      _highlightedWorkoutId = null;
      _targetYearIndex = null;
    }
    // Баннер зависит от corruptionCache, а не от версий данных:
    // applyRecovery/dismissQuarantine/deleteCorruptFile инкрементят
    // corruptionVersion, но не workoutsVersion. Без этого баннер
    // не обновился бы после действий в диалоге.
    final corruptionChanged =
        _lastCorruptionVersion != _store.corruptionVersion;
    final dataChanged =
        profileChanged ||
        corruptionChanged ||
        _lastWorkoutsVersion != _store.workoutsVersion ||
        _lastExercisesVersion != _store.exercisesVersion ||
        _lastCategoriesVersion != _store.categoriesVersion;
    final settingsChanged =
        profileChanged || _lastSettingsVersion != _store.settingsVersion;

    if (!dataChanged && !settingsChanged) return;

    _reloadIfNeeded(dataChanged, settingsChanged);
  }

  /// Показывает одноразовое предупреждение об orphan-ссылках:
  /// store при последней загрузке **не удаляет** записи, а только
  /// сообщает о них.
  ///
  /// `AppDataStore.pendingOrphanNotice` заполняется в
  /// `_reportOrphanedReferences` после загрузки. Отчёт не персистится:
  /// если приложение убьют до показа, предупреждение потеряется, но
  /// данные останутся в файлах.
  void _scheduleOrphanNotice() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeShowOrphanNotice();
    });
  }

  void _maybeShowOrphanNotice() {
    if (!mounted) return;
    final notice = _store.pendingOrphanNotice;
    if (notice == null || notice.isEmpty) return;
    // Одноразовость: сбрасываем до показа, чтобы notifyListeners
    // внутри showWarning не поставил его в очередь повторно.
    _store.acknowledgeOrphanNotice();

    final parts = <String>[
      if (notice.workoutsOrphaned > 0)
        '${notice.workoutsOrphaned} ${pluralRu(notice.workoutsOrphaned, 'запись', 'записи', 'записей')} '
            'журнала',
      if (notice.plannedOrphaned > 0)
        '${notice.plannedOrphaned} ${pluralRu(notice.plannedOrphaned, 'упражнение', 'упражнения', 'упражнений')} '
            'в тренировочных днях',
      if (notice.profileOrphaned > 0)
        '${notice.profileOrphaned} ${pluralRu(notice.profileOrphaned, 'запись', 'записи', 'записей')} '
            'с отсутствующим профилем',
      if (notice.categoryOrphaned > 0)
        '${notice.categoryOrphaned} ${pluralRu(notice.categoryOrphaned, 'запись', 'записи', 'записей')} '
            'с отсутствующей категорией',
    ];
    final head = notice.deferred
        ? 'Данные прочитаны не полностью. '
        : 'Обнаружены ссылки на отсутствующие упражнения: ';
    MessageNotifier.showWarning(
      '$head${parts.join(', ')}. Записи не удалены; проверьте справочники.',
      context,
    );
  }

  Future<void> _reloadIfNeeded(bool dataChanged, bool settingsChanged) async {
    if (settingsChanged) _loadUserWeight();
    if (dataChanged) {
      await _refreshData();
      _scheduleOrphanNotice();
    } else if (settingsChanged && mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _cancelPendingCardTap();
    _scrollController.dispose();
    _store.removeListener(_onStoreChanged);
    super.dispose();
  }

  Future<void> _init() async {
    await _refreshData();

    _loadUserWeight();
    _expandToDate(DateTime.now());

    // Раскрытие целевого дня — до setState, чтобы список построился сразу
    // в нужном состоянии. Прокрутка — после, когда ListView уже в дереве.
    final targetId = _applyInitialTarget();

    if (mounted) {
      setState(() => _isLoading = false);
      _scheduleOrphanNotice();
    }
    if (targetId != null && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealTarget());
    }
  }

  void _loadUserWeight() {
    final settings = _store.settings;
    if (settings != null && settings.weight != null && settings.weight! > 0) {
      _userWeight = settings.weight!;
    } else {
      _userWeight = 0.0;
    }
  }

  Future<void> _reorderWorkoutsForDate(
    String date,
    List<WorkoutEntry> newOrder,
  ) async {
    final updates = <int, WorkoutEntry>{};
    for (int i = 0; i < newOrder.length; i++) {
      final workout = newOrder[i];
      if (workout.order != i + 1) {
        updates[workout.id] = workout.copyWith(order: i + 1);
      }
    }
    final result = await safeStoreCall<void>(
      context: context,
      action: 'переупорядочить записи',
      call: () => _store.updateWorkoutsBatch(updates),
    );
    if (result is! Ok || !mounted) return;
    await _refreshData();
  }

  Future<void> _moveWorkoutUp(
    WorkoutEntry workout,
    List<WorkoutEntry> dayWorkouts,
  ) async {
    final index = dayWorkouts.indexWhere((w) => w.id == workout.id);
    if (index <= 0) return;
    final newList = List<WorkoutEntry>.from(dayWorkouts);
    final temp = newList[index];
    newList[index] = newList[index - 1];
    newList[index - 1] = temp;
    await _reorderWorkoutsForDate(workout.date, newList);
  }

  Future<void> _moveWorkoutDown(
    WorkoutEntry workout,
    List<WorkoutEntry> dayWorkouts,
  ) async {
    final index = dayWorkouts.indexWhere((w) => w.id == workout.id);
    if (index >= dayWorkouts.length - 1) return;
    final newList = List<WorkoutEntry>.from(dayWorkouts);
    final temp = newList[index];
    newList[index] = newList[index + 1];
    newList[index + 1] = temp;
    await _reorderWorkoutsForDate(workout.date, newList);
  }

  Future<void> _refreshData() async {
    if (!mounted) return;
    final profileChanged = _lastCurrentProfileId != _store.currentProfileId;
    _lastWorkoutsVersion = _store.workoutsVersion;
    _lastExercisesVersion = _store.exercisesVersion;
    _lastCategoriesVersion = _store.categoriesVersion;
    _lastSettingsVersion = _store.settingsVersion;
    _lastCurrentProfileId = _store.currentProfileId;
    _lastCorruptionVersion = _store.corruptionVersion;

    final workouts = _store.workouts;
    _entries = List.from(workouts)..sort((a, b) => a.date.compareTo(b.date));

    // Выбранные записи могли исчезнуть: удаление из соседнего экрана,
    // каскад упражнения, restore/import, смена профиля. Живой выбор —
    // инвариант: по `_selectedIds` рисуются кнопки действий.
    if (_selectedIds.isNotEmpty) {
      final existingIds = {for (final e in _entries) e.id};
      _selectedIds.removeWhere((id) => !existingIds.contains(id));
      if (_selectedIds.isEmpty) _selectedDate = null;
    }

    final exercises = _store.exercises;
    _exerciseIdToName = {for (var e in exercises) e.id: e.name};
    final categoryNames = {for (final c in _store.categories) c.id: c.name};
    _exerciseIdToCategoryName = {
      for (final e in exercises) e.id: categoryNames[e.categoryId] ?? '',
    };
    _exerciseNames = exercises.map((e) => e.name).toList();

    _exerciseIsCardio = _store.exerciseIsCardioMap;

    // Группы упражнений, которых больше нет (удаление/смена даты/профиля),
    // не должны «дремать» в состоянии раскрытия. Группой считается только
    // пара и более записей: у одиночной пары заголовка нет.
    final groupCounts = <String, int>{};
    for (final w in _entries) {
      final key = _exerciseGroupKey(w.date, w.exerciseId);
      groupCounts[key] = (groupCounts[key] ?? 0) + 1;
    }
    _expandedExerciseGroups.removeWhere(
      (k) => profileChanged || (groupCounts[k] ?? 0) < 2,
    );

    _exerciseMaxTonnage = {};
    for (final w in _entries) {
      final tonnage = w.weight * w.reps * w.sets;
      final current = _exerciseMaxTonnage[w.exerciseId] ?? 0;
      if (tonnage > current) {
        _exerciseMaxTonnage[w.exerciseId] = tonnage;
      }
    }

    final Map<String, Map<String, Map<String, List<WorkoutEntry>>>> grouped =
        {};
    for (final w in _entries) {
      final date = DateTime.parse(w.date);
      final yearKey = date.year.toString();
      final monthKey = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      final dayKey = w.date;
      grouped.putIfAbsent(yearKey, () => {});
      grouped[yearKey]!.putIfAbsent(monthKey, () => {});
      grouped[yearKey]![monthKey]!.putIfAbsent(dayKey, () => []).add(w);
    }

    final List<YearGroup<WorkoutEntry>> yearGroups = [];
    final years = grouped.keys.toList()..sort((a, b) => b.compareTo(a));
    for (final yearKey in years) {
      final months = grouped[yearKey]!;
      final monthKeys = months.keys.toList()..sort((a, b) => b.compareTo(a));
      final monthGroupList = <MonthGroup<WorkoutEntry>>[];
      for (final monthKey in monthKeys) {
        final daysInMonth = months[monthKey]!;
        final dayKeys = daysInMonth.keys.toList()..sort();
        final dayGroupList = <DayGroup<WorkoutEntry>>[];
        for (final dayKey in dayKeys) {
          final dayWorkouts = daysInMonth[dayKey]!;
          dayWorkouts.sort((a, b) {
            final byOrder = a.order.compareTo(b.order);
            return byOrder != 0 ? byOrder : a.id.compareTo(b.id);
          });
          dayGroupList.add(
            DayGroup<WorkoutEntry>(date: dayKey, items: dayWorkouts),
          );
        }
        final parts = monthKey.split('-');
        final year = int.parse(parts[0]);
        final month = int.parse(parts[1]);
        monthGroupList.add(
          MonthGroup<WorkoutEntry>(
            year: year,
            month: month,
            days: dayGroupList,
          ),
        );
      }
      yearGroups.add(
        YearGroup<WorkoutEntry>(
          year: int.parse(yearKey),
          months: monthGroupList,
        ),
      );
    }

    _yearGroups = yearGroups;
    setState(() {});
  }

  void _expandToDate(DateTime date, {bool expandGroups = false}) {
    final yearKey = date.year.toString();
    // Ключ месяца — в том же формате, что использует UI (см. `monthKey`
    // в build: '${year}-${month}'): с ведущим нулём он не совпадал бы
    // для января–сентября, и месяц не раскрывался.
    final monthKey = '${date.year}-${date.month}';
    final dayKey = DateFormat('yyyy-MM-dd').format(date);
    _expandedYears.add(yearKey);
    _expandedMonths.add(monthKey);
    _expandedDays.add(dayKey);
    _lastExpandedDay = dayKey; // рабочий день = только что раскрытый
    if (expandGroups) _expandGroupsForDate(dayKey);
  }

  /// Раскрывает день целевой записи.
  ///
  /// Остальные годы/месяцы/дни сворачиваются: так целевой день оказывается
  /// близко к верху списка, а прокрутка — предсказуемой. Если запись не
  /// найдена (другой профиль, удалена), журнал открывается как обычно.
  ///
  /// Возвращает id цели, если её удалось найти.
  int? _applyInitialTarget() {
    final targetId = widget.initialWorkoutEntryId;
    if (targetId == null) return null;

    final target = _findEntry(targetId);
    if (target == null) return null;

    _expandedYears.clear();
    _expandedMonths.clear();
    _expandedDays.clear();
    _expandedExerciseGroups.clear();

    final date = DateTime.parse(target.date);
    _targetYearIndex = _yearGroups.indexWhere((g) => g.year == date.year);

    _expandToDate(date, expandGroups: true);
    _highlightedWorkoutId = targetId;
    return targetId;
  }

  WorkoutEntry? _findEntry(int id) {
    for (final entry in _entries) {
      if (entry.id == id) return entry;
    }
    return null;
  }

  /// Докручивает список к подсвеченной записи.
  ///
  /// `ListView.builder` ленивый: элемент года может быть ещё не построен
  /// (кэш ~250 px), поэтому сначала прокручиваем к вычисленной позиции
  /// года, и только потом ждём, пока появится ключ самой записи.
  /// Высота свёрнутого года зависит от `typo.year` и масштаба текста,
  /// поэтому оценка считается, а не берётся константой; попытки со
  /// смещением ±120 px перекрывают погрешность оценки.
  Future<void> _revealTarget() async {
    if (!mounted) return;

    final yearIndex = _targetYearIndex;
    if (yearIndex == null || yearIndex < 0) return;

    final typo = AppTypography.of(context);
    final estimated =
        MediaQuery.textScalerOf(context).scale(typo.year.toDouble()) * 1.8 + 12;
    // Однострочный `ListTile` в M3 — 56 px.
    final rowHeight = estimated < 56 ? 56.0 : estimated;
    final tipsOffset = _store.workoutTipsVisible ? 1 : 0;
    final base = (yearIndex + tipsOffset) * rowHeight;

    const drifts = <double>[0, -120, 120];
    for (var attempt = 0; attempt < 8; attempt++) {
      if (!mounted) return;
      final targetContext = _targetEntryKey.currentContext;
      if (targetContext != null && targetContext.mounted) {
        await Scrollable.ensureVisible(
          targetContext,
          alignment: 0.3,
          duration: const Duration(milliseconds: 200),
        );
        return;
      }
      if (_scrollController.hasClients) {
        final offset = (base + drifts[attempt % drifts.length]).clamp(
          0.0,
          _scrollController.position.maxScrollExtent,
        );
        _scrollController.jumpTo(offset);
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  /// Раскрывает группы целевой даты, у которых ≥ 2 записей.
  ///
  /// Источник — store, а не `_entries`: часть вызовов идёт до `_refreshData`
  /// (repeat-пути), а копии к этому моменту уже записаны.
  void _expandGroupsForDate(String date) {
    final counts = <int, int>{};
    for (final w in _store.workouts) {
      if (w.date != date) continue;
      counts[w.exerciseId] = (counts[w.exerciseId] ?? 0) + 1;
    }
    counts.forEach((exerciseId, count) {
      if (count >= 2) {
        _expandedExerciseGroups.add(_exerciseGroupKey(date, exerciseId));
      }
    });
  }

  String _exerciseGroupKey(String date, int exerciseId) => '$date|$exerciseId';

  /// Восстанавливает запись после Undo и раскрывает её группу.
  ///
  /// `_refreshData` снимает раскрытие, когда в группе осталось < 2 записей.
  /// После удаления из раскрытой пары группа временно становится одиночной,
  /// поэтому без повторного раскрытия восстановленная запись осталась бы
  /// скрытой. Ключ добавляется только после успешного restore; для одиночной
  /// записи его снимает ближайший `_refreshData` (заголовка у неё нет).
  Future<void> _restoreWorkout(WorkoutEntry workout) async {
    await _store.restoreWorkout(workout);
    if (!mounted) return;
    _expandedExerciseGroups.add(
      _exerciseGroupKey(workout.date, workout.exerciseId),
    );
  }

  void _toggleExerciseGroup(String date, int exerciseId) {
    // Отложенный одиночный тап по карточке не должен «выстрелить» уже после
    // сворачивания: иначе выделение появится у скрытой записи.
    _cancelPendingCardTap();
    final key = _exerciseGroupKey(date, exerciseId);
    setState(() {
      if (_expandedExerciseGroups.remove(key)) {
        final idsInGroup = <int>{
          for (final w in _entries)
            if (w.date == date && w.exerciseId == exerciseId) w.id,
        };
        _selectedIds.removeWhere(idsInGroup.contains);
        if (_selectedIds.isEmpty) _selectedDate = null;
      } else {
        _expandedExerciseGroups.add(key);
      }
    });
  }

  void _clearSelection() {
    if (!mounted) return;
    setState(() {
      _selectedIds.clear();
      _selectedDate = null;
    });
  }

  /// Обработчик тапа по карточке записи.
  ///
  /// Логика:
  ///  - если в текущем выделении записи из другого дня — снимаем их;
  ///  - переключает выделение текущей записи;
  ///  - тап делает этот день «рабочим» (_lastExpandedDay).
  void _handleCardTap(WorkoutEntry workout) {
    // Запись могла исчезнуть между тапом и срабатыванием таймера
    // одиночного тапа (300 мс): удаление из соседнего экрана, каскад,
    // restore/import, смена профиля. Мёртвый id в выборе недопустим —
    // кнопки «Изменить/Перенести/Удалить» рисуются по `_selectedIds`.
    if (firstWhereOrNull(_entries, (e) => e.id == workout.id) == null) {
      return;
    }
    setState(() {
      final isSelected = _selectedIds.contains(workout.id);

      // Выделение из другого дня — сначала снимаем его.
      if (!isSelected &&
          _selectedDate != null &&
          _selectedDate != workout.date) {
        _selectedIds.clear();
      }

      if (isSelected) {
        _selectedIds.remove(workout.id);
        if (_selectedIds.isEmpty) _selectedDate = null;
      } else {
        _selectedIds.add(workout.id);
        _selectedDate = workout.date;
      }

      // Тап делает этот день рабочим.
      _lastExpandedDay = workout.date;
    });
  }

  /// Отменяет ещё не сработавший одиночный тап по карточке.
  ///
  /// Нижние кнопки журнала вызывают это первым делом: иначе тап по
  /// карточке и сразу тап по кнопке приводят к тому, что через
  /// [kCardSingleTapDelayMs] карточка «задним числом» выделяется —
  /// уже после открытия диалога/смены экрана («фантомное выделение»).
  void _cancelPendingCardTap() {
    _cardSingleTapTimer?.cancel();
    _cardSingleTapTimer = null;
    _cardPendingSingleTapId = null;
  }

  /// Тап по карточке. Сам решает, одиночный он или двойной:
  ///  - первый тап по карточке A → запускает таймер на [kCardSingleTapDelayMs];
  ///  - второй тап по A до истечения таймера → двойной тап (toggle isExec),
  ///    таймер отменяется, одиночное выделение НЕ выполняется;
  ///  - таймер истёк → одиночный тап ([_handleCardTap]);
  ///  - тап по другой карточке B при тикающем таймере A → тап A
  ///    фиксируется как одиночный немедленно, для B стартует свой таймер.
  void _onCardTap(WorkoutEntry workout) {
    // Второй тап по той же карточке → двойной тап.
    if (_cardSingleTapTimer != null && _cardPendingSingleTapId == workout.id) {
      _cancelPendingCardTap();
      _toggleExecution(workout);
      return;
    }

    // Тап по другой карточке при тикающем таймере — фиксируем
    // предыдущий одиночный тап сразу, чтобы не потерять его.
    if (_cardSingleTapTimer != null && _cardPendingSingleTapId != null) {
      final pendingId = _cardPendingSingleTapId!;
      _cancelPendingCardTap();
      final pending = _entries.where((e) => e.id == pendingId).toList();
      if (pending.isNotEmpty) {
        _handleCardTap(pending.first);
      }
    }

    // Стартуем таймер одиночного тапа для текущей карточки.
    _cardPendingSingleTapId = workout.id;
    _cardSingleTapTimer = Timer(
      const Duration(milliseconds: kCardSingleTapDelayMs),
      () {
        _cardSingleTapTimer = null;
        _cardPendingSingleTapId = null;
        if (mounted) _handleCardTap(workout);
      },
    );
  }

  /// Калории для запланированного упражнения из тренировочного дня.
  ///
  /// Возвращает 0, если:
  ///  - упражнение кардио — силовая формула (MET по %1RM) к нему
  ///    неприменима, отдельной формулы для кардио пока нет;
  ///  - вес пользователя не задан — не из чего считать;
  ///  - `planned.sets <= 0` — формула даст отрицательный результат,
  ///    даже для силового упражнения.
  ///
  /// Во всех остальных случаях — `CalorieCalculator.calculate`.
  double _caloriesForPlanned(PlannedExercise planned) {
    final isCardio = _exerciseIsCardio[planned.exerciseId] ?? false;
    if (isCardio || _userWeight <= 0 || planned.sets <= 0) {
      return 0.0;
    }
    return CalorieCalculator.calculate(
      sets: planned.sets,
      reps: planned.reps,
      weight: planned.weight.toDouble(),
      bodyWeightKg: _userWeight,
    );
  }

  /// Двойной тап: следующий шаг выполнения записи.
  ///
  /// Логика шага — в чистой [advanceExecution] (см. её правила), здесь
  /// только оркестрация: свежее состояние, защита от параллельных
  /// тапов, запись, затем таймер отдыха.
  ///
  /// Порядок «сначала запись, потом таймер» — при ошибке записи таймер
  /// не стартует и не останавливается (иначе UI расходится с данными).
  Future<void> _toggleExecution(WorkoutEntry workout) async {
    // Защита от параллельных двойных тапов по одной записи.
    if (!_executionInFlight.add(workout.id)) return;
    try {
      // Перечитываем запись по id из store: между тапом и обработкой
      // могли пройти restore/import/правка/удаление, и снимок из build
      // (`_entries`) уже устарел.
      final current = firstWhereOrNull(
        _store.workouts,
        (w) => w.id == workout.id,
      );
      if (current == null) return;

      final trackSets = _store.settings?.trackSetsProgress ?? false;
      final autoStart = _store.settings?.autoStartRestTimer ?? false;
      final step = advanceExecution(
        current,
        trackSets: trackSets,
        autoRestTimer: trackSets && autoStart,
      );

      final safe = await safeStoreCall<void>(
        context: context,
        action: 'изменить статус выполнения',
        call: () => _store.updateWorkout(step.entry.id, step.entry),
      );
      if (safe is! Ok || !mounted) return;

      // Таймер — только после успешной записи.
      if (step.stopRestTimer && _timer.isActive) _timer.stop();
      if (step.startRestTimer) _startRestTimer();

      // markDoubleTapSeen — fire-and-forget, не критичен: ошибка/карантин
      // не должны отменять уже сохранённый toggle выполнения.
      if (_store.canMutate) {
        unawaited(
          safeStoreCall<void>(
            context: context,
            action: 'отметить подсказку',
            call: () => _store.markDoubleTapSeen(),
          ),
        );
      }
      await _refreshData();
    } finally {
      _executionInFlight.remove(workout.id);
    }
  }

  /// Автостарт таймера отдыха на последнее сохранённое значение.
  ///
  /// `RestTimerController.start` бросает `ArgumentError` на длительности
  /// вне 10..3600 (битое/старое значение в `settings.json`) — автостарт
  /// в этом случае пропускается, UI не падает.
  void _startRestTimer() {
    final seconds =
        _store.settings?.restDurationSeconds ?? kDefaultRestDurationSeconds;
    try {
      _timer.start(seconds);
    } on ArgumentError {
      debugPrint('[WorkoutTable] auto rest timer skipped: $seconds s');
    }
  }

  /// Дата по умолчанию для новой записи:
  /// последний раскрытый или тапнутый день, иначе — сегодня.
  DateTime _workingDate() {
    if (_lastExpandedDay == null) return DateTime.now();
    try {
      return DateTime.parse(_lastExpandedDay!);
    } catch (_) {
      return DateTime.now();
    }
  }

  /// Статистика по дню: сколько всего, сколько выполнено, суммарный тоннаж.
  ({int total, int done, double tonnage}) _dayStats(
    List<WorkoutEntry> workouts,
  ) {
    int done = 0;
    double tonnage = 0;
    for (final w in workouts) {
      if (w.isExec) done++;
      tonnage += w.weight * w.reps * w.sets;
    }
    return (total: workouts.length, done: done, tonnage: tonnage);
  }

  /// Компактная подпись под датой: статус выполнения и тоннаж.
  Widget _buildDaySubtitle(
    List<WorkoutEntry> workouts, {
    bool isCollapsed = false,
  }) {
    final stats = _dayStats(workouts);
    final spans = <TextSpan>[];

    if (stats.total == 0) {
      // Пустой день — маловероятно, но защищаемся.
      return const SizedBox.shrink();
    }

    final styles = JournalTextStyles(
      typo: AppTypography.of(context),
      textTheme: Theme.of(context).textTheme,
    );
    final colors = AppColors.of(context);
    final colorScheme = Theme.of(context).colorScheme;

    if (stats.done == stats.total) {
      spans.add(
        TextSpan(
          text: '✅ Выполнено ${stats.done} из ${stats.total}',
          style: TextStyle(color: colors.successText),
        ),
      );
    } else if (stats.done == 0) {
      final countLabel =
          '${stats.total} ${pluralRu(stats.total, 'упражнение', 'упражнения', 'упражнений')}';
      spans.add(
        TextSpan(
          text: isCollapsed ? '❌ $countLabel' : countLabel,
          style: TextStyle(color: colorScheme.onSurface.withAlpha(160)),
        ),
      );
    } else {
      spans.add(
        TextSpan(
          text: '◐ Выполнено ${stats.done} из ${stats.total}',
          style: TextStyle(color: colors.warningText),
        ),
      );
    }

    if (stats.tonnage > 0) {
      spans.add(
        TextSpan(
          text: '  ·  Тоннаж: ${stats.tonnage.toStringAsFixed(0)} кг',
          style: TextStyle(color: colorScheme.onSurface.withAlpha(140)),
        ),
      );
    }

    return Text.rich(
      TextSpan(children: spans),
      style: styles.daySubtitle,
      key: ValueKey('workoutDaySummary|${workouts.first.date}'),
    );
  }

  Future<void> _changeDateForSelected(DateTime newDate) async {
    if (_selectedIds.isEmpty) return;
    final dateStr = DateFormat('yyyy-MM-dd').format(newDate);
    final existingOnDate = _store.workouts
        .where((w) => w.date == dateStr)
        .toList();
    int nextOrder = existingOnDate.isEmpty
        ? 1
        : existingOnDate.map((w) => w.order).reduce((a, b) => a > b ? a : b) +
              1;

    final updates = <int, WorkoutEntry>{};
    for (final id in _selectedIds) {
      final oldEntry = firstWhereOrNull(_entries, (e) => e.id == id);
      // Запись исчезла — пропускаем; если исчезли все, store не вызываем.
      if (oldEntry == null) continue;
      updates[id] = oldEntry.copyWith(date: dateStr, order: nextOrder++);
    }
    if (updates.isEmpty) return;
    final result = await safeStoreCall<void>(
      context: context,
      action: 'перенести записи',
      call: () => _store.updateWorkoutsBatch(updates),
    );
    if (result is! Ok || !mounted) return;
    await _refreshData();
    if (!mounted) return;
    _clearSelection();
    _expandToDate(newDate, expandGroups: true);
    setState(() {});
  }

  /// Перенос выделенных записей на выбранную дату — с подтверждением.
  ///
  /// Undo для переноса нет (Undo есть только у удаления), поэтому это
  /// единственное необратимое действие журнала, доступное двумя тапами.
  /// Путь доступен только при `_selectedIds.length > 1`: при одной
  /// записи кнопка открывает редактирование (`_editEntry`).
  ///
  /// `confirmKey` вместо текста — в дереве уже есть кнопка тулбара
  /// «Перенести», поэтому `find.text('Перенести')` дал бы «too many
  /// elements».
  Future<void> _showChangeDateDialog() async {
    if (_selectedIds.isEmpty) return;
    final picked = await _showDatePickerRu(context: context);
    if (picked == null || !mounted) return;

    final dateStr = DateFormat('dd.MM.yyyy').format(picked);
    final n = _selectedIds.length;
    final ok = await showConfirmDeleteDialog(
      context: context,
      title: 'Перенести записи?',
      content:
          'Будет перенесено $n '
          '${pluralRu(n, 'запись', 'записи', 'записей')} на $dateStr.\n\n'
          'Это действие нельзя отменить.',
      confirmLabel: 'Перенести',
      confirmColor: Theme.of(context).colorScheme.primary,
      confirmKey: const Key('workoutTable_confirmMoveButton'),
    );
    if (!ok || !mounted) return;
    await _changeDateForSelected(picked);
  }

  Future<void> _createTrainingDayFromSelected() async {
    _cancelPendingCardTap();
    if (_selectedIds.isEmpty) return;
    final selectedEntries =
        _entries.where((e) => _selectedIds.contains(e.id)).toList()
          ..sort((a, b) {
            final byDate = a.date.compareTo(b.date);
            if (byDate != 0) return byDate;
            return a.order.compareTo(b.order);
          });
    if (selectedEntries.isEmpty) return;

    final exercises = selectedEntries.map((e) {
      return PlannedExercise(
        id: 0,
        exerciseId: e.exerciseId,
        sets: e.sets,
        reps: e.reps,
        weight: e.weight,
        position: 0,
        targetWeight: e.targetWeight,
        intensity: e.intensity,
        duration: e.duration,
      );
    }).toList();

    final savedId = await showTrainingDayDialog(
      context: context,
      store: _store,
      initialExercises: exercises,
      initialName: '',
    );

    if (savedId != null) {
      await _refreshData();
      _clearSelection();
    }
  }

  Future<void> _showEntryDialog({WorkoutEntry? entry}) async {
    if (!mounted) return;

    final result = await showDialog<WorkoutEntryDialogResult>(
      context: context,
      builder: (context) => WorkoutEntryDialog(
        store: _store,
        entry: entry,
        isEditing: entry != null,
        initialDate: entry == null ? _workingDate() : null,
        allowMultiDate: entry == null,
        pickDate: widget.pickDate,
      ),
    );

    if (result == null) return;
    // После await диалога виджет мог размонтироваться
    // (`use_build_context_synchronously` для всех веток ниже).
    if (!mounted) return;

    if (result.isEditing && entry != null) {
      final double calories = (result.isCardio || _userWeight <= 0)
          ? 0.0
          : CalorieCalculator.calculate(
              sets: result.sets,
              reps: result.reps,
              weight: result.weight,
              bodyWeightKg: _userWeight,
            );
      // Копия существующей записи: берём её через `copyWith`, чтобы поля,
      // которых нет в форме (profileId и всё, что появится в модели позже),
      // не обнулялись. Количество подходов меняет `applySetsEdit` —
      // единственная точка правил «обрезать прогресс / пересчитать
      // isExec», чтобы форма не дублировала их inline.
      final newSets = result.isCardio ? 0 : result.sets;
      final updatedEntry = applySetsEdit(entry, newSets: newSets).copyWith(
        date: result.selectedDate,
        exerciseId: result.exerciseId,
        reps: result.isCardio ? 0 : result.reps,
        weight: result.isCardio ? 0.0 : result.weight,
        calories: calories,
        isExtra: result.isExtra,
        order: result.existingOrder,
        targetWeight: result.isCardio ? 0.0 : result.targetWeight,
        intensity: result.isCardio ? result.intensity : 0,
        duration: result.isCardio ? result.duration : 0,
        comment: result.comment,
      );
      final safe = await safeStoreCall<void>(
        context: context,
        action: 'изменить тренировку',
        call: () => _store.updateWorkout(result.existingEntryId!, updatedEntry),
      );
      if (safe is! Ok || !mounted) return;
      await _refreshData();
      if (!mounted) return;
      _expandToDate(DateTime.parse(result.selectedDate), expandGroups: true);
      setState(() {});
      return;
    }

    final double calories = (result.isCardio || _userWeight <= 0)
        ? 0.0
        : CalorieCalculator.calculate(
            sets: result.sets,
            reps: result.reps,
            weight: result.weight,
            bodyWeightKg: _userWeight,
          );

    final dates = result.selectedDates;
    final entries = <WorkoutEntry>[];
    if (result.isFromDay) {
      for (final date in dates) {
        for (final planned in result.exercisesFromDay!) {
          final isCardio = _exerciseIsCardio[planned.exerciseId] ?? false;
          // Создание с нуля из тренировочного дня (не копия) — конструктор.
          entries.add(
            WorkoutEntry(
              id: 0,
              date: date,
              exerciseId: planned.exerciseId,
              sets: isCardio ? 0 : planned.sets,
              reps: isCardio ? 0 : planned.reps,
              weight: isCardio ? 0.0 : planned.weight,
              calories: _caloriesForPlanned(planned),
              order: 0, // batch назначит последовательно по каждой дате
              targetWeight: isCardio ? 0.0 : planned.targetWeight,
              intensity: isCardio ? planned.intensity : 0,
              duration: isCardio ? planned.duration : 0,
            ),
          );
        }
      }
    } else {
      for (final date in dates) {
        // Создание с нуля из формы (не копия) — конструктор.
        entries.add(
          WorkoutEntry(
            id: 0,
            date: date,
            exerciseId: result.exerciseId,
            sets: result.isCardio ? 0 : result.sets,
            reps: result.isCardio ? 0 : result.reps,
            weight: result.isCardio ? 0.0 : result.weight,
            calories: calories,
            isExtra: result.isExtra,
            order: 0, // batch назначит последовательно по каждой дате
            targetWeight: result.isCardio ? 0.0 : result.targetWeight,
            intensity: result.isCardio ? result.intensity : 0,
            duration: result.isCardio ? result.duration : 0,
            comment: result.comment,
          ),
        );
      }
    }

    if (dates.length > 1) {
      final ok = await showConfirmDeleteDialog(
        context: context,
        title: 'Добавить записи?',
        content:
            'Будет добавлено ${entries.length} '
            '${pluralRu(entries.length, 'запись', 'записи', 'записей')} '
            'на ${dates.length} '
            '${pluralRu(dates.length, 'дату', 'даты', 'дат')}.',
        confirmLabel: 'Добавить',
        confirmColor: Theme.of(context).colorScheme.primary,
        confirmKey: const Key('workoutTable_confirmAddButton'),
      );
      if (!ok || !mounted) return;
    }

    final safe = await safeStoreCall<int>(
      context: context,
      action: 'добавить тренировку',
      call: () => _store.addWorkoutsBatch(entries),
    );
    if (safe is! Ok || !mounted) return;
    await _refreshData();
    if (!mounted) return;
    _expandToDate(DateTime.parse(dates.first), expandGroups: true);
    setState(() {});
  }

  void _addEntry() {
    _cancelPendingCardTap();
    if (_exerciseNames.isEmpty) {
      if (mounted) {
        MessageNotifier.showError(
          'Сначала добавьте упражнения в справочник (меню -> Справочник упражнений)',
          context,
        );
      }
      return;
    }
    _showEntryDialog();
  }

  /// Копирует выделенные записи на выбранную дату.
  ///
  /// Дата и подтверждение — в одном диалоге [_RepeatDateDialog].
  /// Если на выбранную дату уже есть записи — сводка в диалоге
  /// предупреждает, новые дописываются после них. После операции
  /// выделение снимается, список разворачивается на выбранную дату.
  Future<void> _repeatSelected() async {
    if (_selectedIds.isEmpty) return;
    final count = _selectedIds.length;

    final picked = await showDialog<List<DateTime>>(
      context: context,
      builder: (dialogContext) => _RepeatDateDialog(
        initialDate: DateTime.now(),
        pickDate: widget.pickDate,
        title: 'Повторить выбранные?',
        description:
            'Будет скопировано упражнений: $count.\n'
            'Все копии будут помечены как «не выполнено».',
        targetCountBuilder: (d) {
          final s = DateFormat('yyyy-MM-dd').format(d);
          return _entries.where((w) => w.date == s).length;
        },
        summaryBuilder: (d, n) {
          final s = DateFormat('yyyy-MM-dd').format(d);
          final noun = pluralRu(n, 'запись', 'записи', 'записей');
          return n > 0
              ? 'На $s уже есть $n $noun — новые добавятся после них.'
              : 'На $s записей нет — будут созданы новые.';
        },
      ),
    );

    if (picked == null || !mounted) return;

    final safe = await safeStoreCall<int>(
      context: context,
      action: 'повторить выбранные записи',
      call: () => _store.repeatSelectedWorkoutsMulti(
        workoutIds: _selectedIds.toList(),
        targetDates: picked,
      ),
    );
    if (safe is! Ok<int> || !mounted) return;
    final added = safe.value;

    if (added > 0) {
      for (final d in picked) {
        _expandToDate(d, expandGroups: true);
      }
      await _refreshData();
      if (mounted) {
        MessageNotifier.showInfo('Добавлено упражнений: $added', context);
      }
    } else {
      MessageNotifier.showInfo(
        'Не удалось скопировать выделенные записи.',
        context,
      );
    }

    _clearSelection();
  }

  /// Сценарий 1: выделены записи — делегирует в [_repeatSelected].
  /// Сценарий 2: без выделения — копирует последнюю тренировку
  /// **строго до выбранной даты** на выбранную дату.
  ///
  /// Дата и подтверждение — в одном диалоге [_RepeatDateDialog].
  /// Сводка в диалоге показывает источник (последняя тренировка до
  /// выбранной даты) и предупреждение, если дата занята.
  Future<void> _repeatLast() async {
    _cancelPendingCardTap();
    // Сценарий 1: выделены конкретные записи — копируем их.
    if (_selectedIds.isNotEmpty) {
      await _repeatSelected();
      return;
    }

    // Сценарий 2: без выделения — копируем последнюю тренировку.
    if (_entries.isEmpty) return;

    final picked = await showDialog<List<DateTime>>(
      context: context,
      builder: (dialogContext) => _RepeatDateDialog(
        initialDate: DateTime.now(),
        pickDate: widget.pickDate,
        title: 'Повторить тренировку?',
        description:
            'Будет скопирована последняя тренировка строго до выбранной даты.',
        targetCountBuilder: (d) {
          final s = DateFormat('yyyy-MM-dd').format(d);
          return _entries.where((w) => w.date == s).length;
        },
        summaryBuilder: (d, n) {
          final s = DateFormat('yyyy-MM-dd').format(d);
          final earlier = _entries
              .where((w) => w.date.compareTo(s) < 0)
              .toList();
          if (earlier.isEmpty) {
            return 'Нет более ранних записей для повтора на $s.';
          }
          final lastDate = earlier
              .map((w) => w.date)
              .reduce((a, b) => a.compareTo(b) >= 0 ? a : b);
          final lastCount = earlier.where((w) => w.date == lastDate).length;
          final exercisesLabel = pluralRu(
            lastCount,
            'упражнение',
            'упражнения',
            'упражнений',
          );
          final recordsLabel = pluralRu(n, 'запись', 'записи', 'записей');
          final occupied = n > 0
              ? '\n\nНа $s уже есть $n $recordsLabel — новые добавятся после них.'
              : '';
          return 'Источник: $lastCount $exercisesLabel с $lastDate.$occupied';
        },
      ),
    );

    if (picked == null || !mounted) return;

    // Информативное предупреждение для дат без более ранних записей.
    final emptyDates = <String>[];
    for (final d in picked) {
      final s = DateFormat('yyyy-MM-dd').format(d);
      if (!_entries.any((w) => w.date.compareTo(s) < 0)) {
        emptyDates.add(s);
      }
    }

    // Массовый ввод — один атомарный батч по всем датам (§397).
    final safe = await safeStoreCall<int>(
      context: context,
      action: 'повторить тренировку',
      call: () => _store.repeatLastWorkoutMulti(targetDates: picked),
    );
    if (safe is! Ok<int> || !mounted) return;
    final added = safe.value;

    if (added > 0) {
      for (final d in picked) {
        _expandToDate(d, expandGroups: true);
      }
      await _refreshData();
      if (mounted) {
        MessageNotifier.showInfo('Добавлено упражнений: $added', context);
      }
    } else if (emptyDates.isNotEmpty) {
      // Ни одной даты не удалось повторить — источник отсутствовал.
      final joined = emptyDates.join(', ');
      MessageNotifier.showInfo(
        'Нет более ранних записей для повтора на $joined.',
        context,
      );
    } else {
      MessageNotifier.showInfo(
        'Не удалось скопировать последнюю тренировку.',
        context,
      );
    }
  }

  void _editEntry() {
    _cancelPendingCardTap();
    if (_selectedIds.isEmpty) {
      MessageNotifier.showInfo(
        'Сначала выберите одну или несколько тренировок',
        context,
      );
      return;
    }
    if (_selectedIds.length == 1) {
      final id = _selectedIds.first;
      final entry = firstWhereOrNull(_entries, (e) => e.id == id);
      // Запись исчезла, а выбор ещё не спрунен (гонка) — не падаем.
      if (entry == null) return;
      _showEntryDialog(entry: entry);
    } else {
      _showChangeDateDialog();
    }
  }

  Future<void> _deleteEntry() async {
    _cancelPendingCardTap();
    if (_selectedIds.isEmpty) {
      MessageNotifier.showInfo(
        'Сначала выберите тренировки для удаления',
        context,
      );
      return;
    }

    // Снимок ДО удаления. После _clearSelection и _refreshData
    // контекст выделения будет потерян.
    final deleted = _entries.where((e) => _selectedIds.contains(e.id)).toList();

    final controller = DeleteController<WorkoutEntry>(
      context: context,
      deleteOne: (w) => _store.deleteWorkout(w.id),
      restoreOne: _restoreWorkout,
      refresh: _refreshData,
      bulkDelete: (items) =>
          _store.bulkDeleteWorkouts(items.map((e) => e.id).toList()),
    );

    final ok = await controller.delete(
      items: deleted,
      title: 'Удалить тренировки?',
      contentWidget: _buildDeletePreview(deleted),
      successMessage: 'Удалено: ${deleted.length}',
    );

    if (ok) _clearSelection();
  }

  /// Превью для диалога удаления: заголовок «Будет удалено N записей:»
  /// (для одного элемента — «Будет удалена 1 запись:»)
  /// + до 10 строк «• {date} — {exerciseName}[ (кардио)]» + «… и ещё N»
  /// + подсказка про Undo.
  ///
  /// Сортировка — по `(date, order)`, чтобы пользователь узнал свой
  /// день. Строки ограничены 10: диалог не должен вырастать на 100+
  /// строк (для bulk-выделения всего дня). `maxHeight` диалога —
  /// 60% экрана (см. `showConfirmDeleteDialog`), 10 строк помещаются.
  Widget _buildDeletePreview(List<WorkoutEntry> items) {
    const maxVisible = 10;
    final sorted = List<WorkoutEntry>.from(items)
      ..sort((a, b) {
        final byDate = a.date.compareTo(b.date);
        if (byDate != 0) return byDate;
        return a.order.compareTo(b.order);
      });
    final visible = sorted.take(maxVisible).toList();
    final hidden = sorted.length - visible.length;
    final countLabel = pluralRu(sorted.length, 'запись', 'записи', 'записей');
    // Согласование глагола с числом: «Будет удалена 1 запись»,
    // «Будет удалено 2 записи».
    final deleteVerb = pluralRu(sorted.length, 'удалена', 'удалено', 'удалено');

    String exerciseLabel(WorkoutEntry w) {
      final name = _exerciseIdToName[w.exerciseId] ?? '?';
      return (_exerciseIsCardio[w.exerciseId] ?? false)
          ? '$name (кардио)'
          : name;
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Будет $deleteVerb ${sorted.length} $countLabel:'),
        const SizedBox(height: 8),
        for (final w in visible)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text('• ${w.date} — ${exerciseLabel(w)}'),
          ),
        if (hidden > 0) ...[
          const SizedBox(height: 4),
          Text(
            '… и ещё $hidden',
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        ],
        const SizedBox(height: 12),
        Text(
          'Это действие можно будет отменить.',
          style: TextStyle(
            fontSize: 12,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  /// Показывает диалог-расшифровку цифр в карточке тренировки.
  /// Содержимое зависит от типа упражнения (силовое / кардио).
  Future<void> _showCardLegend({required bool isCardio}) async {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Что значат цифры?'),
        content: SingleChildScrollView(
          child: isCardio
              ? const CardioCardLegend()
              : const StrengthCardLegend(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  void _showMoveMenu(
    BuildContext context,
    WorkoutEntry workout,
    List<WorkoutEntry> dayWorkouts,
  ) {
    final index = dayWorkouts.indexWhere((w) => w.id == workout.id);
    final canMoveUp = index > 0;
    final canMoveDown = index < dayWorkouts.length - 1;
    final isCardio = _exerciseIsCardio[workout.exerciseId] ?? false;

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.show_chart),
                title: const Text('Прогресс'),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProgressChartScreen(
                        initialExerciseId: workout.exerciseId,
                      ),
                    ),
                  );
                },
              ),
              if (canMoveUp)
                ListTile(
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Переместить вверх'),
                  onTap: () {
                    Navigator.pop(context);
                    _moveWorkoutUp(workout, dayWorkouts);
                  },
                ),
              if (canMoveDown)
                ListTile(
                  leading: const Icon(Icons.arrow_downward),
                  title: const Text('Переместить вниз'),
                  onTap: () {
                    Navigator.pop(context);
                    _moveWorkoutDown(workout, dayWorkouts);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.help_outline),
                title: const Text('Что значат цифры?'),
                onTap: () {
                  Navigator.pop(context);
                  _showCardLegend(isCardio: isCardio);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildWorkoutTile(
    WorkoutEntry workout,
    List<WorkoutEntry> dayWorkouts, {
    EdgeInsets? margin,
    bool highlighted = false,
  }) {
    final oneRM = CalorieCalculator.calculate1RM(workout.weight, workout.reps);
    final fiveRM = CalorieCalculator.calculate5RM(workout.weight, workout.reps);
    final isExecuted = workout.isExec;
    final isCardio = _exerciseIsCardio[workout.exerciseId] ?? false;
    final isSelected = _selectedIds.contains(workout.id);
    final exerciseName = _normalizeTitleText(
      _exerciseIdToName[workout.exerciseId] ?? '?',
    );
    final displayName = isCardio ? '$exerciseName (кардио)' : exerciseName;
    final categoryName = _normalizeTitleText(
      _exerciseIdToCategoryName[workout.exerciseId] ?? '',
    );

    // Объявлено в начале: используется в spans (diff, статус) и в cardColor.
    final colors = AppColors.of(context);
    final styles = JournalTextStyles(
      typo: AppTypography.of(context),
      textTheme: Theme.of(context).textTheme,
    );
    final titleStyle = styles.cardTitle.copyWith(
      color: isSelected ? Theme.of(context).colorScheme.primary : null,
    );

    final spans = <TextSpan>[];
    spans.add(TextSpan(text: '${workout.date}  |  '));

    if (isCardio) {
      spans.add(
        TextSpan(
          text:
              'Интенсивность: ${workout.intensity}/10  |  Длительность: ${workout.duration} мин',
        ),
      );
    } else {
      spans.add(TextSpan(text: '${workout.sets}×${workout.reps}  |  '));
      spans.add(
        TextSpan(
          text: '${workout.weight} кг',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      );
      if (workout.targetWeight > 0) {
        final diff = workout.weight - workout.targetWeight;
        final diffText = (diff != 0)
            ? ', ${diff > 0 ? '+' : ''}${diff.toStringAsFixed(1)} кг'
            : '';
        spans.add(
          TextSpan(
            text: ' (цель: ${workout.targetWeight} кг$diffText)',
            style: TextStyle(
              fontStyle: FontStyle.italic,
              color: diff > 0
                  ? colors.successText
                  : (diff < 0 ? colors.warningText : null),
            ),
          ),
        );
      }
      spans.add(
        TextSpan(
          text:
              '  |  1ПМ: ${oneRM.toStringAsFixed(2)}  |  5ПМ: ${fiveRM.toStringAsFixed(2)} ',
        ),
      );

      final tonnage = workout.weight * workout.reps * workout.sets;
      final maxTonnage = _exerciseMaxTonnage[workout.exerciseId] ?? 0;
      final isRecord = maxTonnage > 0 && (tonnage - maxTonnage).abs() < 0.001;

      spans.add(
        TextSpan(text: '  |  Тоннаж: ${tonnage.toStringAsFixed(1)} кг'),
      );
      if (isRecord) {
        spans.add(
          TextSpan(
            text: ' 🏆',
            style: styles.entryEmphasis,
          ),
        );
      }
    }

    if (workout.comment.isNotEmpty) {
      spans.add(
        TextSpan(
          text: ' (${workout.comment})',
          style: styles.entryDetails.copyWith(color: Colors.grey),
        ),
      );
    }

    // Партиал «◐ Выполнено N из M» — только при включённой настройке
    // «по подходам»; при выключенной счётчик скрыт, но данные не теряются
    // (Q1 плана).
    final trackSets = _store.settings?.trackSetsProgress ?? false;
    final isPartial =
        !isExecuted &&
        trackSets &&
        workout.sets > 0 &&
        workout.completedSets > 0 &&
        workout.completedSets < workout.sets;

    spans.add(
      TextSpan(
        text: isExecuted
            ? "  ✅ Выполнено"
            : isPartial
            ? "  ◐ Выполнено ${workout.completedSets} из ${workout.sets}"
            : "  ❌ Не выполнено",
        style: TextStyle(
          color: isExecuted
              ? colors.successText
              : isPartial
              // Жёлтый, как у ◐ в дневной сводке: партиал не должен
              // сливаться с обычным текстом карточки.
              ? colors.warningText
              : Theme.of(context).colorScheme.onSurface.withAlpha(160),
        ),
      ),
    );

    // Цвет фона: статус выполнения важнее типа упражнения.
    //   Выполнено            → successBg (в dark — тёмно-зелёный)
    //   Не выполнено, кардио → warningBg (в dark — тёмно-красный)
    //   Не выполнено, обычное → по теме (без переопределения)
    final Color? cardColor = isExecuted
        ? colors.successBg
        : (isCardio ? colors.warningBg : null);

    // Полоса слева: зелёная у выполненных, серая у остальных.
    final Color stripeColor = isExecuted
        ? colors.successBorder
        : colors.neutralBorder;

    return Card(
      // Дочерние карточки группы получают свой margin: левый отступ уже
      // задаёт контейнер группы (направляющая + padding), иначе отступ
      // удвоился бы.
      margin: margin ?? const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      color: cardColor,
      clipBehavior: Clip.antiAlias,
      // Рамка целевой записи — часть формы карточки, чтобы облегать её,
      // а не внешнюю margin-коробку.
      shape: highlighted
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(
                color: AppColors.of(context).warningText,
                width: 2,
              ),
            )
          : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // Правый клик мыши на desktop → то же меню, что и long-press.
        // `markLongPressSeen` — тот же флаг («пользователь нашёл меню»),
        // семантика одинаковая для обоих способов вызова.
        // Fire-and-forget: меню открывается в любом случае, даже если
        // запись подсказки уйдёт в pending/карантин.
        onSecondaryTap: () {
          if (_store.canMutate) {
            unawaited(
              safeStoreCall<void>(
                context: context,
                action: 'отметить подсказку',
                call: () => _store.markLongPressSeen(),
              ),
            );
          }
          _showMoveMenu(context, workout, dayWorkouts);
        },
        child: Container(
          foregroundDecoration: BoxDecoration(
            border: Border(left: BorderSide(color: stripeColor, width: 2)),
          ),
          child: ListTile(
            selectedTileColor: Colors.transparent,
            leading: workout.isExtra
                ? const Icon(
                    Icons.star,
                    color: Color.fromARGB(255, 7, 255, 160),
                  )
                : null,
            title: Text.rich(
              TextSpan(
                style: titleStyle,
                children: [
                  TextSpan(
                    text: displayName,
                    style: TextStyle(fontWeight: styles.cardTitleName.fontWeight),
                  ),
                  if (categoryName.isNotEmpty)
                    TextSpan(text: ' — $categoryName'),
                ],
              ),
            ),
            subtitle: RichText(
              // `RichText` по умолчанию `TextScaler.noScaling`: без явной
              // передачи системный масштаб шрифта на данных карточки не
              // работал. `Text` с явным `fontSize` масштабируется сам.
              textScaler: MediaQuery.textScalerOf(context),
              text: TextSpan(
                style: DefaultTextStyle.of(context).style
                    .merge(styles.entryDetails),
                children: spans,
              ),
            ),
            isThreeLine: true,
            selected: isSelected,
            trailing: isSelected
                ? const Icon(Icons.check_circle, color: Colors.green)
                : null,
            onTap: () => _onCardTap(workout),
            onLongPress: () {
              if (_store.canMutate) {
                unawaited(
                  safeStoreCall<void>(
                    context: context,
                    action: 'отметить подсказку',
                    call: () => _store.markLongPressSeen(),
                  ),
                );
              }
              _showMoveMenu(context, workout, dayWorkouts);
            },
          ),
        ),
      ),
    );
  }

  /// Дети раскрытого дня: одиночные карточки и сворачиваемые группы.
  ///
  /// Группа создаётся только для 2+ записей одного `exerciseId`; одиночная
  /// запись рисуется прежней карточкой без заголовка.
  /// Строит карточку записи, а для целевой — подсвечивает и вешает ключ.
  ///
  /// Рамка задаётся формой самой `Card` (см. `highlighted` в
  /// `_buildWorkoutTile`), а не внешним контейнером: у карточки есть
  /// margin 16/4, и внешняя рамка облегала бы margin-коробку.
  Widget _buildDayEntryTile(
    WorkoutEntry workout,
    List<WorkoutEntry> dayWorkouts, {
    EdgeInsets? margin,
  }) {
    final isTarget = workout.id == _highlightedWorkoutId;
    final tile = _buildWorkoutTile(
      workout,
      dayWorkouts,
      margin: margin,
      highlighted: isTarget,
    );
    if (!isTarget) return tile;
    return KeyedSubtree(
      // Публичный ключ для тестов; `_targetEntryKey` нужен прокрутке.
      key: const Key('workoutTargetEntry'),
      child: KeyedSubtree(key: _targetEntryKey, child: tile),
    );
  }

  List<Widget> _buildDayEntries(DayGroup<WorkoutEntry> dayGroup) {
    final widgets = <Widget>[];
    for (final group in groupWorkoutEntriesByExercise(dayGroup.items)) {
      if (group.count == 1) {
        widgets.add(_buildDayEntryTile(group.items.single, dayGroup.items));
        continue;
      }
      final groupKey = _exerciseGroupKey(dayGroup.date, group.exerciseId);
      final expanded = _expandedExerciseGroups.contains(groupKey);
      widgets.add(_buildExerciseGroupHeader(dayGroup, group, expanded));
      if (expanded) {
        // Дети группы визуально вложены: сдвиг вправо + вертикальная
        // направляющая от заголовка. Иначе карточки группы не отличить от
        // одиночных записей дня.
        widgets.add(
          Container(
            key: ValueKey(
              'workoutGroupChildren|${dayGroup.date}|${group.exerciseId}',
            ),
            margin: const EdgeInsets.only(left: 20),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: AppColors.of(context).neutralBorder,
                  width: 2,
                ),
              ),
            ),
            padding: const EdgeInsets.only(left: 10, top: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final workout in group.items)
                  _buildDayEntryTile(
                    workout,
                    dayGroup.items,
                    margin: const EdgeInsets.only(right: 16, bottom: 4),
                  ),
              ],
            ),
          ),
        );
      }
    }
    return widgets;
  }

  Widget _buildExerciseGroupHeader(
    DayGroup<WorkoutEntry> dayGroup,
    WorkoutExerciseGroup group,
    bool expanded,
  ) {
    final typo = AppTypography.of(context);
    final styles = JournalTextStyles(
      typo: typo,
      textTheme: Theme.of(context).textTheme,
    );
    final colors = AppColors.of(context);
    final colorScheme = Theme.of(context).colorScheme;
    final name = _exerciseIdToName[group.exerciseId] ?? '?';
    final isCardio = _exerciseIsCardio[group.exerciseId] ?? false;
    final displayName = isCardio ? '$name (кардио)' : name;
    final summary = makeWorkoutGroupSummary(group, isCardio: isCardio);
    final allDone = summary.status == WorkoutGroupStatus.done;
    final statusColor = switch (summary.status) {
      WorkoutGroupStatus.done => colors.successText,
      WorkoutGroupStatus.partial => colors.warningText,
      WorkoutGroupStatus.none => colorScheme.onSurface.withAlpha(160),
    };
    final secondaryColor = colorScheme.onSurface.withAlpha(140);

    return Semantics(
      expanded: expanded,
      button: true,
      hint: expanded ? 'Свернуть группу' : 'Развернуть группу',
      child: Card(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        color: allDone ? colors.successBg : null,
        clipBehavior: Clip.antiAlias,
        child: Container(
          // Полоса контейнера: нейтральная, а при полном выполнении —
          // successBorder, как у выполненной карточки-записи.
          foregroundDecoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: allDone ? colors.successBorder : colors.neutralBorder,
                width: 4,
              ),
            ),
          ),
          child: ListTile(
            key: ValueKey('workoutGroup|${dayGroup.date}|${group.exerciseId}'),
            leading: Badge.count(
              count: group.count,
              backgroundColor: colorScheme.primary,
              textColor: colorScheme.onPrimary,
              child: const Icon(Icons.layers, size: 22),
            ),
            title: Text(
              formatWorkoutGroupTitle(displayName, group.count),
              style: styles.groupTitle,
            ),
            subtitle: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: summary.statusLabel,
                    style: TextStyle(color: statusColor),
                  ),
                  if (!expanded && summary.preview != null)
                    TextSpan(
                      text: ' · ${summary.preview}',
                      style: TextStyle(color: secondaryColor),
                    ),
                  if (expanded)
                    TextSpan(
                      text: ' · свернуть',
                      style: TextStyle(color: secondaryColor),
                    ),
                ],
              ),
              key: ValueKey(
                'workoutGroupSummary|${dayGroup.date}|${group.exerciseId}',
              ),
              style: styles.entryMeta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: AnimatedRotation(
              turns: expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 180),
              child: const Icon(Icons.expand_more),
            ),
            dense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 2,
            ),
            onTap: () => _toggleExerciseGroup(dayGroup.date, group.exerciseId),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());

    final showTips = _store.workoutTipsVisible;

    // Показываем баннер, если `corruptionCache` непуст: есть карантинные
    // файлы, pending без файлов или «карантин без копии»
    // (`mainQuarantined`, файлы удалены). Без этого pending-only делает
    // recovery-UI недостижимым: диалог открывается только из баннера.
    final corruptionCache = _store.corruptionCache ?? const <CorruptionInfo>[];
    final corruptionCount = corruptionCache.fold<int>(
      0,
      (s, i) => s + i.corruptFiles.length,
    );
    final hasCorruption = corruptionCache.isNotEmpty;
    final hasPending = corruptionCache.any((i) => i.hasPending);

    return Column(
      children: [
        if (hasCorruption)
          CorruptionBanner(
            count: corruptionCount,
            hasPending: hasPending,
            onTap: () => showCorruptionDialog(context: context, store: _store),
          ),
        // Частично нечитаемый файл (skippedCount > 0) — карантина нет,
        // поэтому отдельный non-dismissible баннер. Порядок: сначала
        // карантин (более тяжёлый сценарий), затем skipped.
        if (_store.hasSkippedRecords)
          SkippedRecordsBanner(
            count: _store.totalSkippedRecords,
            onTap: () =>
                showSkippedRecordsDialog(context: context, store: _store),
          ),
        // Разрешение на уведомления не выдано — сигнал таймера отдыха
        // не придёт в фоне. Non-dismissible, как и остальные системные
        // баннеры.
        ListenableBuilder(
          listenable: _timer,
          builder: (context, _) => _timer.notificationsAllowed == false
              ? const NotificationsBanner()
              : const SizedBox.shrink(),
        ),
        Expanded(
          child: _yearGroups.isEmpty
              ? EmptyState(
                  icon: Icons.fitness_center,
                  title: 'Журнал пуст',
                  message:
                      'Здесь будут ваши тренировки. Нажмите зелёную кнопку '
                      '«Добавить» внизу, чтобы записать первую. Или создайте '
                      'тренировочный день в меню «Тренировочные дни».',
                  action: ElevatedButton.icon(
                    onPressed: _store.canMutate ? _addEntry : null,
                    icon: const Icon(Icons.add),
                    label: const Text('Добавить первую тренировку'),
                  ),
                )
              : ListView.builder(
                  controller: _scrollController,
                  itemCount: _yearGroups.length + (showTips ? 1 : 0),
                  itemBuilder: (context, index) {
                    if (showTips && index == 0) {
                      return WorkoutTipsBanner(
                        onDismiss: () {
                          if (_store.canMutate) {
                            unawaited(
                              safeStoreCall<void>(
                                context: context,
                                action: 'скрыть подсказку',
                                call: () => _store.dismissWorkoutTips(),
                              ),
                            );
                          }
                        },
                      );
                    }
                    final yearIndex = showTips ? index - 1 : index;
                    final yearGroup = _yearGroups[yearIndex];
                    final yearKey = yearGroup.year.toString();
                    final isYearExpanded = _expandedYears.contains(yearKey);
                    final typo = AppTypography.of(context);
                    final styles = JournalTextStyles(
                      typo: typo,
                      textTheme: Theme.of(context).textTheme,
                    );

                    return Column(
                      children: [
                        ListTile(
                          leading: Icon(
                            isYearExpanded
                                ? Icons.expand_less
                                : Icons.expand_more,
                          ),
                          title: Text(
                            yearGroup.year.toString(),
                            style: styles.yearTitle,
                          ),
                          onTap: () {
                            setState(() {
                              if (isYearExpanded) {
                                _expandedYears.remove(yearKey);
                              } else {
                                _expandedYears.add(yearKey);
                              }
                            });
                          },
                        ),
                        if (isYearExpanded)
                          Column(
                            children: yearGroup.months.map((monthGroup) {
                              final monthKey =
                                  '${monthGroup.year}-${monthGroup.month}';
                              final isMonthExpanded = _expandedMonths.contains(
                                monthKey,
                              );
                              final monthName = DateFormat(
                                'MMMM',
                                'ru',
                              ).format(DateTime(2000, monthGroup.month));
                              return Column(
                                children: [
                                  ListTile(
                                    leading: Icon(
                                      isMonthExpanded
                                          ? Icons.expand_less
                                          : Icons.expand_more,
                                    ),
                                    title: Text(
                                      '${monthName.toUpperCase()} (${monthGroup.days.length} дн.)',
                                      style: styles.monthTitle,
                                    ),
                                    onTap: () {
                                      setState(() {
                                        if (isMonthExpanded) {
                                          _expandedMonths.remove(monthKey);
                                        } else {
                                          _expandedMonths.add(monthKey);
                                        }
                                      });
                                    },
                                  ),
                                  if (isMonthExpanded)
                                    Column(
                                      children: monthGroup.days.map((dayGroup) {
                                        final dayKey = dayGroup.date;
                                        final isDayExpanded = _expandedDays
                                            .contains(dayKey);
                                        final formattedDate = DateFormat(
                                          'dd MMMM yyyy, EEEE',
                                          'ru',
                                        ).format(DateTime.parse(dayKey));
                                        return Column(
                                          children: [
                                            ListTile(
                                              leading: Icon(
                                                isDayExpanded
                                                    ? Icons.expand_less
                                                    : Icons.expand_more,
                                              ),
                                              title: Text(
                                                formattedDate,
                                                style: styles.dayTitle,
                                              ),
                                              subtitle: _buildDaySubtitle(
                                                dayGroup.items,
                                                isCollapsed: !isDayExpanded,
                                              ),
                                              onTap: () {
                                                setState(() {
                                                  if (isDayExpanded) {
                                                    // Сворачивание
                                                    _expandedDays.remove(
                                                      dayKey,
                                                    );

                                                    // Снять выделение в этом дне
                                                    if (_selectedDate ==
                                                        dayKey) {
                                                      _selectedIds.clear();
                                                      _selectedDate = null;
                                                    }

                                                    // Переустановить рабочий день
                                                    if (_lastExpandedDay ==
                                                        dayKey) {
                                                      _lastExpandedDay =
                                                          _expandedDays.isEmpty
                                                          ? null
                                                          : _expandedDays.reduce(
                                                              (a, b) =>
                                                                  a.compareTo(
                                                                        b,
                                                                      ) >=
                                                                      0
                                                                  ? a
                                                                  : b,
                                                            );
                                                    }
                                                  } else {
                                                    // Раскрытие
                                                    _expandedDays.add(dayKey);
                                                    _lastExpandedDay = dayKey;
                                                  }
                                                });
                                              },
                                              visualDensity:
                                                  VisualDensity.compact,
                                              contentPadding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 2,
                                                  ),
                                              dense: true,
                                            ),
                                            if (isDayExpanded)
                                              ..._buildDayEntries(dayGroup),
                                          ],
                                        );
                                      }).toList(),
                                    ),
                                ],
                              );
                            }).toList(),
                          ),
                      ],
                    );
                  },
                ),
        ),
        RestTimerBar(controller: _timer, onCenterTap: _openTimerDialog),
        Container(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            spacing: 16,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              GlassButton(
                onPressed: _store.canMutate ? _addEntry : null,
                icon: Icons.add,
                label: 'Добавить',
                color: Colors.green,
              ),
              if (_canRepeat)
                GlassButton(
                  onPressed: _store.canMutate ? _repeatLast : null,
                  icon: Icons.replay,
                  label: 'Повторить',
                  color: const Color.fromARGB(255, 147, 189, 173),
                ),
              if (_selectedIds.isNotEmpty) ...[
                GlassButton(
                  onPressed: _store.canMutate ? _editEntry : null,
                  icon: Icons.edit,
                  label: _selectedIds.length > 1 ? 'Перенести' : 'Изменить',
                  color: Colors.orange,
                ),
                GlassButton(
                  onPressed: _store.canMutate ? _deleteEntry : null,
                  icon: Icons.delete,
                  label: 'Удалить',
                  color: Colors.red,
                ),
                GlassButton(
                  onPressed: _store.canMutate
                      ? _createTrainingDayFromSelected
                      : null,
                  icon: Icons.save,
                  label: 'Новый день',
                  color: Colors.purple,
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// Диалог «Повторить»: выбор целевой даты + сводка в одном окне.
///
/// Вместо двух последовательных диалогов (DatePicker → confirm)
/// показывает:
///  - описание операции ([description]);
///  - поле с датой (тап → [_showDatePickerRu] поверх текущего диалога);
///  - динамическую сводку ([summaryBuilder]) — зависит от выбранной
///    даты и количества записей на ней ([targetCountBuilder]);
///  - кнопки «Отмена» / «Повторить».
///
/// Возвращает выбранную дату или `null` (отмена).
class _RepeatDateDialog extends StatefulWidget {
  final DateTime initialDate;
  final String title;
  final String description;

  /// Тестовый шов выбора даты (как у `WorkoutEntryDialog`); `null` —
  /// обычный `showDatePicker` через [_showDatePickerRu].
  final PickDate? pickDate;

  /// Сколько записей уже есть на выбранной дате.
  /// Используется для [summaryBuilder] и в самом диалоге не рендерится.
  final int Function(DateTime picked) targetCountBuilder;

  /// Текст-сводка под полем даты. Получает дату и количество
  /// записей на ней (результат [targetCountBuilder]).
  final String Function(DateTime picked, int targetCount) summaryBuilder;

  const _RepeatDateDialog({
    required this.initialDate,
    required this.title,
    required this.description,
    required this.targetCountBuilder,
    required this.summaryBuilder,
    this.pickDate,
  });

  @override
  State<_RepeatDateDialog> createState() => _RepeatDateDialogState();
}

class _RepeatDateDialogState extends State<_RepeatDateDialog> {
  /// Все выбранные даты (`yyyy-MM-dd` — см. `_fmt`). Начинается с одной
  /// даты; «Ещё дата» добавляет после последней, удаление — по нажатию ×.
  late List<DateTime> _dates;

  String _fmt(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  @override
  void initState() {
    super.initState();
    _dates = [widget.initialDate];
  }

  Future<DateTime?> _pick(DateTime initialDate) {
    final override = widget.pickDate;
    if (override != null) return override(context, initialDate);
    return _showDatePickerRu(context: context, initialDate: initialDate);
  }

  Future<void> _changeFirstDate() async {
    final newDate = await _pick(_dates.first);
    if (newDate != null && mounted) {
      setState(() {
        _dates = [
          newDate,
          ..._dates.skip(1).where((d) => _fmt(d) != _fmt(newDate)),
        ]..sort();
      });
    }
  }

  Future<void> _addDate() async {
    final picked = await _pick(_dates.last);
    if (picked == null || !mounted) return;
    if (_dates.any((d) => _fmt(d) == _fmt(picked))) return;
    setState(() => _dates = [..._dates, picked]..sort());
  }

  void _removeDate(DateTime date) {
    if (_dates.length <= 1) return;
    setState(
      () => _dates = _dates.where((d) => _fmt(d) != _fmt(date)).toList(),
    );
  }

  /// Сводка по всем выбранным датам: строки [summaryBuilder] склеиваются.
  String _buildSummary() {
    final parts = <String>[];
    for (final d in _dates) {
      parts.add(widget.summaryBuilder(d, widget.targetCountBuilder(d)));
    }
    return parts.isEmpty ? '' : parts.join('\n');
  }

  @override
  Widget build(BuildContext context) {
    // Сводка по всем датам: сколько уже есть на каждой и предупреждения.
    final summary = _buildSummary();

    return AlertDialog(
      title: Text(widget.title),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.description),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: _changeFirstDate,
            icon: const Icon(Icons.calendar_today, size: 18),
            label: Text(_fmt(_dates.first)),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                for (final d in _dates.skip(1))
                  InputChip(
                    key: ValueKey('repeatDateDialog_chip|${_fmt(d)}'),
                    label: Text(_fmt(d)),
                    onDeleted: () => _removeDate(d),
                  ),
                OutlinedButton.icon(
                  onPressed: _addDate,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Ещё дата'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(summary, style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _dates.toList()),
          child: const Text('Повторить'),
        ),
      ],
    );
  }
}
