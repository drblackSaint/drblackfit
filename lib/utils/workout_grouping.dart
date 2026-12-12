import '../data/workout_entry.dart';
import 'pluralize.dart';

/// Группа записей одного упражнения внутри дня журнала.
class WorkoutExerciseGroup {
  WorkoutExerciseGroup({required this.exerciseId, required this.items});

  final int exerciseId;
  final List<WorkoutEntry> items;

  int get count => items.length;
}

/// Группирует записи дня по `exerciseId` в порядке первого появления.
///
/// Вход уже отсортирован по `order` (при равных `order` — по `id`,
/// см. `_refreshData`), поэтому порядок групп и записей детерминирован.
List<WorkoutExerciseGroup> groupWorkoutEntriesByExercise(
  List<WorkoutEntry> dayItems,
) {
  final groups = <int, WorkoutExerciseGroup>{};
  for (final entry in dayItems) {
    groups
        .putIfAbsent(
          entry.exerciseId,
          () => WorkoutExerciseGroup(
            exerciseId: entry.exerciseId,
            items: <WorkoutEntry>[],
          ),
        )
        .items
        .add(entry);
  }
  return groups.values.toList();
}

/// Заголовок группы: «Жим лёжа · 3 записи», «Бег (кардио) · 2 записи».
String formatWorkoutGroupTitle(String displayName, int count) =>
    '$displayName · $count ${pluralRu(count, 'запись', 'записи', 'записей')}';

/// Статус выполнения группы — как у сводки дня.
enum WorkoutGroupStatus { done, partial, none }

/// Разобранная подпись группы: статус и превью данных.
class WorkoutGroupSummary {
  const WorkoutGroupSummary({
    required this.status,
    required this.statusLabel,
    required this.done,
    required this.total,
    this.preview,
  });

  final WorkoutGroupStatus status;
  final String statusLabel;
  final int done;
  final int total;

  /// Диапазон веса (силовые) или интенсивности/времени (кардио).
  final String? preview;
}

/// Сводка группы для подписи.
///
/// Статус и текст — как в сводке дня: «✅ Выполнено»,
/// «◐ Выполнено X из N», «❌ Не выполнено».
WorkoutGroupSummary makeWorkoutGroupSummary(
  WorkoutExerciseGroup group, {
  required bool isCardio,
}) {
  final total = group.count;
  final done = group.items.where((w) => w.isExec).length;
  final status = done == total
      ? WorkoutGroupStatus.done
      : (done == 0 ? WorkoutGroupStatus.none : WorkoutGroupStatus.partial);
  final statusLabel = switch (status) {
    WorkoutGroupStatus.done => '✅ Выполнено',
    WorkoutGroupStatus.partial => '◐ Выполнено $done из $total',
    WorkoutGroupStatus.none => '❌ Не выполнено',
  };
  return WorkoutGroupSummary(
    status: status,
    statusLabel: statusLabel,
    done: done,
    total: total,
    preview: isCardio
        ? _cardioPreview(group.items)
        : _strengthPreview(group.items),
  );
}

String? _strengthPreview(List<WorkoutEntry> items) {
  final weights = items.map((w) => w.weight).where((w) => w > 0).toList();
  if (weights.isEmpty) return null;
  final min = weights.reduce((a, b) => a < b ? a : b);
  final max = weights.reduce((a, b) => a > b ? a : b);
  if (min == max) return '${_formatKgValue(min)} кг';
  return '${_formatKgValue(min)}–${_formatKgValue(max)} кг';
}

String? _cardioPreview(List<WorkoutEntry> items) {
  final parts = <String>[];

  final intensities =
      items.map((w) => w.intensity).where((i) => i > 0).toList();
  if (intensities.isNotEmpty) {
    final min = intensities.reduce((a, b) => a < b ? a : b);
    final max = intensities.reduce((a, b) => a > b ? a : b);
    parts.add(min == max ? '$min/10' : '$min–$max/10');
  }

  final durations = items.map((w) => w.duration).where((d) => d > 0).toList();
  if (durations.isNotEmpty) {
    final min = durations.reduce((a, b) => a < b ? a : b);
    final max = durations.reduce((a, b) => a > b ? a : b);
    parts.add(min == max ? '$min мин' : '$min–$max мин');
  }

  return parts.isEmpty ? null : parts.join(' · ');
}

String _formatKgValue(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(1);
