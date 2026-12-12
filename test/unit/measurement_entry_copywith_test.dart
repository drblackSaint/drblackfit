import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/measurement_entry.dart';

/// Полностью заполненный фикстур: все поля отличаются от дефолтов.
MeasurementEntry fullFixture() => MeasurementEntry(
      id: 42,
      profileId: 7,
      categoryId: 3,
      value: 80.5,
      date: '2026-01-15',
      comment: 'утром',
    );

void main() {
  group('MeasurementEntry.copyWith', () {
    test('без аргументов — полная копия', () {
      final e = fullFixture();
      expect(e.copyWith().toMap(), e.toMap());
    });

    test('меняет только переданное поле', () {
      final e = fullFixture();
      final patch = <String, MeasurementEntry>{
        'id': e.copyWith(id: 1),
        'profileId': e.copyWith(profileId: 1),
        'categoryId': e.copyWith(categoryId: 9),
        'value': e.copyWith(value: 1.0),
        'date': e.copyWith(date: '2026-02-02'),
        'comment': e.copyWith(comment: 'вечером'),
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
        'categoryId',
        'value',
        'date',
        'comment',
      });
    });

    test('fromMap(toMap) — round-trip', () {
      final e = fullFixture();
      expect(MeasurementEntry.fromMap(e.toMap()).toMap(), e.toMap());
    });

    // ---- nullable comment: sentinel-поведение ----

    test('comment: отсутствие аргумента сохраняет', () {
      final e = MeasurementEntry(
        id: 1,
        categoryId: 2,
        value: 80,
        date: '2026-01-01',
        comment: 'x',
      );
      expect(e.copyWith(value: 81).comment, 'x');
    });

    test('comment: null стирает', () {
      final e = MeasurementEntry(
        id: 1,
        categoryId: 2,
        value: 80,
        date: '2026-01-01',
        comment: 'x',
      );
      expect(e.copyWith(comment: null).comment, isNull);
    });

    test('comment: null у записи без комментария — остаётся null', () {
      final e = MeasurementEntry(
        id: 1,
        categoryId: 2,
        value: 80,
        date: '2026-01-01',
      );
      expect(e.copyWith(comment: null).comment, isNull);
    });

    test('comment: строка ставится', () {
      final e = MeasurementEntry(
        id: 1,
        categoryId: 2,
        value: 80,
        date: '2026-01-01',
      );
      expect(e.copyWith(comment: 'y').comment, 'y');
    });
  });
}
