import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/day_category_entry.dart';
import '../data/exercise_entry.dart';
import '../data/planned_exercise.dart';
import '../data/repository_exceptions.dart';
import '../data/training_day_entry.dart';
import '../data/workout_entry.dart';
import '../repositories/app_data_store.dart';
import '../utils/decimal_parse.dart';
import '../utils/message_notifier.dart';
import '../utils/store_call.dart';
import '../widgets/dialog_error_banner.dart';
import '../widgets/dropdown_with_actions.dart';
import '../widgets/number_field_with_buttons.dart';
import 'day_category_dialog.dart';
import 'exercise_dialog.dart';

List<DropdownMenuItem<int>> _exerciseItems(
  Map<int, String> names,
  int? selected,
) {
  final items = names.entries
      .map(
        (e) => DropdownMenuItem<int>(
          value: e.key,
          child: Text(
            e.value,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
          ),
        ),
      )
      .toList();
  if (selected != null && !names.containsKey(selected)) {
    items.insert(
      0,
      DropdownMenuItem<int>(
        value: selected,
        enabled: false,
        child: const Text('Упражнение удалено (?) — выберите другое'),
      ),
    );
  }
  return items;
}

// ==================== Публичные вспомогательные функции ====================

List<PlannedExercise> reindexPositions(List<PlannedExercise> exercises) {
  final reindexed = <PlannedExercise>[];
  for (int i = 0; i < exercises.length; i++) {
    reindexed.add(
      PlannedExercise(
        id: 0,
        exerciseId: exercises[i].exerciseId,
        sets: exercises[i].sets,
        reps: exercises[i].reps,
        weight: exercises[i].weight,
        position: i + 1,
        targetWeight: exercises[i].targetWeight,
        intensity: exercises[i].intensity,
        duration: exercises[i].duration,
      ),
    );
  }
  return reindexed;
}

// ==================== showAddExerciseDialog ====================

/// Диалог добавления упражнения в тренировочный день.
///
/// Контроллеры живут внутри `_AddExerciseDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации диалога.
///
/// Параметры `exerciseIdToName` / `exerciseIsCardio` оставлены для
/// обратной совместимости вызовов, но фактически игнорируются: справочник
/// всегда перечитывается из `store`, чтобы видеть актуальное состояние
/// (создание/редактирование упражнения прямо из диалога).
Future<PlannedExercise?> showAddExerciseDialog({
  required BuildContext context,
  required Map<int, String> exerciseIdToName,
  required Map<int, bool> exerciseIsCardio,
}) {
  final store = Provider.of<AppDataStore>(context, listen: false);
  return showDialog<PlannedExercise>(
    context: context,
    builder: (_) => _AddExerciseDialog(store: store),
  );
}

class _AddExerciseDialog extends StatefulWidget {
  final AppDataStore store;
  const _AddExerciseDialog({required this.store});

  @override
  State<_AddExerciseDialog> createState() => _AddExerciseDialogState();
}

class _AddExerciseDialogState extends State<_AddExerciseDialog> {
  late final int defaultSets;
  late final int defaultReps;

  late Map<int, String> currentIdToName;
  late Map<int, bool> currentIsCardio;

  int? selectedExerciseId;
  bool isCardio = false;
  WorkoutEntry? lastWorkout;

  final TextEditingController setsController = TextEditingController();
  final TextEditingController repsController = TextEditingController();
  final TextEditingController weightController = TextEditingController();
  final TextEditingController targetWeightController = TextEditingController();
  final TextEditingController intensityController = TextEditingController();
  final TextEditingController durationController = TextEditingController();
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();

  String? setsError;
  String? repsError;
  String? weightError;
  String? intensityError;
  String? durationError;

  @override
  void initState() {
    super.initState();
    final store = widget.store;
    defaultSets = store.settings?.defaultSets ?? 3;
    defaultReps = store.settings?.defaultReps ?? 12;

    currentIdToName = {for (var e in store.exercises) e.id: e.name};
    currentIsCardio = store.exerciseIsCardioMap;

    selectedExerciseId = currentIdToName.isEmpty
        ? null
        : currentIdToName.keys.first;
    isCardio = selectedExerciseId == null
        ? false
        : (currentIsCardio[selectedExerciseId] ?? false);
    lastWorkout = selectedExerciseId == null
        ? null
        : store.lastWorkoutForExercise(selectedExerciseId!);

    _fillFields(lastWorkout, isCardio);
  }

