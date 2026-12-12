// Чистые переходы «выполнения» записи журнала.
//
// Здесь нет Flutter/store: функции только считают новое состояние записи
// и намерения по таймеру отдыха. Вызывающий (`WorkoutTable`) решает,
// писать ли запись и трогать ли `RestTimerController`.
//
// Почему не метод `AppDataStore`: это UI-правило (двойной тап/карточка),
// а не инвариант хранилища. Чистая функция тестируется без Flutter и не
// добавляет mutating-метод в allowlist `AppDataStore` — запись остаётся
// одна: `updateWorkout`.
import '../data/workout_entry.dart';

/// Результат одного шага выполнения: новое состояние записи и намерения
/// по таймеру отдыха.
///
/// `startRestTimer`/`stopRestTimer` — не действия, а намерения: UI
/// применяет их только при успешной записи (см. `_toggleExecution`).
/// Одновременно оба флага не выставляются.
class WorkoutExecutionStep {
  /// Запись после шага. Инвариант: `0 <= completedSets <= sets`,
  /// `sets == 0` → `completedSets == 0`.
  final WorkoutEntry entry;

  /// Нужно запустить таймер отдыха на `settings.restDurationSeconds`.
  final bool startRestTimer;

  /// Нужно остановить активный таймер отдыха (если он идёт).
  final bool stopRestTimer;

  const WorkoutExecutionStep({
    required this.entry,
    this.startRestTimer = false,
    this.stopRestTimer = false,
  });
}

/// Один двойной тап по карточке — следующий шаг выполнения.
///
/// Правила (см. `plans/workout-set-progress-and-auto-rest-timer.md
/// § 3.2`):
///  1. Кардио (`sets <= 0`): старый toggle `isExec`, счётчик всегда 0,
///     таймер не трогаем.
///  2. [`trackSets`] == false: старое поведение toggle; `completedSets`
///     синхронизируется с `isExec` (`true → sets`, `false → 0`), чтобы
///     включение настройки позже не показывало устаревший партиал.
///     Таймер не трогаем — вторая настройка без первой не действует.
///  3. [`trackSets`] == true, `sets > 0`:
///     - запись уже выполнена (`isExec`) или счётчик дошёл до `sets`
///       (битые/легаси-данные) → сброс в `0 / false`, таймер стоп;
///     - иначе счётчик +1; на последнем подходе `isExec = true` и таймер
///       стоп (новый не стартует), на промежуточном — старт, если
///       [`autoRestTimer`].
WorkoutExecutionStep advanceExecution(
  WorkoutEntry entry, {
  required bool trackSets,
  required bool autoRestTimer,
}) {
  // 1. Кардио: подходов нет — остаётся toggle.
  if (entry.sets <= 0) {
    return WorkoutExecutionStep(
      entry: entry.copyWith(isExec: !entry.isExec, completedSets: 0),
    );
  }

  // 2. Настройка «по подходам» выключена — старое поведение.
  if (!trackSets) {
    final newIsExec = !entry.isExec;
    return WorkoutExecutionStep(
      entry: entry.copyWith(
        isExec: newIsExec,
        completedSets: newIsExec ? entry.sets : 0,
      ),
    );
  }

  // 3a. Сброс выполненной записи (в т.ч. легаси `isExec` без счётчика).
  //     Активный таймер (в том числе запущенный вручную) гасим: подходы
  //     больше не «в работе».
  if (entry.isExec || entry.completedSets >= entry.sets) {
    return WorkoutExecutionStep(
      entry: entry.copyWith(isExec: false, completedSets: 0),
      stopRestTimer: true,
    );
  }

  // 3b. Следующий подход.
  final next = entry.completedSets + 1;
  final done = next >= entry.sets;
  return WorkoutExecutionStep(
    entry: entry.copyWith(completedSets: next, isExec: done),
    startRestTimer: !done && autoRestTimer,
    stopRestTimer: done,
  );
}

/// Применяет новое количество подходов к записи при редактировании.
///
/// Прогресс **обрезается** по новому `sets` (решение 5 плана), а не
/// сбрасывается: пользователь, поменявший вес, не теряет отмеченные
/// подходы. `isExec` пересчитывается только при фактическом изменении
/// `sets`:
///  - `sets` не менялся → прогресс и `isExec` сохраняются;
///  - уменьшили до `completedSets` (или ниже) → все новые подходы
///    выполнены → `isExec = true`;
///  - увеличили → подходов больше, чем выполнено → `isExec = false`;
///  - `sets == 0` (кардио) → счётчик 0, `isExec = false`.
///
/// Отрицательный `newSets` трактуется как 0 (формы/импорт его не
/// пропускают, но helper не должен создавать «-1 подход»).
WorkoutEntry applySetsEdit(WorkoutEntry entry, {required int newSets}) {
  final sets = newSets < 0 ? 0 : newSets;
  final completed = entry.completedSets.clamp(0, sets).toInt();
  final isExec = sets != entry.sets
      ? (sets > 0 && completed >= sets)
      : entry.isExec;
  return entry.copyWith(
    sets: sets,
    completedSets: completed,
    isExec: isExec,
  );
}
