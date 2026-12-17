import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';

import '../data/exercise_entry.dart';
import '../data/planned_exercise.dart';
import '../data/training_day_entry.dart';
import '../data/workout_entry.dart';
import '../repositories/app_data_store.dart';
import '../constants.dart';
import '../widgets/dialog_error_banner.dart';
import '../widgets/dropdown_with_actions.dart';
import '../widgets/number_field_with_buttons.dart';
import 'exercise_dialog.dart';
import 'training_day_dialog.dart';
import '../utils/decimal_parse.dart';

/// Выбор даты: в проде — `showDatePicker`, в тестах — подменяемый шов.
typedef PickDate = Future<DateTime?> Function(
  BuildContext context,
  DateTime initialDate,
);

/// Результат работы [WorkoutEntryDialog].
///
/// Используется как «снимок» решения пользователя: какие данные ввёл,
/// какое упражнение выбрал, редактирует или создаёт, выбрал ли
/// тренировочный день целиком и т.д.
class WorkoutEntryDialogResult {
  /// Первая дата (`yyyy-MM-dd`). Для single-режима и edit — единственная.
  final String selectedDate;

  /// Все выбранные даты (`yyyy-MM-dd`, ≥ 1, по возрастанию).
  final List<String> selectedDates;

  final int exerciseId;
  final bool isCardio;
  final bool isExtra;
  final int sets;
  final int reps;
  final double weight;
  final double targetWeight;
  final int intensity;
  final int duration;
  final String comment;
  final bool isEditing;
  final int? existingEntryId;
  final int existingOrder;
  final bool isFromDay;
  final TrainingDayEntry? selectedDay;
  final List<PlannedExercise>? exercisesFromDay;

  WorkoutEntryDialogResult({
    required this.selectedDate,
    required this.selectedDates,
    required this.exerciseId,
    required this.isCardio,
    required this.isExtra,
    required this.sets,
    required this.reps,
    required this.weight,
    required this.targetWeight,
    required this.intensity,
    required this.duration,
    required this.comment,
    required this.isEditing,
    this.existingEntryId,
    this.existingOrder = 0,
    this.isFromDay = false,
    this.selectedDay,
    this.exercisesFromDay,
  });
}

/// Диалог создания / редактирования записи журнала.
///
/// Валидация полей — inline: упражнение — через `Form.validate()` и
/// `DropdownWithActions.validator`; числа — `NumberFieldWithButtons.errorText`
/// (state, ручная проверка в `_save`). Save-ошибки (гонки — день удалён,
/// в дне нет упражнений) — `DialogErrorBanner` в шапке контента.
///
/// `MessageNotifier` внутри не используется. `+`/`✎` у dropdown'ов
/// открывают вложенные диалоги; после закрытия справочники перечитываются.
class WorkoutEntryDialog extends StatefulWidget {
  final AppDataStore store;
  final WorkoutEntry? entry;
  final bool isEditing;
  final DateTime? initialDate;

  /// Мультивыбор дат. Работает только при добавлении (`isEditing == false`).
  final bool allowMultiDate;

  /// Тестовый шов: `null` — обычный `showDatePicker`.
  final PickDate? pickDate;

  const WorkoutEntryDialog({
    super.key,
    required this.store,
    this.entry,
    required this.isEditing,
    this.initialDate,
    this.allowMultiDate = false,
    this.pickDate,
  });

  @override
  State<WorkoutEntryDialog> createState() => WorkoutEntryDialogState();
}

class WorkoutEntryDialogState extends State<WorkoutEntryDialog> {
  late List<DateTime> _dates;
  late bool _isExtra;

  int? _selectedDayId;
  List<PlannedExercise> _exercisesFromDay = [];

  Map<int, String> _exerciseIdToName = {};
  Map<int, bool> _exerciseIsCardio = {};
  Map<int, String> _dayIdToName = {};

  late TextEditingController _setsController;
  late TextEditingController _repsController;
  late TextEditingController _weightController;
  late TextEditingController _targetWeightController;
  late TextEditingController _intensityController;
  late TextEditingController _durationController;
  late TextEditingController _commentController;

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  int? _selectedExerciseId;
  bool _isCardio = false;

  WorkoutEntry? _lastWorkout;

  String? _saveError;
  String? _setsError;
  String? _repsError;
  String? _weightError;
  String? _intensityError;
  String? _durationError;