  @override
  void dispose() {
    setsController.dispose();
    repsController.dispose();
    weightController.dispose();
    targetWeightController.dispose();
    intensityController.dispose();
    durationController.dispose();
    super.dispose();
  }

  void _resetNumericErrors() {
    setsError = null;
    repsError = null;
    weightError = null;
    intensityError = null;
    durationError = null;
  }

  void _fillFields(WorkoutEntry? last, bool cardio) {
    setsController.clear();
    repsController.clear();
    weightController.clear();
    targetWeightController.clear();
    intensityController.clear();
    durationController.clear();

    if (cardio) {
      intensityController.text =
          ((last != null && last.intensity > 0) ? last.intensity : 4)
              .toString();
      durationController.text =
          ((last != null && last.duration > 0) ? last.duration : 5).toString();
    } else {
      setsController.text =
          ((last != null && last.sets > 0) ? last.sets : defaultSets)
              .toString();
      repsController.text =
          ((last != null && last.reps > 0) ? last.reps : defaultReps)
              .toString();
      if (last != null && last.weight > 0) {
        weightController.text = last.weight.toString();
      }
      if (last != null && last.targetWeight > 0) {
        targetWeightController.text = last.targetWeight.toString();
      }
    }
  }

  void _onSubmit() {
    if (!formKey.currentState!.validate()) return;

    final id = selectedExerciseId!;

    if (isCardio) {
      final intensity = int.tryParse(intensityController.text.trim());
      final duration = int.tryParse(durationController.text.trim());
      final intensityErr = intensity == null
          ? 'Введите интенсивность'
          : (intensity < 0 || intensity > 10)
          ? 'Интенсивность от 0 до 10'
          : null;
      final durationErr = duration == null
          ? 'Введите длительность'
          : duration < 0
          ? 'Длительность не может быть отрицательной'
          : null;
      setState(() {
        intensityError = intensityErr;
        durationError = durationErr;
      });
      if (intensityErr != null || durationErr != null) return;
      Navigator.pop(
        context,
        PlannedExercise(
          id: 0,
          exerciseId: id,
          sets: 0,
          reps: 0,
          weight: 0.0,
          position: 0,
          targetWeight: 0.0,
          intensity: intensity!,
          duration: duration!,
        ),
      );
    } else {
      final sets = int.tryParse(setsController.text.trim());
      final reps = int.tryParse(repsController.text.trim());
      final weight = tryParseDecimal(weightController.text);
      final setsErr = sets == null
          ? 'Введите подходы'
          : sets <= 0
          ? 'Подходы должны быть > 0'
          : null;
      final repsErr = reps == null
          ? 'Введите повторения'
          : reps <= 0
          ? 'Повторения должны быть > 0'
          : null;
      final weightErr = weight == null
          ? 'Введите вес'
          : weight < 0
          ? 'Вес не может быть отрицательным'
          : null;
      setState(() {
        setsError = setsErr;
        repsError = repsErr;
        weightError = weightErr;
      });
      if (setsErr != null || repsErr != null || weightErr != null) return;
      final targetWeight = tryParseDecimal(targetWeightController.text) ?? 0.0;
      Navigator.pop(
        context,
        PlannedExercise(
          id: 0,
          exerciseId: id,
          sets: sets!,
          reps: reps!,
          weight: weight!,
          position: 0,
          targetWeight: targetWeight,
          intensity: 0,
          duration: 0,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(minWidth: 500, maxWidth: 800),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      title: const Text('Добавить упражнение'),
      content: Form(
        key: formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownWithActions<int>(
                label: 'Упражнение',
                value: selectedExerciseId,
                items: _exerciseItems(currentIdToName, selectedExerciseId),
                search: DropdownSearchConfig<int>(
                  labelBuilder: (id) => currentIdToName[id] ?? '?',
                  title: 'Выберите упражнение',
                  searchHintText: 'Поиск упражнения…',
                  labelTextStyle: const TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onChanged: (value) {
                  if (value == null) return;
                  setState(() {
                    selectedExerciseId = value;
                    isCardio = currentIsCardio[value] ?? false;
                    lastWorkout = store.lastWorkoutForExercise(value);
                    _fillFields(lastWorkout, isCardio);
                    _resetNumericErrors();
                  });
                },
                validator: (v) => v == null ? 'Выберите упражнение' : null,
                onAdd: () async {
                  final newId = await showExerciseDialog(
                    context: context,
                    store: store,
                  );
                  if (newId == null || !mounted) return;
                  setState(() {
                    currentIdToName = {
                      for (var e in store.exercises) e.id: e.name,
                    };
                    currentIsCardio = store.exerciseIsCardioMap;
                    selectedExerciseId = newId;
                    isCardio = currentIsCardio[newId] ?? false;
                    lastWorkout = store.lastWorkoutForExercise(newId);
                    _fillFields(lastWorkout, isCardio);
                    _resetNumericErrors();
                  });
                },
                onEdit: () async {
                  final id = selectedExerciseId;
                  if (id == null) return;
                  final current = store.exercises.firstWhere(
                    (e) => e.id == id,
                    orElse: () => ExerciseEntry(id: 0, name: ''),
                  );
                  if (current.id == 0) return;
                  await showExerciseDialog(
                    context: context,
                    store: store,
                    initial: current,
                  );
                  if (!mounted) return;
                  setState(() {
                    currentIdToName = {
                      for (var e in store.exercises) e.id: e.name,
                    };
                    currentIsCardio = store.exerciseIsCardioMap;
                    final newIsCardio = currentIsCardio[id] ?? false;
                    if (newIsCardio != isCardio) {
                      isCardio = newIsCardio;
                      lastWorkout = store.lastWorkoutForExercise(id);
                      _fillFields(lastWorkout, isCardio);
                      _resetNumericErrors();
                    }
                  });
                },
              ),
              const SizedBox(height: 8),
              if (isCardio) ...[
                NumberFieldWithButtons(
                  controller: intensityController,
                  label: 'Интенсивность (0-10)',
                  step: 1,
                  min: 0,
                  max: 10,
                  errorText: intensityError,
                  onChanged: (_) {
                    if (intensityError != null) {
                      setState(() => intensityError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: durationController,
                  label: 'Длительность (мин)',
                  step: 1,
                  min: 0,
                  errorText: durationError,
                  onChanged: (_) {
                    if (durationError != null) {
                      setState(() => durationError = null);
                    }
                  },
                ),
              ] else ...[
                NumberFieldWithButtons(
                  controller: setsController,
                  label: 'Подходы',
                  step: 1,
                  min: 1,
                  errorText: setsError,
                  onChanged: (_) {
                    if (setsError != null) {
                      setState(() => setsError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: repsController,
                  label: 'Повторения',
                  step: 1,
                  min: 1,
                  errorText: repsError,
                  onChanged: (_) {
                    if (repsError != null) {
                      setState(() => repsError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: weightController,
                  label: 'Вес (кг)',
                  isDecimal: true,
                  step: 0.5,
                  min: 0,
                  errorText: weightError,
                  onChanged: (_) {
                    if (weightError != null) {
                      setState(() => weightError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: targetWeightController,
                  label: 'Целевой вес (кг) (опционально)',
                  helperText: 'оставьте пустым, если не нужно',
                  isDecimal: true,
                  step: 0.5,
                  min: 0,
                ),
              ],
              Builder(
                builder: (_) {
                  final lw = lastWorkout;
                  if (lw == null) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Значения из последней тренировки ${lw.date}',
                        style: TextStyle(
                          fontSize: 11,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Отмена'),
        ),
        TextButton(onPressed: _onSubmit, child: const Text('Добавить')),
      ],
    );
  }
}

// ==================== showEditExerciseDialog ====================

/// Диалог редактирования упражнения в тренировочном дне.
///
/// Контроллеры живут внутри `_EditExerciseDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации диалога.
///
/// Параметры `exerciseIdToName` / `exerciseIsCardio` — как у
/// [showAddExerciseDialog], для обратной совместимости, фактически
/// игнорируются: справочник всегда перечитывается из `store`.
Future<PlannedExercise?> showEditExerciseDialog({
  required BuildContext context,
  required PlannedExercise exercise,
  required bool isCardio,
  required Map<int, String> exerciseIdToName,
  required Map<int, bool> exerciseIsCardio,
}) {
  final store = Provider.of<AppDataStore>(context, listen: false);
  return showDialog<PlannedExercise>(
    context: context,
    builder: (_) => _EditExerciseDialog(
      store: store,
      exercise: exercise,
      isCardio: isCardio,
    ),
  );
}

class _EditExerciseDialog extends StatefulWidget {
  final AppDataStore store;
  final PlannedExercise exercise;
  final bool isCardio;

  const _EditExerciseDialog({
    required this.store,
    required this.exercise,
    required this.isCardio,
  });

  @override
  State<_EditExerciseDialog> createState() => _EditExerciseDialogState();
}

class _EditExerciseDialogState extends State<_EditExerciseDialog> {
  late final int defaultSets;
  late final int defaultReps;

  late Map<int, String> currentIdToName;
  late Map<int, bool> currentIsCardio;

  int? selectedExerciseId;
  late bool currentCardio;

  final TextEditingController setsController = TextEditingController();
  final TextEditingController repsController = TextEditingController();
  final TextEditingController weightController = TextEditingController();
  final TextEditingController targetWeightController = TextEditingController();
  final TextEditingController intensityController = TextEditingController();
  final TextEditingController durationController = TextEditingController();
  final GlobalKey<FormState> formKey = GlobalKey<FormState>();

  String? setsError;
  String? repsError;
  String? weightError;
  String? intensityError;
  String? durationError;

  @override
  void initState() {
    super.initState();
    final store = widget.store;
    defaultSets = store.settings?.defaultSets ?? 3;
    defaultReps = store.settings?.defaultReps ?? 12;

    currentIdToName = {for (var e in store.exercises) e.id: e.name};
    currentIsCardio = store.exerciseIsCardioMap;

    final exercise = widget.exercise;
    selectedExerciseId = exercise.exerciseId;
    final savedCardio =
        exercise.sets == 0 && (exercise.intensity > 0 || exercise.duration > 0);
    currentCardio = currentIsCardio[selectedExerciseId!] ?? savedCardio;

    setsController.text = exercise.sets.toString();
    repsController.text = exercise.reps.toString();
    weightController.text = exercise.weight.toString();
    targetWeightController.text = exercise.targetWeight > 0
        ? exercise.targetWeight.toString()
        : '';
    intensityController.text = exercise.intensity.toString();
    durationController.text = exercise.duration.toString();
  }

  @override
  void dispose() {
    setsController.dispose();
    repsController.dispose();
    weightController.dispose();
    targetWeightController.dispose();
    intensityController.dispose();
    durationController.dispose();
    super.dispose();
  }

  void _resetNumericErrors() {
    setsError = null;
    repsError = null;
    weightError = null;
    intensityError = null;
    durationError = null;
  }

  void _fillFields(WorkoutEntry? last, bool cardio) {
    setsController.clear();
    repsController.clear();
    weightController.clear();
    targetWeightController.clear();
    intensityController.clear();
    durationController.clear();

    if (cardio) {
      intensityController.text =
          ((last != null && last.intensity > 0) ? last.intensity : 4)
              .toString();
      durationController.text =
          ((last != null && last.duration > 0) ? last.duration : 5).toString();
    } else {
      setsController.text =
          ((last != null && last.sets > 0) ? last.sets : defaultSets)
              .toString();
      repsController.text =
          ((last != null && last.reps > 0) ? last.reps : defaultReps)
              .toString();
      if (last != null && last.weight > 0) {
        weightController.text = last.weight.toString();
      }
      if (last != null && last.targetWeight > 0) {
        targetWeightController.text = last.targetWeight.toString();
      }
    }
  }

  void _onSubmit() {
    if (!formKey.currentState!.validate()) return;

    final id = selectedExerciseId!;
    final exercise = widget.exercise;

    if (currentCardio) {
      final intensity = int.tryParse(intensityController.text.trim());
      final duration = int.tryParse(durationController.text.trim());
      final intensityErr = intensity == null
          ? 'Введите интенсивность'
          : (intensity < 0 || intensity > 10)
          ? 'Интенсивность от 0 до 10'
          : null;
      final durationErr = duration == null
          ? 'Введите длительность'
          : duration < 0
          ? 'Длительность не может быть отрицательной'
          : null;
      setState(() {
        intensityError = intensityErr;
        durationError = durationErr;
      });
      if (intensityErr != null || durationErr != null) return;
      Navigator.pop(
        context,
        PlannedExercise(
          id: 0,
          exerciseId: id,
          sets: 0,
          reps: 0,
          weight: 0.0,
          position: exercise.position,
          targetWeight: 0.0,
          intensity: intensity!,
          duration: duration!,
        ),
      );
    } else {
      final sets = int.tryParse(setsController.text.trim());
      final reps = int.tryParse(repsController.text.trim());
      final weight = tryParseDecimal(weightController.text);
      final setsErr = sets == null
          ? 'Введите подходы'
          : sets <= 0
          ? 'Подходы должны быть > 0'
          : null;
      final repsErr = reps == null
          ? 'Введите повторения'
          : reps <= 0
          ? 'Повторения должны быть > 0'
          : null;
      final weightErr = weight == null
          ? 'Введите вес'
          : weight < 0
          ? 'Вес не может быть отрицательным'
          : null;
      setState(() {
        setsError = setsErr;
        repsError = repsErr;
        weightError = weightErr;
      });
      if (setsErr != null || repsErr != null || weightErr != null) return;
      final targetWeight = tryParseDecimal(targetWeightController.text) ?? 0.0;
      Navigator.pop(
        context,
        PlannedExercise(
          id: 0,
          exerciseId: id,
          sets: sets!,
          reps: reps!,
          weight: weight!,
          position: exercise.position,
          targetWeight: targetWeight,
          intensity: 0,
          duration: 0,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(minWidth: 500, maxWidth: 800),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      title: const Text('Редактировать упражнение'),
      content: Form(
        key: formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownWithActions<int>(
                label: 'Упражнение',
                value: selectedExerciseId,
                items: _exerciseItems(currentIdToName, selectedExerciseId),
                search: DropdownSearchConfig<int>(
                  labelBuilder: (id) => currentIdToName[id] ?? '?',
                  title: 'Выберите упражнение',
                  searchHintText: 'Поиск упражнения…',
                  labelTextStyle: const TextStyle(
                    fontSize: 13,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                onChanged: (value) {
                  if (value == null || value == selectedExerciseId) return;
                  setState(() {
                    selectedExerciseId = value;
                    currentCardio = currentIsCardio[value] ?? false;
                    final last = store.lastWorkoutForExercise(value);
                    _fillFields(last, currentCardio);
                    _resetNumericErrors();
                  });
                },
                validator: (v) => v == null ? 'Выберите упражнение' : null,
                onAdd: () async {
                  final newId = await showExerciseDialog(
                    context: context,
                    store: store,
                  );
                  if (newId == null || !mounted) return;
                  setState(() {
                    currentIdToName = {
                      for (var e in store.exercises) e.id: e.name,
                    };
                    currentIsCardio = store.exerciseIsCardioMap;
                    selectedExerciseId = newId;
                    currentCardio = currentIsCardio[newId] ?? false;
                    final last = store.lastWorkoutForExercise(newId);
                    _fillFields(last, currentCardio);
                    _resetNumericErrors();
                  });
                },
                onEdit: () async {
                  final id = selectedExerciseId;
                  if (id == null) return;
                  final current = store.exercises.firstWhere(
                    (e) => e.id == id,
                    orElse: () => ExerciseEntry(id: 0, name: ''),
                  );
                  if (current.id == 0) return;
                  await showExerciseDialog(
                    context: context,
                    store: store,
                    initial: current,
                  );
                  if (!mounted) return;
                  setState(() {
                    currentIdToName = {
                      for (var e in store.exercises) e.id: e.name,
                    };
                    currentIsCardio = store.exerciseIsCardioMap;
                    final newCardio = currentIsCardio[id] ?? false;
                    if (newCardio != currentCardio) {
                      currentCardio = newCardio;
                      final last = store.lastWorkoutForExercise(id);
                      _fillFields(last, currentCardio);
                      _resetNumericErrors();
                    }
                  });
                },
              ),
              const SizedBox(height: 16),
              if (currentCardio) ...[
                NumberFieldWithButtons(
                  controller: intensityController,
                  label: 'Интенсивность (0-10)',
                  step: 1,
                  min: 0,
                  max: 10,
                  errorText: intensityError,
                  onChanged: (_) {
                    if (intensityError != null) {
                      setState(() => intensityError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: durationController,
                  label: 'Длительность (мин)',
                  step: 1,
                  min: 0,
                  errorText: durationError,
                  onChanged: (_) {
                    if (durationError != null) {
                      setState(() => durationError = null);
                    }
                  },
                ),
              ] else ...[
                NumberFieldWithButtons(
                  controller: setsController,
                  label: 'Подходы',
                  step: 1,
                  min: 1,
                  errorText: setsError,
                  onChanged: (_) {
                    if (setsError != null) {
                      setState(() => setsError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: repsController,
                  label: 'Повторения',
                  step: 1,
                  min: 1,
                  errorText: repsError,
                  onChanged: (_) {
                    if (repsError != null) {
                      setState(() => repsError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: weightController,
                  label: 'Вес (кг)',
                  isDecimal: true,
                  step: 0.5,
                  min: 0,
                  errorText: weightError,
                  onChanged: (_) {
                    if (weightError != null) {
                      setState(() => weightError = null);
                    }
                  },
                ),
                const SizedBox(height: 8),
                NumberFieldWithButtons(
                  controller: targetWeightController,
                  label: 'Целевой вес (кг) (опционально)',
                  isDecimal: true,
                  step: 0.5,
                  min: 0,
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Отмена'),
        ),
        TextButton(onPressed: _onSubmit, child: const Text('Сохранить')),
      ],
    );
  }
}

// ==================== showTrainingDayDialog ====================

/// Диалог создания/редактирования тренировочного дня.
///
/// Контроллеры живут внутри `_TrainingDayDialog` (StatefulWidget) и
/// диспозятся в `State.dispose()` — после exit-анимации, а не сразу
/// после `await showDialog(...)` (иначе `TextEditingController used
/// after disposed` при ребилде `TextFormField` в закрывающемся диалоге).
Future<int?> showTrainingDayDialog({
  required BuildContext context,
  required AppDataStore store,
  TrainingDayEntry? initialDay,
  List<PlannedExercise>? initialExercises,
  String? initialName,
  int? initialCategoryId,
  String? initialComment,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _TrainingDayDialog(
      store: store,
      initialDay: initialDay,
      initialExercises: initialExercises,
      initialName: initialName,
      initialCategoryId: initialCategoryId,
      initialComment: initialComment,
    ),
  );
}

class _TrainingDayDialog extends StatefulWidget {
  final AppDataStore store;
  final TrainingDayEntry? initialDay;
  final List<PlannedExercise>? initialExercises;
  final String? initialName;
  final int? initialCategoryId;
  final String? initialComment;

  const _TrainingDayDialog({
    required this.store,
    this.initialDay,
    this.initialExercises,
    this.initialName,
    this.initialCategoryId,
    this.initialComment,
  });

  @override
  State<_TrainingDayDialog> createState() => _TrainingDayDialogState();
}

class _TrainingDayDialogState extends State<_TrainingDayDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _commentController;
  late final ScrollController _scrollController;
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  late List<DayCategoryEntry> _categories;
  late List<PlannedExercise> _exercises;
  late int _selectedCategoryId;
  bool _isLoading = false;
  String? _saveError;

  // Снимок справочника — вычисляется в initState.
  // Если пользователь создаст/отредактирует упражнение или категорию дня
  // изнутри диалога, соответствующий колбэк обновит эти Map'ы через setState.
  late Map<int, String> _exerciseIdToName;
  late Map<int, bool> _exerciseIsCardio;

  bool get _isEditing => widget.initialDay != null;
  int? get _initialDayId => widget.initialDay?.id;

  @override
  void initState() {
    super.initState();

    _rebuildExerciseMaps(widget.store.exercises);

    _categories = widget.store.dayCategories;
    _selectedCategoryId =
        widget.initialDay?.categoryId ?? widget.initialCategoryId ?? 0;

    if (widget.initialDay != null) {
      _exercises = List.from(widget.initialDay!.exercises)
        ..sort((a, b) => a.position.compareTo(b.position));
    } else {
      _exercises = widget.initialExercises != null
          ? List.from(widget.initialExercises!)
          : [];
    }
    _exercises = reindexPositions(_exercises);

    _nameController = TextEditingController(
      text: widget.initialDay?.name ?? widget.initialName ?? '',
    );
    // `comment` берём из `initialDay` (редактирование) или из
    // `initialComment` (сценарий «Создать копию»). Старая ветка
    // `initialExercises.first.comment` убрана: в `PlannedExercise`
    // комментарий не сериализуется (конструктор всегда ставит `''`).
    _commentController = TextEditingController(
      text: widget.initialDay?.comment ?? widget.initialComment ?? '',
    );
    _scrollController = ScrollController();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _commentController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _rebuildExerciseMaps(List<ExerciseEntry> exercises) {
    _exerciseIdToName = {for (var e in exercises) e.id: e.name};
    final categoryCardioMap = {
      for (var c in widget.store.categories) c.id: c.cardio == 1,
    };
    _exerciseIsCardio = {
      for (var e in exercises) e.id: categoryCardioMap[e.categoryId] ?? false,
    };
  }

  void _updateExercises(List<PlannedExercise> newExercises) {
    setState(() {
      _exercises = reindexPositions(newExercises);
    });
  }

  void _addExercise(PlannedExercise exercise) {
    final newList = List<PlannedExercise>.from(_exercises);
    final maxPos = newList.isEmpty
        ? 0
        : newList.map((e) => e.position).reduce((a, b) => a > b ? a : b);
    newList.add(
      PlannedExercise(
        id: 0,
        exerciseId: exercise.exerciseId,
        sets: exercise.sets,
        reps: exercise.reps,
        weight: exercise.weight,
        position: maxPos + 1,
        targetWeight: exercise.targetWeight,
        intensity: exercise.intensity,
        duration: exercise.duration,
      ),
    );
    _updateExercises(newList);
  }

  void _removeExerciseAt(int index) {
    final newList = List<PlannedExercise>.from(_exercises);
    newList.removeAt(index);
    _updateExercises(newList);
  }

  void _editExerciseAt(int index, PlannedExercise newExercise) {
    final newList = List<PlannedExercise>.from(_exercises);
    newList[index] = newExercise;
    _updateExercises(newList);
  }

  Future<void> _onSavePressed() async {
    if (!_formKey.currentState!.validate()) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
      return;
    }

    setState(() {
      _saveError = null;
      _isLoading = true;
    });

    final name = _nameController.text.trim();
    final finalExercises = reindexPositions(_exercises);
    final newDay = TrainingDayEntry(
      id: _isEditing && _initialDayId != null ? _initialDayId! : 0,
      name: name,
      exercises: finalExercises,
      categoryId: _selectedCategoryId,
      comment: _commentController.text,
    );

    try {
      int savedId;
      if (_isEditing && _initialDayId != null) {
        await widget.store.updateTrainingDay(_initialDayId!, newDay);
        savedId = _initialDayId!;
      } else {
        savedId = await widget.store.addTrainingDay(newDay);
      }
      if (mounted) Navigator.pop(context, savedId);
    } on PendingWriteExceptionBase catch (e) {
      // Pending — не ошибка: день сохранён (в pending-файл). id берём из
      // `PendingWriteException<int>` (`addTrainingDay`), а для
      // `PendingWriteExceptionVoid` (`updateTrainingDay`) — id
      // редактируемого дня.
      final pendingId = e is PendingWriteException<int>
          ? e.result
          : _initialDayId;
      if (mounted) {
        // Warning внутри диалога допустим, т.к. диалог сразу закрывается
        // (`Navigator.pop` ниже): оверлея уже нет, SnackBar виден.
        MessageNotifier.showWarning(
          'Сохранено, но не в основной файл '
          '(обнаружено повреждение: ${e.pendingBases.join(", ")}). '
          'Разрешите карантин в диалоге восстановления.',
          context,
        );
        Navigator.pop(context, pendingId);
      }
    } on RepositoryException catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _saveError = describeRepositoryException(e);
        });
      }
    } on StateError catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _saveError = describeStateError(e);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _saveError = 'Не удалось сохранить: $e';
        });
      }
    }
  }

  List<Widget> _buildContentChildren() {
    final store = widget.store;
    final children = <Widget>[];

    children.add(
      TextFormField(
        controller: _nameController,
        decoration: const InputDecoration(
          labelText: 'Название дня',
          errorMaxLines: 3,
        ),
        validator: (value) {
          final name = value?.trim() ?? '';
          if (name.isEmpty) return 'Название не может быть пустым';
          final exists = store.trainingDays.any(
            (d) =>
                d.name.toLowerCase() == name.toLowerCase() &&
                (_isEditing ? d.id != _initialDayId : true),
          );
          if (exists) return 'День с таким названием уже существует';
          return null;
        },
      ),
    );
    children.add(const SizedBox(height: 16));

    children.add(
      DropdownWithActions<int?>(
        label: 'Категория дня',
        value: _selectedCategoryId == 0 ? null : _selectedCategoryId,
        items: [
          const DropdownMenuItem<int?>(
            value: null,
            child: Text('Без категории'),
          ),
          ..._categories.map(
            (cat) => DropdownMenuItem<int?>(
              value: cat.id,
              child: Text(
                cat.name,
                overflow: TextOverflow.ellipsis,
                softWrap: false,
              ),
            ),
          ),
        ],
        onChanged: (value) {
          setState(() => _selectedCategoryId = value ?? 0);
        },
        onAdd: () async {
          final newId = await showDayCategoryDialog(
            context: context,
            store: store,
          );
          if (newId == null || !mounted) return;
          setState(() {
            _categories = store.dayCategories;
            _selectedCategoryId = newId;
          });
        },
        onEdit: () async {
          final id = _selectedCategoryId;
          if (id == 0) return;
          final current = _categories.firstWhere(
            (c) => c.id == id,
            orElse: () => DayCategoryEntry(id: 0, name: ''),
          );
          if (current.id == 0) return;
          await showDayCategoryDialog(
            context: context,
            store: store,
            initial: current,
          );
          if (!mounted) return;
          setState(() {
            _categories = store.dayCategories;
          });
        },
      ),
    );
    children.add(const SizedBox(height: 16));
    children.add(const Text('Упражнения:'));

    for (var entry in _exercises.asMap().entries) {
      final idx = entry.key;
      final ex = entry.value;
      final exerciseName = _exerciseIdToName[ex.exerciseId] ?? '?';
      final isCardio = _exerciseIsCardio[ex.exerciseId] ?? false;
      final subtitle = isCardio
          ? 'Интенсивность: ${ex.intensity}/10  |  Длительность: ${ex.duration} мин'
          : '${ex.sets}×${ex.reps}  вес: ${ex.weight} кг${ex.targetWeight > 0 ? '  (цель: ${ex.targetWeight} кг)' : ''}';
      children.add(
        ListTile(
          title: Text(isCardio ? '$exerciseName (кардио)' : exerciseName),
          subtitle: Text(subtitle),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.edit, color: Colors.blue),
                onPressed: () async {
                  final edited = await showEditExerciseDialog(
                    context: context,
                    exercise: ex,
                    isCardio: isCardio,
                    exerciseIdToName: _exerciseIdToName,
                    exerciseIsCardio: _exerciseIsCardio,
                  );
                  if (edited != null && mounted) {
                    _editExerciseAt(idx, edited);
                  }
                },
              ),
              IconButton(
                icon: const Icon(Icons.delete, color: Colors.red),
                onPressed: () => _removeExerciseAt(idx),
              ),
            ],
          ),
        ),
      );
    }

    children.add(
      ElevatedButton(
        onPressed: () async {
          final newExercise = await showAddExerciseDialog(
            context: context,
            exerciseIdToName: _exerciseIdToName,
            exerciseIsCardio: _exerciseIsCardio,
          );
          if (newExercise != null && mounted) {
            _addExercise(newExercise);
          }
        },
        child: const Text('Добавить упражнение'),
      ),
    );

    children.add(const SizedBox(height: 16));
    children.add(
      TextField(
        controller: _commentController,
        decoration: const InputDecoration(
          labelText: 'Комментарий дня',
          hintText: 'Оставить пустым',
        ),
      ),
    );

    if (_isLoading) {
      children.add(
        const Padding(
          padding: EdgeInsets.all(8.0),
          child: CircularProgressIndicator(),
        ),
      );
    }

    return children;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(minWidth: 500, maxWidth: 800),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      title: Text(_isEditing ? 'Редактировать день' : 'Новый день'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DialogErrorBanner(message: _saveError),
          Flexible(
            child: SingleChildScrollView(
              controller: _scrollController,
              child: Form(
                key: _formKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _buildContentChildren(),
                ),
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, null),
          child: const Text('Отмена'),
        ),
        TextButton(
          onPressed: _onSavePressed,
          child: Text(_isEditing ? 'Сохранить' : 'Добавить'),
        ),
      ],
    );
  }
}
