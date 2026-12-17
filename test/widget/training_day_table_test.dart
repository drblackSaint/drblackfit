import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:provider/provider.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/planned_exercise.dart';
import 'package:drblackfit/data/training_day_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/widgets/glass_button.dart';
import 'package:drblackfit/widgets/training_day_table.dart';

import 'package:flutter/gestures.dart' show kSecondaryMouseButton, kPrimaryMouseButton, PointerDeviceKind;

/// Регресс на баг «Потеря `TrainingDayEntry.comment` при правке
/// упражнений в `TrainingDayTable`».
///
/// Все 6 мест создания `TrainingDayEntry` в `TrainingDayTable`
/// (`_moveExerciseUp`, `_moveExerciseDown`, `_editExerciseInDay`,
/// delete-exercise, add-exercise, `_copyDay`) должны сохранять
/// `comment` (а вместе с ним — `profileId` и `categoryId`).
///
/// Фикс: `TrainingDayEntry.copyWith` + приватный хелпер
/// `_updateDayExercises` в `TrainingDayTable` + новый параметр
/// `initialComment` у `showTrainingDayDialog`.
void main() {
  late Directory tempDir;
  late AppDataStore store;

  setUpAll(() async {
    await initializeDateFormatting('ru', null);
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_day_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  Widget wrap() => ChangeNotifierProvider<AppDataStore>.value(
        value: store,
        child: const MaterialApp(
          home: Scaffold(body: TrainingDayTable()),
        ),
      );

  /// Создаёт один день с непустым comment и N упражнениями.
  /// Возвращает созданную запись — из неё берём исходные id/порядок.
  Future<TrainingDayEntry> seedDay({
    String comment = 'не терять этот комментарий',
    int exerciseCount = 2,
  }) async {
    final exercises = <PlannedExercise>[];
    for (int i = 0; i < exerciseCount; i++) {
      exercises.add(PlannedExercise(
        id: 0,
        exerciseId: store.exercises[i].id,
        sets: 3,
        reps: 10,
        weight: 50.0,
        position: i + 1,
      ));
    }
    await store.addTrainingDay(TrainingDayEntry(
      id: 0,
      name: 'TestDay',
      exercises: exercises,
      comment: comment,
    ));
    return store.trainingDays.single;
  }

  /// Монтирует `TrainingDayTable`, раскрывает категорию «Без категории»
  /// и сам день `TestDay`.
  Future<void> openDay(WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    // Категория с id=0 называется «Без категории (N)».
    await tester.tap(find.textContaining('Без категории'));
    await tester.pumpAndSettle();

    // Разворачиваем день.
    await tester.tap(find.text('TestDay'));
    await tester.pumpAndSettle();
  }

  // ==================== Sanity ====================
  //
  // Если seed вдруг создаст пустой comment — все последующие
  // проверки «comment сохранился» пройдут ложно-положительно.
  // Отдельный тест гарантирует, что seed корректен.

  testWidgets('sanity: seed создаёт день с непустым comment',
      (tester) async {
    await seedDay(comment: 'день ног, не забыть про разминку');
    expect(
      store.trainingDays.single.comment,
      'день ног, не забыть про разминку',
    );
  });

  // ==================== _moveExerciseUp ====================

  testWidgets(
      '_moveExerciseUp сохраняет comment и меняет порядок упражнений',
      (tester) async {
    final original = await seedDay(comment: 'день ног');
    final secondExId = original.exercises[1].exerciseId;

    await openDay(tester);

    // Long-press по `ListTile` второго упражнения — не по `Text`
    // (иначе может сработать внешний `GestureDetector(onLongPress)`
    // карточки дня и открыть меню «Создать копию»).
    final secondName = store.exercises[1].name;
    final secondTile = find.ancestor(
      of: find.text(secondName),
      matching: find.byType(ListTile),
    );
    await tester.longPress(secondTile);
    await tester.pumpAndSettle();

    expect(find.text('Переместить вверх'), findsOneWidget);
    await tester.tap(find.text('Переместить вверх'));
    await tester.pumpAndSettle();

    // Главное: comment не потерян.
    expect(store.trainingDays.single.comment, 'день ног');
    // Побочно: порядок действительно изменился.
    expect(
      store.trainingDays.single.exercises.first.exerciseId,
      secondExId,
    );
  });

  // ==================== _moveExerciseDown ====================

  testWidgets(
      '_moveExerciseDown сохраняет comment и меняет порядок упражнений',
      (tester) async {
    final original = await seedDay(comment: 'день ног');
    final firstExId = original.exercises[0].exerciseId;

    await openDay(tester);

    final firstName = store.exercises[0].name;
    final firstTile = find.ancestor(
      of: find.text(firstName),
      matching: find.byType(ListTile),
    );
    await tester.longPress(firstTile);
    await tester.pumpAndSettle();

    expect(find.text('Переместить вниз'), findsOneWidget);
    await tester.tap(find.text('Переместить вниз'));
    await tester.pumpAndSettle();

    expect(store.trainingDays.single.comment, 'день ног');
    expect(store.trainingDays.single.exercises.last.exerciseId, firstExId);
  });

  // ==================== _editExerciseInDay ====================

  testWidgets(
      '_editExerciseInDay (без изменений) сохраняет comment дня',
      (tester) async {
    await seedDay(comment: 'день ног');
    await openDay(tester);

    // Иконка «редактировать» первого упражнения в ExpansionTile.
    // `.first` — потому что внизу есть ещё GlassButton «Изменить день»
    // (он рендерится ниже в дереве — список выше, кнопки ниже).
    await tester.tap(find.byIcon(Icons.edit).first);
    await tester.pumpAndSettle();

    // Диалог редактирования упражнения: сохраняем без изменений.
    await tester
        .ensureVisible(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
    await tester.pumpAndSettle();

    expect(store.trainingDays.single.comment, 'день ног');
  });

  // ==================== Удаление упражнения в дне ====================

  testWidgets(
      'удаление упражнения в дне сохраняет comment дня',
      (tester) async {
    await seedDay(comment: 'день ног');
    await openDay(tester);

    final beforeCount = store.trainingDays.single.exercises.length;
    // Имя первого упражнения в дне — по нему находим его `ListTile`.
    final firstName = store.exercises[0].name;

    // Ищем корзину **внутри** `ListTile` нужного упражнения — не
    // зависим от порядка иконок в дереве и от нижней панели
    // `GlassButton` «Удалить день».
    final deleteIconInTile = find.descendant(
      of: find.ancestor(
        of: find.text(firstName),
        matching: find.byType(ListTile),
      ),
      matching: find.byIcon(Icons.delete),
    );
    await tester.tap(deleteIconInTile);
    await tester.pumpAndSettle();

    expect(store.trainingDays.single.comment, 'день ног');
    expect(
      store.trainingDays.single.exercises.length,
      beforeCount - 1,
    );
  });

  // ==================== Добавление упражнения в день ====================

  testWidgets(
      'добавление упражнения в день сохраняет comment дня',
      (tester) async {
    await seedDay(comment: 'день ног', exerciseCount: 1);
    await openDay(tester);

    final beforeCount = store.trainingDays.single.exercises.length;

    await tester.tap(find.text('Добавить упражнение'));
    await tester.pumpAndSettle();

    // В диалоге добавления поле «Вес» пустое (нет last workout →
    // `weightController.text = ''`), а валидация требует вес.
    // Заполняем вес, иначе `Navigator.pop` не сработает.
    //
    // `.first` — `find.text('Вес (кг)')` может матчить 2 `Text`-виджета
    // (floating + rest label в `InputDecorator`), и тогда `find.ancestor`
    // вернёт 2 `TextField` → `enterText` упадёт с «Expected 1, got 2».
    final weightField = find.ancestor(
      of: find.text('Вес (кг)'),
      matching: find.byType(TextField),
    ).first;
    await tester.ensureVisible(weightField);
    await tester.pumpAndSettle();
    await tester.enterText(weightField, '50');
    await tester.pump();

    await tester.ensureVisible(find.widgetWithText(TextButton, 'Добавить'));
    await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
    await tester.pumpAndSettle();

    expect(store.trainingDays.single.comment, 'день ног');
    expect(
      store.trainingDays.single.exercises.length,
      beforeCount + 1,
    );
  });

  // ==================== _copyDay ====================

  testWidgets(
      '_copyDay переносит comment из оригинала в копию',
      (tester) async {
    final original = await seedDay(comment: 'оригинальный комментарий');
    await openDay(tester);

    // Long-press по названию дня → bottom sheet → «Создать копию».
    await tester.longPress(find.text('TestDay'));
    await tester.pumpAndSettle();

    expect(find.text('Создать копию'), findsOneWidget);
    await tester.tap(find.text('Создать копию'));
    await tester.pumpAndSettle();

    // В диалоге новой копии: имя предзаполнено «TestDay (копия)»,
    // comment — из `initialComment` (новая правка `showTrainingDayDialog`).
    await tester.ensureVisible(find.widgetWithText(TextButton, 'Добавить'));
    await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
    await tester.pumpAndSettle();

    // В сторе — две записи: оригинал и копия.
    expect(store.trainingDays.length, 2);

    final copy = store.trainingDays
        .firstWhere((d) => d.id != original.id);
    expect(copy.name, 'TestDay (копия)');
    // Главное: comment не потерян.
    expect(copy.comment, 'оригинальный комментарий');
  });

  // ==================== Правый клик (desktop) ====================
  //
  // На Windows/macOS пользователь не привык к long-press. Правый клик
  // мыши должен открывать то же меню, что long-press:
  //  - по шапке дня (ExpansionTile) → «Создать копию»;
  //  - по строке упражнения (ListTile) → «Переместить вверх/вниз».
  //
  // Вложенность: GestureDetector упражнения побеждает в arena при
  // клике по упражнению; GestureDetector дня — при клике по шапке.
  // Это то же поведение, что и для onLongPress (покрыто выше).

  group('правый клик по шапке дня', () {
    testWidgets('открывает меню «Создать копию»', (tester) async {
      await seedDay();
      await openDay(tester);

      await tester.tap(
        find.text('TestDay'),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(find.text('Создать копию'), findsOneWidget);
    });

    testWidgets('левый клик не открывает меню копии', (tester) async {
      await seedDay();
      await openDay(tester);

      // Левый клик по шапке дня — toggle ExpansionTile (сворачивает
      // раскрытый день). Меню копии при этом не показывается.
      await tester.tap(
        find.text('TestDay'),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(find.text('Создать копию'), findsNothing);
    });
  });

  group('правый клик по строке упражнения', () {
    testWidgets('открывает меню «Переместить вверх/вниз»',
        (tester) async {
      // 3 упражнения → у среднего (idx=1) доступны оба пункта:
      // canMoveUp = 1 > 0, canMoveDown = 1 < 2. С 2 упражнениями
      // у idx=1 доступен только «вверх», у idx=0 — только «вниз».
      await seedDay(exerciseCount: 3);
      await openDay(tester);

      // Кликаем по имени среднего упражнения (внутри ListTile, но
      // не по иконкам trailing — там свои обработчики).
      await tester.tap(
        find.text(store.exercises[1].name),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      // Среднее упражнение — доступны оба пункта.
      expect(find.text('Переместить вверх'), findsOneWidget);
      expect(find.text('Переместить вниз'), findsOneWidget);
    });

        testWidgets('первое упражнение: только «вниз»', (tester) async {
      await seedDay(exerciseCount: 3);
      await openDay(tester);
      await tester.tap(
        find.text(store.exercises[0].name),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Переместить вверх'), findsNothing);
      expect(find.text('Переместить вниз'), findsOneWidget);
    });

    testWidgets('последнее упражнение: только «вверх»', (tester) async {
      await seedDay(exerciseCount: 3);
      await openDay(tester);
      await tester.tap(
        find.text(store.exercises[2].name),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('Переместить вверх'), findsOneWidget);
      expect(find.text('Переместить вниз'), findsNothing);
    });

    testWidgets('правый клик по упражнению НЕ открывает меню копии дня',
        (tester) async {
      await seedDay();
      await openDay(tester);

      await tester.tap(
        find.text(store.exercises[1].name),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      // Вложенный GestureDetector упражнения выиграл arena —
      // меню копии дня не появилось.
      expect(find.text('Создать копию'), findsNothing);
    });

    testWidgets('единственное упражнение: меню перемещения не открывается',
        (tester) async {
      await seedDay(exerciseCount: 1);
      await openDay(tester);

      await tester.tap(
        find.text(store.exercises[0].name),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();

      expect(find.byType(BottomSheet), findsNothing);
      expect(find.text('Переместить вверх'), findsNothing);
      expect(find.text('Переместить вниз'), findsNothing);
    });
  });

  // ==================== Импортированный день: массив не по position ====================

  group('импортированный день: операции идут по порядку position', () {
    late List<int> ex; // [A, B, C]; A — position 1, B — 2, C — 3.

    /// Как после импорта: в массиве [B(pos2), A(pos1), C(pos3)], а UI
    /// показывает [A, B, C]. Все индексы в дереве — из отображаемого списка.
    Future<void> seedUnsortedDay() async {
      ex = [
        store.exercises[0].id,
        store.exercises[1].id,
        store.exercises[2].id,
      ];
      await store.addTrainingDay(TrainingDayEntry(
        id: 0,
        name: 'TestDay',
        exercises: [
          PlannedExercise(
            id: 0,
            exerciseId: ex[1],
            sets: 4,
            reps: 8,
            weight: 60.0,
            position: 2,
          ),
          PlannedExercise(
            id: 0,
            exerciseId: ex[0],
            sets: 3,
            reps: 10,
            weight: 50.0,
            position: 1,
          ),
          PlannedExercise(
            id: 0,
            exerciseId: ex[2],
            sets: 5,
            reps: 5,
            weight: 70.0,
            position: 3,
          ),
        ],
        comment: 'импорт',
      ));
    }

    List<PlannedExercise> byPosition(TrainingDayEntry day) =>
        List<PlannedExercise>.from(day.exercises)
          ..sort((a, b) => a.position.compareTo(b.position));

    Finder exerciseTile(int exerciseId) {
      final name = store.exercises
          .firstWhere((e) => e.id == exerciseId)
          .name;
      return find.ancestor(
        of: find.text(name),
        matching: find.byType(ListTile),
      );
    }

    testWidgets('«Переместить вниз» двигает отображаемое упражнение',
        (tester) async {
      await seedUnsortedDay();
      await openDay(tester);

      // В UI первым показан A (position 1), хотя в массиве он второй.
      await tester.longPress(exerciseTile(ex[0]));
      await tester.pumpAndSettle();
      expect(find.text('Переместить вниз'), findsOneWidget);
      await tester.tap(find.text('Переместить вниз'));
      await tester.pumpAndSettle();

      final after = byPosition(store.trainingDays.single);
      expect(
        after.map((e) => e.exerciseId).toList(),
        [ex[1], ex[0], ex[2]],
      );
      expect(after.map((e) => e.position).toList(), [1, 2, 3]);
      expect(store.trainingDays.single.comment, 'импорт');
    });

    testWidgets('«Переместить вверх» двигает отображаемое упражнение',
        (tester) async {
      await seedUnsortedDay();
      await openDay(tester);

      // B показан вторым (index 1), но в сыром массиве лежит первым.
      await tester.longPress(exerciseTile(ex[1]));
      await tester.pumpAndSettle();
      expect(find.text('Переместить вверх'), findsOneWidget);
      await tester.tap(find.text('Переместить вверх'));
      await tester.pumpAndSettle();

      final after = byPosition(store.trainingDays.single);
      expect(
        after.map((e) => e.exerciseId).toList(),
        [ex[1], ex[0], ex[2]],
      );
      expect(after.map((e) => e.position).toList(), [1, 2, 3]);
      expect(store.trainingDays.single.comment, 'импорт');
    });

    testWidgets('редактирование меняет отображаемое упражнение, не подменяя чужое',
        (tester) async {
      await seedUnsortedDay();
      await openDay(tester);

      final editInTile = find.descendant(
        of: exerciseTile(ex[0]),
        matching: find.byIcon(Icons.edit),
      );
      await tester.tap(editInTile);
      await tester.pumpAndSettle();

      final weightField = find
          .ancestor(
            of: find.text('Вес (кг)'),
            matching: find.byType(TextField),
          )
          .first;
      await tester.ensureVisible(weightField);
      await tester.pumpAndSettle();
      await tester.enterText(weightField, '55');
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Сохранить'));
      await tester.tap(find.widgetWithText(TextButton, 'Сохранить'));
      await tester.pumpAndSettle();

      final after = byPosition(store.trainingDays.single);
      expect(
        after.map((e) => e.exerciseId).toList(),
        [ex[0], ex[1], ex[2]],
      );
      expect(after.map((e) => e.position).toList(), [1, 2, 3]);
      expect(after[0].weight, 55.0);
      expect(after[1].weight, 60.0, reason: 'вес B не должен измениться');
      expect(store.trainingDays.single.comment, 'импорт');
    });

    testWidgets('удаление удаляет отображаемое упражнение', (tester) async {
      await seedUnsortedDay();
      await openDay(tester);

      final deleteInTile = find.descendant(
        of: exerciseTile(ex[0]),
        matching: find.byIcon(Icons.delete),
      );
      await tester.tap(deleteInTile);
      await tester.pumpAndSettle();

      final after = byPosition(store.trainingDays.single);
      expect(after.map((e) => e.exerciseId).toList(), [ex[1], ex[2]]);
      expect(after.map((e) => e.position).toList(), [1, 2]);
      expect(store.trainingDays.single.comment, 'импорт');
    });

    testWidgets('добавление упражнения сохраняет порядок существующих',
        (tester) async {
      await seedUnsortedDay();
      await openDay(tester);

      await tester.tap(find.text('Добавить упражнение'));
      await tester.pumpAndSettle();

      // Диалог по умолчанию выбирает первое упражнение справочника (A);
      // новое упражнение должно добавиться в конец, не перевернув день.
      final weightField = find
          .ancestor(
            of: find.text('Вес (кг)'),
            matching: find.byType(TextField),
          )
          .first;
      await tester.ensureVisible(weightField);
      await tester.pumpAndSettle();
      await tester.enterText(weightField, '40');
      await tester.pump();
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Добавить'));
      await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
      await tester.pumpAndSettle();

      final after = byPosition(store.trainingDays.single);
      expect(
        after.map((e) => e.exerciseId).toList(),
        [ex[0], ex[1], ex[2], ex[0]],
      );
      expect(after.map((e) => e.position).toList(), [1, 2, 3, 4]);
      expect(after.last.weight, 40.0);
      expect(store.trainingDays.single.comment, 'импорт');
    });

    testWidgets('копия дня сохраняет порядок position', (tester) async {
      await seedUnsortedDay();
      final original = store.trainingDays.single;
      await openDay(tester);

      await tester.longPress(find.text('TestDay'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Создать копию'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.widgetWithText(TextButton, 'Добавить'));
      await tester.tap(find.widgetWithText(TextButton, 'Добавить'));
      await tester.pumpAndSettle();

      expect(store.trainingDays.length, 2);
      final copy = store.trainingDays.firstWhere((d) => d.id != original.id);
      final after = byPosition(copy);
      expect(
        after.map((e) => e.exerciseId).toList(),
        [ex[0], ex[1], ex[2]],
      );
      expect(after.map((e) => e.position).toList(), [1, 2, 3]);
      expect(copy.comment, 'импорт');
    });
  });

  // ==================== Phase 5: canMutate / safeStoreCall ====================

  /// Гасит активный SnackBar: иначе на teardown останется pending Timer
  /// и `flutter_test` упадёт с «A Timer is still pending».
  Future<void> drainSnackBars(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 600));
      if (find.byType(SnackBar).evaluate().isEmpty) break;
    }
    expect(find.byType(SnackBar), findsNothing);
  }

  String snackBarText(WidgetTester tester) {
    final text = tester.widget<Text>(
      find.descendant(of: find.byType(SnackBar), matching: find.byType(Text)),
    );
    return text.data ?? '';
  }

  /// Повреждённый `profiles.json` → `canMutate == false`.
  ///
  /// `app_state.json` фиксирует `currentProfileId: 1`: при карантине
  /// profiles профиль не создаётся, и без явного id seeded-день
  /// отфильтровался бы как чужой (`profileId != 0`).
  /// Внутри `testWidgets` реальный файловый I/O выполняется только через
  /// `tester.runAsync`: в fake-async `createForTesting()` не завершится
  /// никогда (тест зависнет до таймаута).
  Future<void> useQuarantinedProfilesStore(
    WidgetTester tester, {
    String? trainingDayJson,
  }) async {
    await tester.runAsync(() async {
      await File('${tempDir.path}/app_state.json').writeAsString(
        '[{"id":0,"currentProfileId":1,"schemaVersion":1}]',
      );
      if (trainingDayJson != null) {
        await File('${tempDir.path}/trainingday.json')
            .writeAsString(trainingDayJson);
      }
      await File('${tempDir.path}/profiles.json').writeAsString('not json');
      store = await AppDataStore.createForTesting();
    });
  }

  String seededDayJson() => '[{"id":1,"profileId":1,"name":"TestDay",'
      '"exercises":[{"id":0,"exerciseId":1,"sets":3,"reps":10,'
      '"weight":50.0,"position":1}],"categoryId":0,"comment":""}]';

  testWidgets('при карантине profiles кнопка «Добавить день» disabled',
      (tester) async {
    await useQuarantinedProfilesStore(tester);
    expect(store.canMutate, isFalse, reason: 'sanity: карантин profiles');

    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();

    final button = tester.widget<GlassButton>(
      find.widgetWithText(GlassButton, 'Добавить день'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets(
      'ошибка store при правке упражнений показывает SnackBar, '
      'а не теряется', (tester) async {
    // Карантин profiles → updateTrainingDay бросает
    // RepositoryQuarantinedException. Без safeStoreCall это была бы
    // необработанная async-ошибка, а данные дня — потенциально
    // «тихо» не обновлены.
    await useQuarantinedProfilesStore(
      tester,
      trainingDayJson: seededDayJson(),
    );
    expect(store.canMutate, isFalse, reason: 'sanity: карантин profiles');

    await openDay(tester);
    expect(store.trainingDays.single.exercises.length, 1,
        reason: 'sanity: seeded-день виден');

    // Корзина внутри ListTile упражнения (без опоры на порядок иконок).
    final firstName = store.exercises[0].name;
    final deleteIconInTile = find.descendant(
      of: find.ancestor(
        of: find.text(firstName),
        matching: find.byType(ListTile),
      ),
      matching: find.byIcon(Icons.delete),
    );
    await tester.tap(deleteIconInTile);
    await tester.pumpAndSettle();

    expect(find.byType(SnackBar), findsOneWidget,
        reason: 'safeStoreCall показывает SnackBar');
    expect(snackBarText(tester), contains('profiles.json'));

    // Ошибка не привела к «тихому» изменению в store.
    expect(store.trainingDays.single.exercises.length, 1);

    await drainSnackBars(tester);
  });
}
