import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Защита от «забытого `_mutate`»: каждый публичный mutating-метод
/// `AppDataStore` должен быть в allowlist и идти через
/// `_mutate`/`_mutateVoid` с явным `touches:`.
///
/// Тест читает исходник как текст (а не рефлексию): так он ловит и
/// методы, которые ещё не подключены к `_mutate`, и вызовы `_mutate`
/// без `touches:`.
void main() {
  test('все публичные Future-методы AppDataStore в allowlist', () {
    // Read-only, recovery-обёртки и refresh*: не мутируют данные профиля
    // через store-API (refresh* только перечитывает менеджеры).
    const readOnlyOrSpecial = {
      'init', 'reloadAll', 'refreshCorruptionInfo',
      'applyRecovery', 'tryRecoverCorrupt', 'dismissQuarantine',
      'deleteCorruptFile', 'switchProfile',
      'refreshProfiles', 'refreshExercises', 'refreshCategories',
      'refreshTrainingDays', 'refreshWorkouts', 'refreshSettings',
      'refreshMeasurementCategories', 'refreshMeasurements',
      'refreshDayCategories',
      // Статическая фабрика для тестов — не instance-мутация.
      'createForTesting',
    };

    // Все 43 mutating-метода: каждый обязан идти через _mutate/_mutateVoid.
    const mutating = {
      'addProfile', 'updateProfile', 'deleteProfile',
      'addExercise', 'updateExercise', 'deleteExercise',
      'addCategory', 'updateCategory', 'deleteCategory',
      'addDayCategory', 'updateDayCategory', 'deleteDayCategory',
      'addMeasurementCategory', 'updateMeasurementCategory',
      'deleteMeasurementCategory',
      'addTrainingDay', 'updateTrainingDay', 'deleteTrainingDay',
      'bulkDeleteTrainingDays', 'restoreTrainingDay',
      'addWorkout', 'updateWorkout', 'deleteWorkout',
      'bulkDeleteWorkouts', 'restoreWorkout',
      'addWorkoutsBatch', 'updateWorkoutsBatch',
      'addMeasurement', 'updateMeasurement', 'deleteMeasurement',
      'bulkDeleteMeasurements', 'restoreMeasurement',
      'patchSettings', 'clearSettings', 'saveChartFilterState',
      'saveRestDuration', 'markDoubleTapSeen', 'markLongPressSeen',
      'dismissWorkoutTips', 'repeatLastWorkout', 'repeatSelectedWorkouts', 'repeatSelectedWorkoutsMulti', 'repeatLastWorkoutMulti',
    };

    final source =
        File('lib/repositories/app_data_store.dart').readAsStringSync();
    final methodPattern = RegExp(r'Future<[^;]+?>\s+(\w+)\s*\(');
    final found = <String>{};
    for (final m in methodPattern.allMatches(source)) {
      final name = m.group(1)!;
      if (name.startsWith('_')) continue;
      // `Future<T> Function()` в параметрах `_mutate`/`_mutateVoid` —
      // это тип колбэка, а не объявление метода.
      if (name == 'Function') continue;
      if (readOnlyOrSpecial.contains(name)) continue;
      found.add(name);
    }

    expect(
      found,
      equals(mutating),
      reason: 'Метод без _mutate: ${found.difference(mutating)}. '
          'Забытый mutating в allowlist: ${mutating.difference(found)}',
    );
  });

  test('каждый _mutate/_mutateVoid имеет touches:', () {
    final source =
        File('lib/repositories/app_data_store.dart').readAsStringSync();
    final callPattern = RegExp(r'_mutate(?:Void)?\s*(?:<[^>]+>)?\s*\(');
    var checked = 0;
    for (final m in callPattern.allMatches(source)) {
      // Объявления `Future<T> _mutate<T>({` и `Future<void> _mutateVoid({`
      // пропускаем: там `touches` — параметр, а не аргумент вызова.
      final before = source.substring(
        (m.start - 20).clamp(0, source.length),
        m.start,
      );
      if (before.contains('Future<')) continue;
      checked++;
      final window = source.substring(
        m.start,
        (m.start + 400).clamp(0, source.length),
      );
      expect(
        window.contains('touches:'),
        isTrue,
        reason: '_mutate без touches: '
            '${source.substring(m.start, (m.start + 120).clamp(0, source.length))}',
      );
    }
    // Sanity: regex действительно нашёл все 43 вызова (иначе тест
    // проходил бы «вхолостую»).
    expect(checked, 43, reason: 'найдено $checked вызовов _mutate/_mutateVoid');
  });

  /// Тест фиксирует четыре известные вложенные пары:
  /// `repeatLastWorkout`, `repeatSelectedWorkouts`,
  /// `repeatLastWorkoutMulti`, `repeatSelectedWorkoutsMulti` →
  /// `addWorkoutsBatch`. Перечисление методов не сканирует вложенность
  /// автоматически: новая вложенная пара — ответственность ревью.
  test('известные вложенные пары _mutate: touches внешнего ⊇ внутреннего',
      () {
    final source =
        File('lib/repositories/app_data_store.dart').readAsStringSync();

    // Текст метода от объявления до следующего объявления на том же
    // уровне (`\n  Future<`). Грубо, но достаточно: внутри этих методов
    // нет вложенных объявлений `Future<...> name(`.
    String methodSource(String name) {
      final decl = RegExp('Future<[^>]+>\\s+$name\\s*\\(').firstMatch(source);
      expect(decl, isNotNull, reason: 'метод $name не найден');
      final match = decl!;
      final next = RegExp(r'\n  Future<').firstMatch(
        source.substring(match.end),
      );
      final end = next == null ? source.length : match.end + next.start;
      return source.substring(match.start, end);
    }

    // Внутренний `_mutate` — `addWorkoutsBatch` (required touches).
    final inner = methodSource('addWorkoutsBatch');
    expect(
      inner,
      contains('touches: [_workoutManager]'),
      reason: 'внутренний _mutate обязан объявлять touches',
    );
    expect(
      inner,
      contains('_addWorkoutsBatchLocked('),
      reason: 'публичный addWorkoutsBatch идёт через приватное ядро',
    );

    for (final outer in const [
      'repeatLastWorkout',
      'repeatSelectedWorkouts',
      'repeatLastWorkoutMulti',
      'repeatSelectedWorkoutsMulti',
    ]) {
      final body = methodSource(outer);
      expect(
        body,
        contains('_addWorkoutsBatchLocked('),
        reason: '$outer — известная вложенная пара (helper без _mutate)',
      );
      expect(
        body,
        contains('touches: [_workoutManager]'),
        reason: '$outer: touches внешнего вызова обязан включать файл, '
            'который меняет внутренний addWorkoutsBatch',
      );
    }

    // Приватное ядро не берёт gate и не вызывает _mutate.
    final helper = methodSource('_addWorkoutsBatchLocked');
    expect(helper, isNot(contains('_mutate')));
    expect(helper, isNot(contains('_mutateVoid')));
    expect(helper, isNot(contains('gate.run')));
    expect(helper, isNot(contains('StorageWriteGate')));
  });
}