  @override
  void initState() {
    super.initState();
    _rebuildExerciseMaps();
    _rebuildDayMap();

    _dates = widget.isEditing
        ? [DateTime.parse(widget.entry!.date)]
        : [widget.initialDate ?? DateTime.now()];
    _isExtra = widget.isEditing ? widget.entry!.isExtra : false;

    _setsController = TextEditingController();
    _repsController = TextEditingController();
    _weightController = TextEditingController();
    _targetWeightController = TextEditingController();
    _intensityController = TextEditingController();
    _durationController = TextEditingController();
    _commentController = TextEditingController(
      text: widget.entry?.comment ?? '',
    );

    if (widget.isEditing) {
      _selectedExerciseId = widget.entry!.exerciseId;
      _isCardio = _exerciseIsCardio[_selectedExerciseId] ?? false;
      if (_isCardio) {
        _intensityController.text = widget.entry!.intensity.toString();
        _durationController.text = widget.entry!.duration.toString();
      } else {
        _setsController.text = widget.entry!.sets.toString();
        _repsController.text = widget.entry!.reps.toString();
        _weightController.text = widget.entry!.weight.toString();
        _targetWeightController.text = widget.entry!.targetWeight > 0
            ? widget.entry!.targetWeight.toString()
            : '';
      }
    }
  }

  @override
  void dispose() {
    _setsController.dispose();
    _repsController.dispose();
    _weightController.dispose();
    _targetWeightController.dispose();
    _intensityController.dispose();
    _durationController.dispose();
    _commentController.dispose();
    super.dispose();
  }

  /// Формат даты для хранения, сравнения и отображения: `yyyy-MM-dd`.
  String _fmt(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  DateTime get _firstDate => _dates.first;

  Future<DateTime?> _pick(DateTime initial) {
    final override = widget.pickDate;
    if (override != null) return override(context, initial);
    return showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
      locale: kAppLocale,
    );
  }

  Future<void> _pickFirstDate() async {
    final picked = await _pick(_dates.first);
    if (picked == null || !mounted) return;
    setState(() {
      _dates = [picked, ..._dates.skip(1).where((d) => _fmt(d) != _fmt(picked))]
        ..sort();
    });
  }

  Future<void> _addDate() async {
    final picked = await _pick(_dates.last);
    if (picked == null || !mounted) return;
    if (_dates.any((d) => _fmt(d) == _fmt(picked))) return;
    setState(() => _dates = [..._dates, picked]..sort());
  }

  void _removeDate(DateTime date) {
    if (_dates.length <= 1) return;
    setState(() {
      _dates = _dates.where((d) => _fmt(d) != _fmt(date)).toList();
    });
  }

  void _rebuildExerciseMaps() {
    final store = widget.store;
    _exerciseIdToName = {for (var e in store.exercises) e.id: e.name};
    _exerciseIsCardio = store.exerciseIsCardioMap;
  }

  void _rebuildDayMap() {
    _dayIdToName = {for (var d in widget.store.trainingDays) d.id: d.name};
  }

  void _updateExercisesFromDay() {
    if (_selectedDayId == null) {
      _exercisesFromDay = [];
      return;
    }
    final day = widget.store.trainingDays.firstWhere(
      (d) => d.id == _selectedDayId,
      orElse: () => TrainingDayEntry(id: 0, name: '', exercises: []),
    );
    // Канонический порядок упражнений дня — по `position` (как в
    // `TrainingDayTable` и диалоге дня); массив после импорта может быть
    // не отсортирован. Иначе порядок записей в журнале разойдётся с днём.
    _exercisesFromDay = List<PlannedExercise>.from(day.exercises)
      ..sort((a, b) => a.position.compareTo(b.position));
  }

  void _resetNumericErrors() {
    _setsError = null;
    _repsError = null;
    _weightError = null;
    _intensityError = null;
    _durationError = null;
  }

