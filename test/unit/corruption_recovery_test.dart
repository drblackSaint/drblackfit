import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/utils/corruption_recovery.dart';

/// `fromMap`-заглушка: возвращает исходную map. Позволяет проверять
/// `recovered`/`skipped` без реальных сущностей.
Map<String, dynamic> _identity(Map<String, dynamic> m) => m;

void main() {
  group('as-is', () {
    test('валидный [] → success, пустой recovered', () {
      final a = tryRecoverFromString<Map<String, dynamic>>('[]', _identity);
      expect(a.success, isTrue);
      expect(a.recovered, isEmpty);
      expect(a.totalFound, 0);
      expect(a.skipped, 0);
      expect(a.strategy, 'as-is');
    });

    test('валидный [{...}] → одна запись', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first['id'], 1);
      expect(a.totalFound, 1);
      expect(a.skipped, 0);
      expect(a.strategy, 'as-is');
    });

    test('одна невалидная запись → skipped 1', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},"garbage"]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.totalFound, 2);
      expect(a.skipped, 1);
      expect(a.strategy, 'as-is');
    });
  });

  group('wrap-object', () {
    test('{"id":1} → 1 запись', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '{"id":1}',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first['id'], 1);
      expect(a.totalFound, 1);
      expect(a.skipped, 0);
      expect(a.strategy, 'wrap-object');
    });

    test('с пробелами вокруг объекта', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '  {"id":5}  ',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.first['id'], 5);
      expect(a.strategy, 'wrap-object');
    });
  });

  group('trim-tail', () {
    test('[{"id":1},{"id":2} → 2 записи', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},{"id":2}',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.totalFound, 2);
      expect(a.skipped, 0);
      expect(a.strategy, 'trim-tail');
    });

    test('[{"id":1}, → 1 запись', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.totalFound, 1);
      expect(a.strategy, 'trim-tail');
    });

    test('[{"id":1},{"id":2},{"id → 2 записи', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},{"id":2},{"id',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.totalFound, 2);
      expect(a.strategy, 'trim-tail');
    });

    test('не обрезает по } внутри строки', () {
      // `"comment":"}"` — } внутри строки, не должен считаться
      // закрывающей скобкой для trim-tail.
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1,"comment":"}"}',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first['comment'], '}');
      expect(a.strategy, 'trim-tail');
    });

    test('P3-2 A: лишняя } после массива → trim-tail, 1 запись', () {
      // `}` без парной `{` не считается валидным закрытием —
      // иначе lastClose указывал бы на неё, JSON был бы невалиден и
      // восстановление уходило бы в scan-braces.
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1}]}',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.strategy, 'trim-tail');
    });

    test('P3-2 B: лишние }]} после массива → trim-tail, 2 записи', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},{"id":2}]}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.strategy, 'trim-tail');
    });
  });

  group('scan-braces', () {
    test('[{...},garbage,{...}] → 2, skipped 0', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},garbage,{"id":2}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.totalFound, 2);
      expect(a.skipped, 0);
      expect(a.strategy, 'scan-braces');
    });

    test('[{...},{broken},{...}] → 2, skipped 1', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1},{broken},{"id":2}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.totalFound, 3);
      expect(a.skipped, 1);
      expect(a.strategy, 'scan-braces');
    });

    test('{ внутри строки не считается', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1,"comment":"{x}"},{"id":2}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.totalFound, 2);
      expect(a.skipped, 0);
    });

    test('escape \\" не сбивает inString', () {
      // Строка с escaped-кавычкой: {"id":1,"c":"a\"b"} — валидный JSON.
      final a = tryRecoverFromString<Map<String, dynamic>>(
        r'[{"id":1,"c":"a\"b"}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first['c'], 'a"b');
    });

    test('вложенность (trainingday) — только top-level', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":1,"exercises":[{"exerciseId":5}]},'
        '{"id":2,"exercises":[]}]',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 2);
      expect(a.totalFound, 2);
    });

    test('} без { не уводит depth в минус', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '}}{"id":1}',
        _identity,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.recovered.first['id'], 1);
      expect(a.totalFound, 1);
    });

    test('порядок записей сохранён', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        '[{"id":3},garbage,{"id":1},{"id":2}]',
        _identity,
      );
      expect(a.recovered.map((m) => m['id']).toList(), [3, 1, 2]);
    });
  });

  group('none', () {
    test('not json → failure', () {
      final a = tryRecoverFromString<Map<String, dynamic>>(
        'not json at all',
        _identity,
      );
      expect(a.success, isFalse);
      expect(a.recovered, isEmpty);
      expect(a.totalFound, 0);
      expect(a.skipped, 0);
      expect(a.strategy, 'none');
      expect(a.error, isNotNull);
    });

    test('пустая строка → failure', () {
      final a = tryRecoverFromString<Map<String, dynamic>>('', _identity);
      expect(a.success, isFalse);
      expect(a.strategy, 'none');
    });

    test('[,] → failure', () {
      final a = tryRecoverFromString<Map<String, dynamic>>('[,]', _identity);
      expect(a.success, isFalse);
    });
  });

  group('TrainingDayEntry — вложенные PlannedExercise', () {
    test('битый PlannedExercise проглочен, skipped 0', () {
      final a = tryRecoverFromString<TrainingDayEntry>(
        '[{"id":1,"name":"Day","exercises":['
        '{"exerciseId":1,"sets":3,"reps":10,"weight":50.0,"position":1},'
        '"garbage"'
        ']}]',
        TrainingDayEntry.fromMap,
      );
      expect(a.success, isTrue);
      expect(a.strategy, 'as-is');
      expect(a.recovered.length, 1);
      expect(a.totalFound, 1);
      expect(a.skipped, 0,
          reason: '_parseExercises глотает невалидные элементы');
      expect(a.recovered.first.exercises.length, 1);
    });

    test('top-level день без name → skipped 1', () {
      final a = tryRecoverFromString<TrainingDayEntry>(
        '[{"id":1,"name":"Day","exercises":[]},'
        '{"id":2,"exercises":[]}]',
        TrainingDayEntry.fromMap,
      );
      expect(a.success, isTrue);
      expect(a.recovered.length, 1);
      expect(a.skipped, 1,
          reason: 'name обязательно, fromMap бросит');
    });
  });
}