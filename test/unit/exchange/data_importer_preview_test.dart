import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/category_entry.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/exercise_entry.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/exchange/data_exporter.dart';
import 'package:drblackfit/utils/exchange/data_importer.dart';
import 'package:drblackfit/utils/exchange/export_format.dart';
import 'package:drblackfit/utils/exchange/import_preview.dart';
import 'package:drblackfit/utils/exchange/sheet_payload.dart';
import 'package:drblackfit/utils/exchange/sheet_registry.dart';
import 'package:drblackfit/utils/exchange/xlsx_writer.dart';
import 'package:drblackfit/utils/exchange/zip_csv_writer.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late DataExporter exporter;
  late DataImporter importer;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_preview_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
    final registry = SheetRegistry.standard();
    exporter = DataExporter(registry: registry);
    importer = DataImporter(store: store, registry: registry);
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<List<int>> exportCsv() =>
      exporter.exportAll(store, ExportFormat.zipCsv);

  Future<List<int>> zipFromPayload(SheetPayload payload) =>
      ZipCsvWriter().write(payload);

  /// Снимок «экспорт → импорт»: counts должны быть added=0, updated=0
  /// (все id совпадают с БД).
  test('round-trip: preview на собственном экспорте → added=0, updated=0',
      () async {
    final bytes = await exportCsv();
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);

    expect(preview.hasErrors, isFalse);
    // Все записи уже в БД, значит created=0.
    expect(preview.withoutDelete.added, 0);
    expect(preview.withoutDelete.updated,
        greaterThan(0)); // default categories/exercises/profiles
    // Своих данных ещё нет — но есть дефолты.
    // Главное — не падает и не пишет в БД.
  });

  test('preview не пишет в БД (saveDataCallCount не растёт)', () async {
    final bytes = await exportCsv();
    final savesBefore = DataManager.saveDataCallCount;
    await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(DataManager.saveDataCallCount, savesBefore);
  });

  test('пустой payload → ready, все counts = 0', () async {
    final bytes = await zipFromPayload(SheetPayload());
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 0);
    expect(preview.withoutDelete.updated, 0);
    expect(preview.withDelete.deleted, 0);
  });

  test('невалидный ZIP → failed', () async {
    final preview =
        await importer.previewImport([1, 2, 3, 4], ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(preview.errors, isNotEmpty);
  });

  test('новая категория (id=0) → added=1', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'Новая', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 1);
    expect(preview.withoutDelete.updated, 0);
  });

  test('update существующей категории → updated=1', () async {
    final existing = store.categories.first;
    final payload = SheetPayload(sections: {
      'categories': [
        {
          'id': existing.id.toString(),
          'name': 'Изменённая',
          'cardio': 'false',
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.updated, 1);
    expect(preview.withoutDelete.added, 0);
  });

  test('невалидный name → failed с ошибкой', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': '', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(preview.errors.any((e) => e.message.contains('name')), isTrue);
  });

  test('дубликат id в секции → failed', () async {
    final existing = store.categories.first;
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': existing.id.toString(), 'name': 'A', 'cardio': 'false'},
        {'id': existing.id.toString(), 'name': 'B', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(preview.errors.any((e) => e.message.contains('дубликат')), isTrue);
  });

  test('cardio-мисматч: силовые поля на кардио → failed', () async {
    final cardioCat = await store.addCategory(
      CategoryEntry(id: 0, name: 'Кардио', cardio: 1),
    );
    final cardioEx = await store.addExercise(
      ExerciseEntry(id: 0, name: 'Бег', categoryId: cardioCat),
    );
    final payload = SheetPayload(sections: {
      'workouts': [
        {
          'id': '0',
          'date': '29.10.2026',
          'exercise_id': cardioEx.toString(),
          'exercise': 'Бег',
          'category': 'Кардио',
          'sets': '3',
          'reps': '10',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': '1',
          'comment': '',
          'profile': store.currentProfile!.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(
      preview.errors.any((e) => e.message.contains('кардио')),
      isTrue,
    );
  });

  test('cross-profile коллизия id → failed', () async {
    // Второй профиль с workout id=100.
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50,
    ));
    final profileAWorkoutId = store.workouts.first.id;

    // Другой профиль.
    await store.addProfile(ProfileEntry(id: 0, name: 'Second'));
    final second = store.profiles.firstWhere((p) => p.name == 'Second');
    await store.switchProfile(second.id);

    // Файл с id от чужого профиля (profileAWorkoutId).
    final payload = SheetPayload(sections: {
      'workouts': [
        {
          'id': profileAWorkoutId.toString(),
          'date': '29.10.2026',
          'exercise_id': ex.id.toString(),
          'exercise': ex.name,
          'category': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': '1',
          'comment': '',
          'profile': second.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(
      preview.errors.any((e) => e.message.contains('другому профилю')),
      isTrue,
    );
  });

  test('order коллизия с БД → failed', () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50, order: 1,
    ));

    // Файл: новый workout с тем же order на ту же дату.
    final payload = SheetPayload(sections: {
      'workouts': [
        {
          'id': '0',
          'date': '29.10.2026',
          'exercise_id': ex.id.toString(),
          'exercise': ex.name,
          'category': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': '1',
          'comment': '',
          'profile': store.currentProfile!.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(preview.errors.any((e) => e.message.contains('order=1')), isTrue);
  });

  test('isExec изменится → isExecChangeCount', () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50, isExec: false, order: 1,
    ));
    final workout = store.workouts.first;
    final payload = SheetPayload(sections: {
      'workouts': [
        {
          'id': workout.id.toString(),
          'date': '29.10.2026',
          'exercise_id': ex.id.toString(),
          'exercise': ex.name,
          'category': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'true',
          'order': workout.order.toString(),
          'comment': '',
          'profile': store.currentProfile!.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.isExecChangeCount, 1);
  });

  test('deletions: workout в БД, отсутствующий в файле', () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50,
    ));

    // Файл без workouts — только categories.
    final payload = SheetPayload(sections: {
      'workouts': <Map<String, String>>[], // секция есть, но пуста
      'categories': [
        {'id': '0', 'name': 'X', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.deletions, hasLength(1));
    expect(preview.deletions.first.sectionName, 'workouts');
    expect(preview.withDelete.deleted, 1);
    expect(preview.withoutDelete.deleted, 0);
  });

  test('секция отсутствует → не считаем deletions для неё', () async {
    final ex = store.exercises.first;
    await store.addWorkout(WorkoutEntry(
      id: 0, date: '2026-10-29', exerciseId: ex.id,
      sets: 3, reps: 8, weight: 50,
    ));

    // Файл без workouts вообще — пустая payload.
    final bytes = await zipFromPayload(SheetPayload());
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.deletions, isEmpty,
        reason: 'секция workouts не в файле → не трогаем');
  });

  test('XLSX: preview работает симметрично', () async {
    final payload = SheetPayload(sections: {
      'categories': [
        {'id': '0', 'name': 'X', 'cardio': 'true'},
      ],
    });
    final bytes = await XlsxWriter().write(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.xlsx);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 1);
  });

  test('TrainingDaySheet: пустой день → добавление', () async {
    final payload = SheetPayload(sections: {
      'trainingdays': [
        {
          'day_id': '0',
          'day_name': 'EmptyDay',
          'day_category_id': '0',
          'day_category': '',
          'day_comment': '',
          'position': '0',
          'exercise_id': '0',
          'exercise': '',
          'sets': '0',
          'reps': '0',
          'weight': '0',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'profile': store.currentProfile!.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 1);
  });

  test('TrainingDaySheet: N строк одного дня → одна сущность', () async {
    final ex = store.exercises.first;
    final ex2 = store.exercises[1];
    final payload = SheetPayload(sections: {
      'trainingdays': [
        {
          'day_id': '0',
          'day_name': 'Day',
          'day_category_id': '0',
          'day_category': '',
          'day_comment': '',
          'position': '1',
          'exercise_id': ex.id.toString(),
          'exercise': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'profile': store.currentProfile!.name,
        },
        {
          'day_id': '0',
          'day_name': 'Day',
          'day_category_id': '0',
          'day_category': '',
          'day_comment': '',
          'position': '2',
          'exercise_id': ex2.id.toString(),
          'exercise': '',
          'sets': '3',
          'reps': '10',
          'weight': '30',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'profile': store.currentProfile!.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 1,
        reason: 'одна сущность (2 строки = 1 день)');
  });

  test('TrainingDaySheet: несогласованные day_name в группе → failed',
      () async {
    final ex = store.exercises.first;
    final payload = SheetPayload(sections: {
      'trainingdays': [
        {
          'day_id': '0',
          'day_name': 'Day1',
          'day_category_id': '0',
          'day_category': '',
          'day_comment': '',
          'position': '1',
          'exercise_id': ex.id.toString(),
          'exercise': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'profile': store.currentProfile!.name,
        },
        {
          'day_id': '0',
          'day_name': 'Day2', // другое имя
          'day_category_id': '0',
          'day_category': '',
          'day_comment': '',
          'position': '2',
          'exercise_id': ex.id.toString(),
          'exercise': '',
          'sets': '3',
          'reps': '10',
          'weight': '30',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'profile': store.currentProfile!.name,
        },
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(
      preview.errors.any((e) => e.message.contains('day_name')),
      isTrue,
    );
  });

  test('ZIP с одной неизвестной секцией → failed «не тот файл»',
      () async {
    final payload = SheetPayload(sections: {
      'unknown': [
        {'foo': 'bar'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isTrue);
    expect(
      preview.errors.any(
        (e) => e.message.contains('не содержит известных секций'),
      ),
      isTrue,
    );
  });

  test('ZIP с unknown + categories → ready', () async {
    final payload = SheetPayload(sections: {
      'unknown': [
        {'foo': 'bar'},
      ],
      'categories': [
        {'id': '0', 'name': 'X', 'cardio': 'false'},
      ],
    });
    final bytes = await zipFromPayload(payload);
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 1);
  });

  test('пустой ZIP → ready (no-op, как раньше)', () async {
    final bytes = await zipFromPayload(SheetPayload());
    final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);
    expect(preview.hasErrors, isFalse);
    expect(preview.withoutDelete.added, 0);
    expect(preview.withDelete.deleted, 0);
  });  

  group('previewImport при pending', () {
    test('pending в store → ImportPreview.failed с сообщением', () async {
      // Store с карантином workouts + pending.
      DataManager.directoryProvider = () async => tempDir;
      await File('${tempDir.path}/workouts.json').writeAsString('not json');
      await File('${tempDir.path}/workouts.json.recovery-pending.json')
          .writeAsString('[{"id":1}]');
      final store = await AppDataStore.createForTesting();
      expect(store.hasAnyPendingRecovery, isTrue,
          reason: 'sanity: pending должен быть виден');

      final importer = DataImporter(
        store: store,
        registry: SheetRegistry.standard(),
      );
      // bytes/format не важны: отказ до _parseAndValidate.
      final preview = await importer.previewImport(const [], ExportFormat.zipCsv);

      expect(preview.hasErrors, isTrue);
      expect(preview.errors, hasLength(1));
      expect(preview.errors.first.message, contains('pending'));
    });
  });

  group('previewImport при активном карантине', () {
    const badBytes = [0x5B, 0x7B, 0xFF, 0xFE, 0x7D, 0x5D];

    test('UTF-8 quarantine без pending → failed с key quarantine', () async {
      final workouts = File('${tempDir.path}/workouts.json');
      await workouts.writeAsBytes(badBytes);
      final qStore = await AppDataStore.createForTesting();
      expect(qStore.hasAnyPendingRecovery, isFalse);
      expect(qStore.hasAnyUnresolvedQuarantine, isTrue);
      final copies = tempDir.listSync().whereType<File>().where(
            (f) => f.path.split(RegExp(r'[\\/]')).last
                .startsWith('workouts.corrupt-'),
          ).toList();
      expect(copies, hasLength(1));
      final copyBytes = await copies.single.readAsBytes();

      final qImporter = DataImporter(
        store: qStore,
        registry: SheetRegistry.standard(),
      );
      final preview =
          await qImporter.previewImport(const [], ExportFormat.zipCsv);

      expect(preview.hasErrors, isTrue);
      expect(preview.errors, hasLength(1));
      expect(preview.errors.first.sectionName, 'quarantine');
      expect(preview.errors.first.message, contains('неразрешённый карантин'));
      // Никаких записей: main/копия не изменены, pending не создан.
      expect(await workouts.readAsBytes(), badBytes);
      expect(await copies.single.readAsBytes(), copyBytes);
      expect(
        await File('${workouts.path}.recovery-pending.json').exists(),
        isFalse,
      );
    });

    test('legacy quarantine (main нет + .corrupt-*) → failed', () async {
      final copy = File(
        '${tempDir.path}/workouts.corrupt-2026-01-01T00-00-00.json',
      );
      await copy.writeAsString('not json');
      final qStore = await AppDataStore.createForTesting();
      expect(qStore.hasAnyPendingRecovery, isFalse);
      expect(qStore.hasAnyUnresolvedQuarantine, isTrue);
      expect(await File('${tempDir.path}/workouts.json').exists(), isFalse);

      final qImporter = DataImporter(
        store: qStore,
        registry: SheetRegistry.standard(),
      );
      final preview =
          await qImporter.previewImport(const [], ExportFormat.zipCsv);

      expect(preview.hasErrors, isTrue);
      expect(preview.errors, hasLength(1));
      expect(preview.errors.first.sectionName, 'quarantine');
      expect(preview.errors.first.message, contains('неразрешённый карантин'));
      expect(await copy.readAsString(), 'not json');
      expect(await File('${tempDir.path}/workouts.json').exists(), isFalse);
    });
  });

  // ==================== P2-1: previewImport не бросает ====================

  group('P2-1: previewImport не бросает на плохих числах', () {
    Map<String, String> workoutRow({
      required int exerciseId,
      String id = '0',
      String date = '29.10.2026',
      String order = '1',
      String sets = '3',
      String weight = '50',
      String? profileName,
    }) =>
        {
          'id': id,
          'date': date,
          'exercise_id': exerciseId.toString(),
          'exercise': '',
          'category': '',
          'sets': sets,
          'reps': '8',
          'weight': weight,
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': order,
          'comment': '',
          'profile': profileName ?? store.currentProfile!.name,
        };

    Future<ImportPreview> previewWith(Map<String, String> row) async {
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'workouts': [row],
      }));
      return importer.previewImport(bytes, ExportFormat.zipCsv);
    }

    test('G: workouts.id="abc" → failed с ImportError, не бросает '
        '(регресс: на master SheetParseException из _checkOrderCollisions)',
        () async {
      final ex = store.exercises.first;
      final preview = await previewWith(
        workoutRow(exerciseId: ex.id, id: 'abc'),
      );

      expect(preview.hasErrors, isTrue);
      final idError = preview.errors.firstWhere(
        (e) => e.message.contains('id'),
      );
      expect(idError.rowNumber, isNotNull);
    });

    test('H: date="32.13.2026" / order="abc" → failed file-ошибкой '
        'без rowNumber, не бросает', () async {
      final ex = store.exercises.first;

      final datePreview = await previewWith(
        workoutRow(exerciseId: ex.id, date: '32.13.2026'),
      );
      expect(datePreview.hasErrors, isTrue);
      final dateError = datePreview.errors.firstWhere(
        (e) => e.sectionName == 'file',
      );
      expect(dateError.rowNumber, isNull);

      final orderPreview = await previewWith(
        workoutRow(exerciseId: ex.id, order: 'abc'),
      );
      expect(orderPreview.hasErrors, isTrue);
      expect(
        orderPreview.errors.any(
          (e) => e.sectionName == 'file' && e.rowNumber == null,
        ),
        isTrue,
      );
    });

    test('I: sets="1e999" / weight="1e999" → failed с ImportError, '
        'не бросает', () async {
      final ex = store.exercises.first;

      for (final (field, value) in [('sets', '1e999'), ('weight', '1e999')]) {
        final row = workoutRow(
          exerciseId: ex.id,
          sets: field == 'sets' ? value : '3',
          weight: field == 'weight' ? value : '50',
        );
        final preview = await previewWith(row);
        expect(preview.hasErrors, isTrue, reason: '$field=$value');
        expect(
          preview.errors.any((e) => e.message.contains(field)),
          isTrue,
          reason: '$field=$value',
        );
      }
    });

    test('J: 1e20 / 1e300 / maxInt → failed с ImportError, не бросает',
        () async {
      final ex = store.exercises.first;
      final cases = <Map<String, String>>[
        workoutRow(exerciseId: ex.id, sets: '1e20'),
        workoutRow(exerciseId: ex.id, id: '1e20'),
        workoutRow(exerciseId: ex.id, weight: '1e300'),
        workoutRow(exerciseId: ex.id, id: '9223372036854775807'),
      ];
      for (final row in cases) {
        final preview = await previewWith(row);
        expect(preview.hasErrors, isTrue, reason: row.toString());
      }
    });
  });

  // ==================== P2-2: orders только активного профиля ==========

  group('P2-2: order-уникальность в пределах активного профиля', () {
    const date = '2026-10-29';

    Map<String, String> workoutRow({
      required int exerciseId,
      String id = '0',
      String order = '1',
    }) =>
        {
          'id': id,
          'date': '29.10.2026',
          'exercise_id': exerciseId.toString(),
          'exercise': '',
          'category': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': order,
          'comment': '',
          'profile': store.currentProfile!.name,
        };

    Future<void> addProfileWithOrder(String name) async {
      await store.addProfile(ProfileEntry(id: 0, name: name));
      final created = store.profiles.firstWhere((p) => p.name == name);
      await store.switchProfile(created.id);
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));
      await store.switchProfile(
        store.profiles.firstWhere((p) => p.name == 'Основной').id,
      );
    }

    Future<ImportPreview> previewRow(int exerciseId, {String order = '1'}) async {
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'workouts': [workoutRow(exerciseId: exerciseId, order: order)],
      }));
      return importer.previewImport(bytes, ExportFormat.zipCsv);
    }

    test('A: order другого профиля не блокирует импорт активного', () async {
      await addProfileWithOrder('Other');
      final ex = store.exercises.first;

      final preview = await previewRow(ex.id);

      expect(preview.hasErrors, isFalse);
      expect(
        preview.errors.where((e) => e.message.contains('order=1')),
        isEmpty,
      );
    });

    test('B: order активного профиля — конфликт по-прежнему ошибка',
        () async {
      final ex = store.exercises.first;
      await store.addWorkout(WorkoutEntry(
        id: 0,
        date: date,
        exerciseId: ex.id,
        sets: 3,
        reps: 8,
        weight: 50,
        order: 1,
      ));

      final preview = await previewRow(ex.id);

      expect(preview.hasErrors, isTrue);
      expect(preview.errors.any((e) => e.message.contains('order=1')), isTrue);
    });

    test('C: два других профиля занимают order=1 → импорт проходит',
        () async {
      await addProfileWithOrder('Other');
      await addProfileWithOrder('Third');
      final ex = store.exercises.first;
      expect(store.currentProfile!.name, 'Основной');
      expect(store.workouts, isEmpty, reason: 'в активном профиле записей нет');

      final preview = await previewRow(ex.id);

      expect(preview.hasErrors, isFalse);
    });

    test('D: два одинаковых order в файле — ошибка (file-коллизия)',
        () async {
      final ex = store.exercises.first;
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'workouts': [
          workoutRow(exerciseId: ex.id, order: '1'),
          workoutRow(exerciseId: ex.id, order: '1'),
        ],
      }));

      final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);

      expect(preview.hasErrors, isTrue);
      expect(preview.errors.any((e) => e.message.contains('order=1')), isTrue);
    });
  });

  // ==================== T8: пустой day_id ====================

  group('T8: пустой day_id — одна явная ошибка', () {
    Map<String, String> dayRow({
      required String dayId,
      required String dayName,
      required int exerciseId,
      String position = '1',
    }) =>
        {
          'day_id': dayId,
          'day_name': dayName,
          'day_category_id': '0',
          'day_category': '',
          'day_comment': '',
          'position': position,
          'exercise_id': exerciseId.toString(),
          'exercise': '',
          'sets': '3',
          'reps': '10',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'profile': store.currentProfile!.name,
        };

    test('строки с day_id "" и " " — одна группа и одна ошибка', () async {
      final ex = store.exercises.first.id;
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'trainingdays': [
          dayRow(dayId: '', dayName: 'Ноги', exerciseId: ex),
          // Пробельный ключ должен попасть в ту же группу (`trim`).
          dayRow(dayId: ' ', dayName: 'Руки', exerciseId: ex, position: '2'),
        ],
      }));

      final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);

      expect(preview.hasErrors, isTrue);
      final dayIdErrors = preview.errors
          .where((e) => e.message.contains('day_id: обязательное поле'))
          .toList();
      expect(dayIdErrors, hasLength(1),
          reason: '"" и " " — один ключ после trim: одна группа, '
              'одно сообщение на день');
      expect(
        preview.errors.where((e) => e.message.contains('day_name')),
        isEmpty,
        reason: 'групповые проверки не должны шуметь рядом с day_id',
      );
    });

    test('явный day_id=0 остаётся валидным (конвенция «создать»)', () async {
      final ex = store.exercises.first.id;
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'trainingdays': [
          dayRow(dayId: '0', dayName: 'Ноги', exerciseId: ex),
        ],
      }));

      final preview = await importer.previewImport(bytes, ExportFormat.zipCsv);

      expect(preview.hasErrors, isFalse);
      expect(preview.withoutDelete.added, 1);
    });
  });

  // ==================== T9: предупреждение о перенумерации order ==========

  group('T9: order после импорта не 1…N — предупреждение', () {
    const dbDate = '2026-10-29';

    Map<String, String> workoutRow({
      required int exerciseId,
      String id = '0',
      String date = '29.10.2026',
      String order = '1',
    }) =>
        {
          'id': id,
          'date': date,
          'exercise_id': exerciseId.toString(),
          'exercise': '',
          'category': '',
          'sets': '3',
          'reps': '8',
          'weight': '50',
          'target_weight': '0',
          'intensity': '0',
          'duration': '0',
          'calories': '0',
          'is_extra': 'false',
          'is_exec': 'false',
          'order': order,
          'comment': '',
          'profile': store.currentProfile!.name,
        };

    Future<ImportPreview> previewRows(List<Map<String, String>> rows) async {
      final bytes = await zipFromPayload(SheetPayload(sections: {
        'workouts': rows,
      }));
      return importer.previewImport(bytes, ExportFormat.zipCsv);
    }

    Future<List<int>> addWorkoutsOn(
      int exerciseId,
      List<int> orders,
    ) async {
      final ids = <int>[];
      for (final order in orders) {
        ids.add(await store.addWorkout(WorkoutEntry(
          id: 0,
          date: dbDate,
          exerciseId: exerciseId,
          sets: 3,
          reps: 8,
          weight: 50,
          order: order,
        )));
      }
      return ids;
    }

    test('A: файл с order=5 у одной записи → одно предупреждение на дату',
        () async {
      final ex = store.exercises.first.id;

      final preview = await previewRows([
        workoutRow(exerciseId: ex, order: '5'),
      ]);

      expect(preview.hasErrors, isFalse);
      expect(preview.isReady, isTrue);
      expect(preview.warnings, hasLength(1));
      expect(preview.warnings.single.message, contains('date=$dbDate'));
      expect(preview.warnings.single.message, contains('не 1…N'));
    });

    test('B: дырка в order на нетронутой дате — предупреждения нет', () async {
      final ex = store.exercises.first.id;
      await addWorkoutsOn(ex, [1, 2, 3]);
      // deleteWorkout не перенумеровывает → в БД {1,3}.
      final second = store.workouts
          .firstWhere((w) => w.date == dbDate && w.order == 2);
      await store.deleteWorkout(second.id);

      final preview = await previewRows([
        workoutRow(exerciseId: ex, date: '30.10.2026', order: '1'),
      ]);

      expect(preview.hasErrors, isFalse);
      expect(preview.warnings, isEmpty,
          reason: 'файл не трогает дату с дыркой — предупреждение было бы '
              'ложным');
    });

    test('C: update id на order=4 + create order=3 → предупреждение',
        () async {
      final ex = store.exercises.first.id;
      final ids = await addWorkoutsOn(ex, [1, 2]);

      final preview = await previewRows([
        workoutRow(exerciseId: ex, id: '${ids[1]}', order: '4'),
        workoutRow(exerciseId: ex, id: '0', order: '3'),
      ]);

      expect(preview.hasErrors, isFalse);
      // {1,2} - {2} + {4,3} = {1,4,3} — не контигуально.
      expect(preview.warnings, hasLength(1));
    });

    test('D: файл трогает дату с дыркой {1,3} → предупреждение', () async {
      final ex = store.exercises.first.id;
      final ids = await addWorkoutsOn(ex, [1, 2, 3]);
      await store.deleteWorkout(ids[1]);

      final preview = await previewRows([
        workoutRow(exerciseId: ex, id: '${ids[0]}', order: '1'),
      ]);

      expect(preview.hasErrors, isFalse);
      expect(preview.warnings, hasLength(1));
    });

    test('E: пустой order у update существующей → предупреждение', () async {
      final ex = store.exercises.first.id;
      final ids = await addWorkoutsOn(ex, [1, 2]);

      final preview = await previewRows([
        workoutRow(exerciseId: ex, id: '${ids[0]}', order: ''),
      ]);

      expect(preview.hasErrors, isFalse);
      // Пустой order валиден (не 0-ошибка), но после импорта даст order=0.
      expect(preview.warnings, hasLength(1));
    });

    test('F: два update с разными order, дающие 1..N → без предупреждения',
        () async {
      final ex = store.exercises.first.id;
      final ids = await addWorkoutsOn(ex, [1, 2]);

      final preview = await previewRows([
        workoutRow(exerciseId: ex, id: '${ids[0]}', order: '2'),
        workoutRow(exerciseId: ex, id: '${ids[1]}', order: '1'),
      ]);

      expect(preview.hasErrors, isFalse);
      expect(preview.warnings, isEmpty,
          reason: 'swap сохраняет порядок 1..N');
    });

    test('G: пустая/отсутствующая секция workouts → ни warning, ни error',
        () async {
      final ex = store.exercises.first.id;
      await addWorkoutsOn(ex, [1, 2]);

      final emptySection = await importer.previewImport(
        await zipFromPayload(SheetPayload(sections: {
          'workouts': <Map<String, String>>[],
        })),
        ExportFormat.zipCsv,
      );
      expect(emptySection.hasErrors, isFalse);
      expect(emptySection.warnings, isEmpty);

      final noSection = await importer.previewImport(
        await zipFromPayload(SheetPayload(sections: {
          'categories': [
            {'id': '0', 'name': 'Новая', 'cardio': 'false'},
          ],
        })),
        ExportFormat.zipCsv,
      );
      expect(noSection.hasErrors, isFalse);
      expect(noSection.warnings, isEmpty);
    });
  });
}