  /// Заполняет поля значениями из истории упражнения.
  ///
  /// [resetComment] — очистить комментарий. Включается только при
  /// фактической смене упражнения: комментарий относится к записи,
  /// а не к упражнению, и в edit-режиме его нельзя терять при
  /// правке самого упражнения (id не меняется).
  void _fillFieldsForExercise(int exerciseId, {bool resetComment = false}) {
    final cardio = _exerciseIsCardio[exerciseId] ?? false;
    final last = widget.store.lastWorkoutForExercise(exerciseId);
    final defaultSets = widget.store.settings?.defaultSets ?? 3;
    final defaultReps = widget.store.settings?.defaultReps ?? 12;

    _isCardio = cardio;
    _lastWorkout = last;
    _setsController.clear();
    _repsController.clear();
    _weightController.clear();
    _targetWeightController.clear();
    _intensityController.clear();
    _durationController.clear();

    if (cardio) {
      _intensityController.text =
          ((last != null && last.intensity > 0) ? last.intensity : 4)
              .toString();
      _durationController.text =
          ((last != null && last.duration > 0) ? last.duration : 5).toString();
    } else {
      _setsController.text =
          ((last != null && last.sets > 0) ? last.sets : defaultSets)
              .toString();
      _repsController.text =
          ((last != null && last.reps > 0) ? last.reps : defaultReps)
              .toString();
      if (last != null && last.weight > 0) {
        _weightController.text = last.weight.toString();
      }
      if (last != null && last.targetWeight > 0) {
        _targetWeightController.text = last.targetWeight.toString();
      }
    }
    _resetNumericErrors();
    _saveError = null;
    if (resetComment) _commentController.clear();
  }

