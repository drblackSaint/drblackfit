import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/utils/workout_execution.dart';

/// Табличные тесты чистых переходов выполнения (см. план
/// `workout-set-progress-and-auto-rest-timer.md § 5.1`).
///
/// Таймер здесь — только намерение (`startRestTimer`/`stopRestTimer`):
/// UI применяет его после успешной записи.
void main() {
  WorkoutEntry entry({
    required int sets,
    int completedSets = 0,
    bool isExec = false,
  }) =>
      WorkoutEntry(
        id: 1,
        date: '2026-11-23',
        exerciseId: 10,
        sets: sets,
        reps: 8,
        weight: 50,
        completedSets: completedSets,
        isExec: isExec,
      );

  group('advanceExecution', () {
    // sets, track, auto, c, isExec, ожидаемые c/isExec/start/stop.
    final cases = <({
      int sets,
      bool track,
      bool auto,
      int completed,
      bool isExec,
      int expectedCompleted,
      bool expectedExec,
      bool start,
      bool stop,
    })>[
      // A выключена — старое поведение, таймер не трогаем (только sync).
      (
        sets: 3,
        track: false,
        auto: true,
        completed: 0,
        isExec: false,
        expectedCompleted: 3,
        expectedExec: true,
        start: false,
        stop: false,
      ),
      (
        sets: 3,
        track: false,
        auto: true,
        completed: 3,
        isExec: true,
        expectedCompleted: 0,
        expectedExec: false,
        start: false,
        stop: false,
      ),
      // A включена, B выключена — старта нет, завершение гасит таймер.
      (
        sets: 3,
        track: true,
        auto: false,
        completed: 0,
        isExec: false,
        expectedCompleted: 1,
        expectedExec: false,
        start: false,
        stop: false,
      ),
      (
        sets: 3,
        track: true,
        auto: false,
        completed: 2,
        isExec: false,
        expectedCompleted: 3,
        expectedExec: true,
        start: false,
        stop: true,
      ),
      // A + B — промежуточные подходы стартуют таймер.
      (
        sets: 3,
        track: true,
        auto: true,
        completed: 0,
        isExec: false,
        expectedCompleted: 1,
        expectedExec: false,
        start: true,
        stop: false,
      ),
      (
        sets: 3,
        track: true,
        auto: true,
        completed: 1,
        isExec: false,
        expectedCompleted: 2,
        expectedExec: false,
        start: true,
        stop: false,
      ),
      // Последний подход — стоп без старта.
      (
        sets: 3,
        track: true,
        auto: true,
        completed: 2,
        isExec: false,
        expectedCompleted: 3,
        expectedExec: true,
        start: false,
        stop: true,
      ),
      // Сброс выполненной записи.
      (
        sets: 3,
        track: true,
        auto: true,
        completed: 3,
        isExec: true,
        expectedCompleted: 0,
        expectedExec: false,
        start: false,
        stop: true,
      ),
      // Счётчик уже дошёл до sets, но isExec == false (битые данные).
      (
        sets: 3,
        track: true,
        auto: true,
        completed: 3,
        isExec: false,
        expectedCompleted: 0,
        expectedExec: false,
        start: false,
        stop: true,
      ),
      (
        sets: 3,
        track: true,
        auto: false,
        completed: 3,
        isExec: false,
        expectedCompleted: 0,
        expectedExec: false,
        start: false,
        stop: true,
      ),
      // sets == 1: первый же тап завершает.
      (
        sets: 1,
        track: true,
        auto: true,
        completed: 0,
        isExec: false,
        expectedCompleted: 1,
        expectedExec: true,
        start: false,
        stop: true,
      ),
      // Кардио (sets == 0): обычный toggle, счётчик 0, таймер не трогаем.
      (
        sets: 0,
        track: true,
        auto: true,
        completed: 0,
        isExec: false,
        expectedCompleted: 0,
        expectedExec: true,
        start: false,
        stop: false,
      ),
      // Легаси: isExec == true, счётчика нет — тап сбрасывает.
      (
        sets: 3,
        track: true,
        auto: true,
        completed: 0,
        isExec: true,
        expectedCompleted: 0,
        expectedExec: false,
        start: false,
        stop: true,
      ),
    ];

    for (final c in cases) {
      test(
        'sets=${c.sets}, track=${c.track}, auto=${c.auto}, '
        'c=${c.completed}, isExec=${c.isExec}',
        () {
          final step = advanceExecution(
            entry(
              sets: c.sets,
              completedSets: c.completed,
              isExec: c.isExec,
            ),
            trackSets: c.track,
            autoRestTimer: c.auto,
          );

          expect(step.entry.completedSets, c.expectedCompleted,
              reason: 'completedSets');
          expect(step.entry.isExec, c.expectedExec, reason: 'isExec');
          expect(step.startRestTimer, c.start, reason: 'startRestTimer');
          expect(step.stopRestTimer, c.stop, reason: 'stopRestTimer');
          // Одновременно старт и стоп не выставляются.
          expect(step.startRestTimer && step.stopRestTimer, isFalse);
          // Остальные поля записи не меняются.
          expect(step.entry.id, 1);
          expect(step.entry.date, '2026-11-23');
          expect(step.entry.sets, c.sets);
        },
      );
    }

    test('инвариант: 0 <= completedSets <= sets на всех шагах', () {
      for (var sets = 0; sets <= 5; sets++) {
        for (var completed = 0; completed <= 6; completed++) {
          for (final isExec in [false, true]) {
            for (final track in [false, true]) {
              for (final auto in [false, true]) {
                final step = advanceExecution(
                  entry(
                    sets: sets,
                    completedSets: completed.clamp(0, sets).toInt(),
                    isExec: isExec,
                  ),
                  trackSets: track,
                  autoRestTimer: auto,
                );
                expect(step.entry.completedSets, greaterThanOrEqualTo(0));
                expect(step.entry.completedSets, lessThanOrEqualTo(sets),
                    reason: 'sets=$sets track=$track');
              }
            }
          }
        }
      }
    });
  });

  group('applySetsEdit', () {
    test('sets не менялся — прогресс и isExec сохраняются', () {
      final e = entry(sets: 3, completedSets: 2);
      final edited = applySetsEdit(e, newSets: 3);
      expect(edited.sets, 3);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isFalse);

      final done = entry(sets: 3, completedSets: 3, isExec: true);
      final editedDone = applySetsEdit(done, newSets: 3);
      expect(editedDone.completedSets, 3);
      expect(editedDone.isExec, isTrue);
    });

    test('уменьшение sets обрезает прогресс; все новые выполнены → isExec', () {
      final e = entry(sets: 3, completedSets: 2);
      final edited = applySetsEdit(e, newSets: 2);
      expect(edited.sets, 2);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isTrue);

      final partial = applySetsEdit(e, newSets: 1);
      expect(partial.sets, 1);
      expect(partial.completedSets, 1);
      expect(partial.isExec, isTrue);
    });

    test('уменьшение sets ниже прогресса: clamp + isExec', () {
      final e = entry(sets: 5, completedSets: 3);
      final edited = applySetsEdit(e, newSets: 2);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isTrue);
    });

    test('увеличение sets сбрасывает isExec, прогресс сохраняется', () {
      final e = entry(sets: 3, completedSets: 2);
      final edited = applySetsEdit(e, newSets: 4);
      expect(edited.sets, 4);
      expect(edited.completedSets, 2);
      expect(edited.isExec, isFalse);

      final done = entry(sets: 3, completedSets: 3, isExec: true);
      final editedDone = applySetsEdit(done, newSets: 5);
      expect(editedDone.completedSets, 3);
      expect(editedDone.isExec, isFalse);
    });

    test('кардио (newSets == 0): счётчик 0, isExec false', () {
      final e = entry(sets: 3, completedSets: 2);
      final edited = applySetsEdit(e, newSets: 0);
      expect(edited.sets, 0);
      expect(edited.completedSets, 0);
      expect(edited.isExec, isFalse);
    });

    test('отрицательный newSets трактуется как 0', () {
      final edited = applySetsEdit(entry(sets: 3, completedSets: 2), newSets: -1);
      expect(edited.sets, 0);
      expect(edited.completedSets, 0);
      expect(edited.isExec, isFalse);
    });

    test('остальные поля не меняются', () {
      final e = WorkoutEntry(
        id: 7,
        profileId: 3,
        date: '2026-11-23',
        exerciseId: 10,
        sets: 3,
        reps: 8,
        weight: 62.5,
        calories: 100,
        isExtra: true,
        order: 4,
        completedSets: 1,
        targetWeight: 65,
        intensity: 6,
        duration: 30,
        comment: 'x',
      );
      final edited = applySetsEdit(e, newSets: 2);
      expect(edited.id, 7);
      expect(edited.profileId, 3);
      expect(edited.date, '2026-11-23');
      expect(edited.exerciseId, 10);
      expect(edited.reps, 8);
      expect(edited.weight, 62.5);
      expect(edited.calories, 100);
      expect(edited.isExtra, isTrue);
      expect(edited.order, 4);
      expect(edited.targetWeight, 65);
      expect(edited.intensity, 6);
      expect(edited.duration, 30);
      expect(edited.comment, 'x');
      expect(edited.sets, 2);
      expect(edited.completedSets, 1);
    });
  });
}
