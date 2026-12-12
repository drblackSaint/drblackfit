import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/workout_entry.dart';

/// Полностью заполненный фикстур: все 16 полей отличаются от дефолтов,
/// чтобы `copyWith`-ошибка (потеря поля) была видна.
WorkoutEntry fullFixture() => WorkoutEntry(
      id: 42,
      profileId: 7,
      date: '2026-01-15',
      exerciseId: 3,
      sets: 4,
      reps: 8,
      weight: 62.5,
      calories: 301.0,
      isExtra: true,
      isExec: true,
      order: 5,
      completedSets: 2,
      targetWeight: 65.0,
      intensity: 8,
      duration: 90,
      comment: 'тяжело',
    );

void main() {
  group('WorkoutEntry.copyWith', () {
    test('без аргументов — полная копия', () {
      final e = fullFixture();
      expect(e.copyWith().toMap(), e.toMap());
    });

    test('меняет только переданное поле', () {
      final e = fullFixture();
      // Ключ → объект, у которого изменено ровно это поле.
      final patch = <String, WorkoutEntry>{
        'id': e.copyWith(id: 1),
        'profileId': e.copyWith(profileId: 1),
        'date': e.copyWith(date: '2026-02-02'),
        'exerciseId': e.copyWith(exerciseId: 9),
        'sets': e.copyWith(sets: 1),
        'reps': e.copyWith(reps: 1),
        'weight': e.copyWith(weight: 1.0),
        'calories': e.copyWith(calories: 1.0),
        'isExtra': e.copyWith(isExtra: false),
        'isExec': e.copyWith(isExec: false),
        'order': e.copyWith(order: 1),
        'completedSets': e.copyWith(completedSets: 1),
        'targetWeight': e.copyWith(targetWeight: 1.0),
        'intensity': e.copyWith(intensity: 1),
        'duration': e.copyWith(duration: 1),
        'comment': e.copyWith(comment: ''),
      };
      final base = e.toMap();
      // Guard: патчи покрывают ровно все ключи toMap.
      expect(patch.keys.toSet(), base.keys.toSet());
      for (final entry in patch.entries) {
        final after = entry.value.toMap();
        for (final key in base.keys) {
          if (key == entry.key) continue;
          expect(after[key], base[key],
              reason:
                  'поле $key должно сохраниться при copyWith(${entry.key})');
        }
      }
    });

    test('guard: набор ключей toMap зафиксирован', () {
      // Новое поле в модели обязано попасть сюда и в copyWith.
      expect(fullFixture().toMap().keys.toSet(), {
        'id',
        'profileId',
        'sets',
        'reps',
        'weight',
        'targetWeight',
        'intensity',
        'duration',
        'comment',
        'date',
        'exerciseId',
        'calories',
        'isExtra',
        'isExec',
        'order',
        'completedSets',
      });
    });

    test('fromMap(toMap) — round-trip', () {
      final e = fullFixture();
      expect(WorkoutEntry.fromMap(e.toMap()).toMap(), e.toMap());
    });

    test('повтор тренировки: copyWith(id: 0) сохраняет данные', () {
      final e = fullFixture();
      final copy = e.copyWith(id: 0, isExec: false, order: 1);
      expect(copy.id, 0);
      expect(copy.isExec, isFalse);
      expect(copy.order, 1);
      // Всё остальное — как в исходной записи.
      expect(copy.comment, 'тяжело');
      expect(copy.targetWeight, 65.0);
      expect(copy.intensity, 8);
      expect(copy.duration, 90);
      expect(copy.calories, 301.0);
      expect(copy.isExtra, isTrue);
      expect(copy.profileId, 7);
      expect(copy.date, '2026-01-15');
    });
  });
}