  Future<void> _save() async {
    setState(() => _saveError = null);

    // Сценарий «из дня»: гонки — день мог быть удалён, упражнений не стало.
    if (!widget.isEditing && _selectedDayId != null) {
      final day = widget.store.trainingDays.firstWhere(
        (d) => d.id == _selectedDayId,
        orElse: () => TrainingDayEntry(id: 0, name: '', exercises: []),
      );
      if (day.id == 0) {
        setState(() => _saveError = 'Тренировочный день больше не существует');
        return;
      }
      if (_exercisesFromDay.isEmpty) {
        setState(() => _saveError = 'В выбранном дне нет упражнений');
        return;
      }
      Navigator.pop(
        context,
        WorkoutEntryDialogResult(
          selectedDate: DateFormat('yyyy-MM-dd').format(_firstDate),
          selectedDates: _dates.map(_fmt).toList(),
          exerciseId: 0,
          isCardio: false,
          isExtra: false,
          sets: 0,
          reps: 0,
          weight: 0,
          targetWeight: 0,
          intensity: 0,
          duration: 0,
          comment: '',
          isEditing: false,
          isFromDay: true,
          selectedDay: day,
          exercisesFromDay: _exercisesFromDay,
        ),
      );
      return;
    }

    // Обычная ветка: dropdown «Упражнение» + числа.
    if (!_formKey.currentState!.validate()) return;

    if (_isCardio) {
      final intensity = int.tryParse(_intensityController.text.trim());
      final duration = int.tryParse(_durationController.text.trim());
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
        _intensityError = intensityErr;
        _durationError = durationErr;
      });
      if (intensityErr != null || durationErr != null) return;
      Navigator.pop(
        context,
        WorkoutEntryDialogResult(
          selectedDate: DateFormat('yyyy-MM-dd').format(_firstDate),
          selectedDates: _dates.map(_fmt).toList(),
          exerciseId: _selectedExerciseId!,
          isCardio: true,
          isExtra: _isExtra,
          sets: 0,
          reps: 0,
          weight: 0,
          targetWeight: 0,
          intensity: intensity!,
          duration: duration!,
          comment: _commentController.text,
          isEditing: widget.isEditing,
          existingEntryId: widget.isEditing ? widget.entry!.id : null,
          existingOrder: widget.isEditing ? widget.entry!.order : 0,
        ),
      );
    } else {
      final sets = int.tryParse(_setsController.text.trim());
      final reps = int.tryParse(_repsController.text.trim());
      final weight = tryParseDecimal(_weightController.text.trim());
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
        _setsError = setsErr;
        _repsError = repsErr;
        _weightError = weightErr;
      });
      if (setsErr != null || repsErr != null || weightErr != null) {
        return;
      }
      final targetWeight = tryParseDecimal(_targetWeightController.text) ?? 0.0;
      Navigator.pop(
        context,
        WorkoutEntryDialogResult(
          selectedDate: DateFormat('yyyy-MM-dd').format(_firstDate),
          selectedDates: _dates.map(_fmt).toList(),
          exerciseId: _selectedExerciseId!,
          isCardio: false,
          isExtra: _isExtra,
          sets: sets!,
          reps: reps!,
          weight: weight!,
          targetWeight: targetWeight,
          intensity: 0,
          duration: 0,
          comment: _commentController.text,
          isEditing: widget.isEditing,
          existingEntryId: widget.isEditing ? widget.entry!.id : null,
          existingOrder: widget.isEditing ? widget.entry!.order : 0,
        ),
      );
    }
  }

  List<DropdownMenuItem<int>> _exerciseItems() {
    final items = _exerciseIdToName.entries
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
    final id = _selectedExerciseId;
    if (id != null && !_exerciseIdToName.containsKey(id)) {
      items.insert(
        0,
        DropdownMenuItem<int>(
          value: id,
          enabled: false,
          child: const Text('Упражнение удалено (?) — выберите другое'),
        ),
      );
    }
    return items;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      constraints: const BoxConstraints(minWidth: 500, maxWidth: 800),
      contentPadding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      title: Text(
        widget.isEditing ? 'Редактировать тренировку' : 'Новая тренировка',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DialogErrorBanner(message: _saveError),
          Flexible(
            child: SingleChildScrollView(
              child: Form(
                key: _formKey,
                autovalidateMode: AutovalidateMode.onUserInteraction,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    GestureDetector(
                      onTap: _pickFirstDate,
                      child: InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Дата',
                          border: OutlineInputBorder(),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(_fmt(_firstDate)),
                            const Icon(Icons.calendar_today),
                          ],
                        ),
                      ),
                    ),
                    // Мультивыбор — только при добавлении.
                    if (widget.allowMultiDate && !widget.isEditing) ...[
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
                                key: ValueKey(
                                  'workoutEntryDialog_dateChip|${_fmt(d)}',
                                ),
                                label: Text(_fmt(d)),
                                onDeleted: () => _removeDate(d),
                              ),
                            OutlinedButton.icon(
                              key: const Key('workoutEntryDialog_addDate'),
                              onPressed: _addDate,
                              icon: const Icon(Icons.add, size: 16),
                              label: const Text('Ещё дата'),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (!widget.isEditing) ...[
                      DropdownWithActions<int?>(
                        label: 'Тренировочный день',
                        value: _selectedDayId,
                        items: [
                          const DropdownMenuItem<int?>(
                            value: null,
                            child: Text('—'),
                          ),
                          ..._dayIdToName.entries.map(
                            (e) => DropdownMenuItem<int?>(
                              value: e.key,
                              child: Text(
                                e.value,
                                overflow: TextOverflow.ellipsis,
                                softWrap: false,
                              ),
                            ),
                          ),
                        ],
                        onChanged: (value) {
                          setState(() {
                            _selectedDayId = value;
                            _saveError = null;
                            _updateExercisesFromDay();
                          });
                        },
                        onAdd: () async {
                          final newId = await showTrainingDayDialog(
                            context: context,
                            store: widget.store,
                          );
                          if (newId == null || !mounted) return;
                          setState(() {
                            _rebuildDayMap();
                            _selectedDayId = newId;
                            _saveError = null;
                            _updateExercisesFromDay();
                          });
                        },
                        onEdit: () async {
                          final id = _selectedDayId;
                          if (id == null) return;
                          final day = widget.store.trainingDays.firstWhere(
                            (d) => d.id == id,
                            orElse: () => TrainingDayEntry(
                              id: 0,
                              name: '',
                              exercises: [],
                            ),
                          );
                          if (day.id == 0) return;
                          await showTrainingDayDialog(
                            context: context,
                            store: widget.store,
                            initialDay: day,
                          );
                          if (!mounted) return;
                          setState(() {
                            _rebuildDayMap();
                            if (_selectedDayId != null &&
                                !_dayIdToName.containsKey(_selectedDayId)) {
                              _selectedDayId = null;
                            }
                            _saveError = null;
                            _updateExercisesFromDay();
                          });
                        },
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (!widget.isEditing && _selectedDayId != null) ...[
                      const Align(
                        alignment: Alignment.centerLeft,
                        child: Text('Будут добавлены упражнения:'),
                      ),
                      const SizedBox(height: 8),
                      if (_exercisesFromDay.isEmpty)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'В этом дне пока нет упражнений. '
                            'Отредактируйте день или выберите другое упражнение ниже.',
                            style: TextStyle(
                              fontSize: 12,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        ..._exercisesFromDay.map((ex) {
                          final exerciseName =
                              _exerciseIdToName[ex.exerciseId] ?? '?';
                          final cardio =
                              _exerciseIsCardio[ex.exerciseId] ?? false;
                          final subtitleText = cardio
                              ? 'Интенсивность: ${ex.intensity}/10  |  Длительность: ${ex.duration} мин'
                              : '${ex.sets}×${ex.reps} вес: ${ex.weight} кг';
                          return ListTile(
                            title: Text(
                              cardio ? '$exerciseName (кардио)' : exerciseName,
                            ),
                            subtitle: Text(subtitleText),
                          );
                        }),
                    ] else ...[
                      DropdownWithActions<int>(
                        label: 'Упражнение',
                        value: _selectedExerciseId,
                        items: _exerciseItems(),
                        search: DropdownSearchConfig<int>(
                          labelBuilder: (id) => _exerciseIdToName[id] ?? '?',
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
                            _selectedExerciseId = value;
                            _fillFieldsForExercise(value, resetComment: true);
                          });
                        },
                        validator: (v) =>
                            v == null ? 'Выберите упражнение' : null,
                        onAdd: () async {
                          final newId = await showExerciseDialog(
                            context: context,
                            store: widget.store,
                          );
                          if (newId == null || !mounted) return;
                          setState(() {
                            _rebuildExerciseMaps();
                            _selectedExerciseId = newId;
                            _fillFieldsForExercise(newId, resetComment: true);
                          });
                        },
                        onEdit: () async {
                          final id = _selectedExerciseId;
                          if (id == null) return;
                          final current = widget.store.exercises.firstWhere(
                            (e) => e.id == id,
                            orElse: () => ExerciseEntry(id: 0, name: ''),
                          );
                          if (current.id == 0) return;
                          await showExerciseDialog(
                            context: context,
                            store: widget.store,
                            initial: current,
                          );
                          if (!mounted) return;
                          setState(() {
                            _rebuildExerciseMaps();
                            final newCardio = _exerciseIsCardio[id] ?? false;
                            if (newCardio != _isCardio) {
                              _fillFieldsForExercise(id);
                            }
                          });
                        },
                      ),
                      const SizedBox(height: 16),
                      if (_isCardio) ...[
                        NumberFieldWithButtons(
                          controller: _intensityController,
                          label: 'Интенсивность (0-10)',
                          step: 1,
                          min: 0,
                          max: 10,
                          errorText: _intensityError,
                          onChanged: (_) {
                            if (_intensityError != null) {
                              setState(() => _intensityError = null);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        NumberFieldWithButtons(
                          controller: _durationController,
                          label: 'Длительность (мин)',
                          step: 1,
                          min: 0,
                          errorText: _durationError,
                          onChanged: (_) {
                            if (_durationError != null) {
                              setState(() => _durationError = null);
                            }
                          },
                        ),
                      ] else ...[
                        NumberFieldWithButtons(
                          controller: _setsController,
                          label: 'Подходы',
                          step: 1,
                          min: 1,
                          errorText: _setsError,
                          onChanged: (_) {
                            if (_setsError != null) {
                              setState(() => _setsError = null);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        NumberFieldWithButtons(
                          controller: _repsController,
                          label: 'Повторения',
                          step: 1,
                          min: 1,
                          errorText: _repsError,
                          onChanged: (_) {
                            if (_repsError != null) {
                              setState(() => _repsError = null);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        NumberFieldWithButtons(
                          controller: _weightController,
                          label: 'Вес (кг)',
                          isDecimal: true,
                          step: 0.5,
                          min: 0,
                          errorText: _weightError,
                          onChanged: (_) {
                            if (_weightError != null) {
                              setState(() => _weightError = null);
                            }
                          },
                        ),
                        const SizedBox(height: 8),
                        NumberFieldWithButtons(
                          controller: _targetWeightController,
                          label: 'Целевой вес (кг) (опционально)',
                          helperText: 'оставьте пустым, если не нужно',
                          isDecimal: true,
                          step: 0.5,
                          min: 0,
                        ),
                      ],
                      if (_lastWorkout != null) ...[
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            'Значения из последней тренировки '
                            '${_lastWorkout!.date}',
                            style: TextStyle(
                              fontSize: 11,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ),
                      ],
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Checkbox(
                            value: _isExtra,
                            onChanged: (value) =>
                                setState(() => _isExtra = value ?? false),
                          ),
                          const Text('Выполнено дополнительно'),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextFormField(
                        controller: _commentController,
                        decoration: const InputDecoration(
                          labelText: 'Комментарий к выполнению',
                          hintText: 'оставьте пустым, если не нужно',
                          errorMaxLines: 3,
                        ),
                      ),
                    ],
                  ],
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
          onPressed: _save,
          child: Text(widget.isEditing ? 'Сохранить' : 'Добавить'),
        ),
      ],
    );
  }
}
