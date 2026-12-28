import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

// ignore: depend_on_referenced_packages
import 'package:cross_file/cross_file.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:drblackfit/constants.dart';
import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/repository_exceptions.dart';
import 'package:drblackfit/data/storage_recovery_registry.dart';
import 'package:drblackfit/data/storage_write_gate.dart';
import 'package:drblackfit/data/workout_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/backup_manager.dart';

/// Конкретный PlatformFile 12.x (абстрактный base class) для теста.
final class _TestPlatformFile extends PlatformFile {
  _TestPlatformFile(this._path);

  final String _path;

  @override
  String get name => _path.split(RegExp(r'[\\/]')).last;

  @override
  Uri get uri => Uri.file(_path);

  @override
  XFile get xFile => throw UnimplementedError();

  @override
  int? lengthSync() => File(_path).lengthSync();

  @override
  Future<int> length() => File(_path).length();

  @override
  Future<Uint8List> readAsBytes() => File(_path).readAsBytes();

  @override
  Stream<Uint8List> readAsByteStream() async* {
    yield await File(_path).readAsBytes();
  }
}

WorkoutEntry _workout(int exerciseId, {String date = '2026-01-01'}) =>
    WorkoutEntry(
      id: 0,
      date: date,
      exerciseId: exerciseId,
      sets: 3,
      reps: 10,
      weight: 50,
      order: 0,
    );

void main() {
  // Live binding: restore() делает реальный I/O внутри UI-сценария, а мы
  // одновременно читаем состояние диалога/замка. FakeAsync здесь не нужен.
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late Directory backupTempDir;
  late Future<Directory> Function() originalProvider;
  late AppDataStore store;
  late String zipPath;

  setUp(() async {
    originalProvider = DataManager.directoryProvider;
    StorageRecoveryRegistry.resetForTests();
    AppDataStore.debugHook = null;
    DataManager.persistChanges = true;
    tempDir = await Directory.systemTemp.createTemp('drblackfit_rl_');
    backupTempDir = await Directory.systemTemp.createTemp('drblackfit_rlb_');
    DataManager.directoryProvider = () async => tempDir;
    BackupManager.reset();
    BackupManager.appDocDirProvider = () async => tempDir;
    BackupManager.tempDirProvider = () async => backupTempDir;
    BackupManager.shareProvider = (_) async =>
        throw StateError('share must not be called');
    BackupManager.pickFileProvider = () async => _TestPlatformFile(zipPath);
    store = await AppDataStore.createForTesting();
    await store.addWorkout(_workout(store.exercises.first.id));
    final bytes = await BackupManager.buildZipBytesForTesting(tempDir);
    zipPath = '${tempDir.path}/restore.zip';
    await File(zipPath).writeAsBytes(bytes!, flush: true);
  });

  tearDown(() async {
    BackupManager.reset();
    AppDataStore.debugHook = null;
    StorageRecoveryRegistry.resetForTests();
    DataManager.directoryProvider = originalProvider;
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
    if (await backupTempDir.exists()) {
      await backupTempDir.delete(recursive: true);
    }
  });

  Future<BuildContext> pumpHost(WidgetTester tester) async {
    late BuildContext captured;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              captured = context;
              return const SizedBox();
            },
          ),
        ),
      ),
    );
    return captured;
  }

  testWidgets('во время confirm gate свободен; мутация не блокируется; '
      'после confirm lease занят; show* только после isBusy==false',
      (tester) async {
    final context = await pumpHost(tester);
    final extractStarted = Completer<void>();
    final releaseExtract = Completer<bool>();
    BackupManager.extractZipToDocsProvider = (zip, dir) async {
      if (!extractStarted.isCompleted) extractStarted.complete();
      return releaseExtract.future;
    };

    final restoreFuture = BackupManager.restore(store: store, context: context);
    await tester.pumpAndSettle();
    expect(find.text('Восстановить из копии?'), findsOneWidget);
    expect(StorageWriteGate.shared.isBusy, isFalse,
        reason: 'во время диалога подтверждения lease не взят');

    // Мутация во время открытого диалога не блокируется (gate свободен).
    await store.addWorkout(_workout(store.exercises.first.id));
    expect(store.workouts, hasLength(2));

    await tester.tap(find.text('Восстановить'));
    await tester.pump();
    await extractStarted.future;
    expect(StorageWriteGate.shared.isBusy, isTrue,
        reason: 'после confirm операция держит lease');
    await tester.pump();
    expect(find.textContaining('Восстановлено'), findsNothing,
        reason: 'show* не вызывается под активным lease');

    releaseExtract.complete(true);
    await restoreFuture;
    expect(StorageWriteGate.shared.isBusy, isFalse);
    await tester.pumpAndSettle();
    // Восстановленный ZIP содержит состояние до мутации (1 запись).
    expect(find.textContaining('Восстановлено'), findsOneWidget);
  });

  testWidgets('отказ в confirm не берёт lease и не меняет данные',
      (tester) async {
    final context = await pumpHost(tester);
    final restoreFuture = BackupManager.restore(store: store, context: context);
    await tester.pumpAndSettle();
    expect(find.text('Восстановить из копии?'), findsOneWidget);
    expect(StorageWriteGate.shared.isBusy, isFalse);
    await tester.tap(find.text('Отмена'));
    await tester.pumpAndSettle();
    await restoreFuture;
    expect(StorageWriteGate.shared.isBusy, isFalse);
    expect(store.workouts, hasLength(1));
    expect(find.textContaining('Восстановлено'), findsNothing);
  });

  testWidgets('pending, появившийся во время диалога, перечитывается '
      'под lease → pendingRecoveryExists', (tester) async {
    // Карантинированный workouts: мутация уходит в pending.
    await File('${tempDir.path}/$kWorkoutsFileName')
        .writeAsString('not json', flush: true);
    store = await AppDataStore.createForTesting();
    expect(store.hasAnyPendingRecovery, isFalse);

    final context = await pumpHost(tester);
    final restoreFuture = BackupManager.restore(store: store, context: context);
    await tester.pumpAndSettle();
    expect(find.text('Восстановить из копии?'), findsOneWidget);

    try {
      await store.addWorkout(_workout(store.exercises.first.id));
    } on PendingWriteExceptionBase {
      // запись ушла в pending — ожидаемо
    }
    expect(store.hasAnyPendingRecovery, isTrue);

    await tester.tap(find.text('Восстановить'));
    await tester.pumpAndSettle();
    await restoreFuture;
    await tester.pumpAndSettle();

    expect(StorageWriteGate.shared.isBusy, isFalse);
    expect(find.textContaining('несохранённые изменения'), findsOneWidget);
    expect(find.textContaining('Восстановлено'), findsNothing);
    expect(
      tempDir.listSync().where(
            (e) => e.path.split(RegExp(r'[\\/]')).last
                .startsWith('backup_pre_restore_'),
          ),
      isEmpty,
      reason: 'pendingRecoveryExists возвращается до auto-backup',
    );
  });

  testWidgets('ошибка restore освобождает lease и показывает сообщение '
      'после освобождения', (tester) async {
    final badZip = File('${tempDir.path}/bad.zip');
    await badZip.writeAsString('not a zip');
    zipPath = badZip.path;
    final context = await pumpHost(tester);
    final restoreFuture = BackupManager.restore(store: store, context: context);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Восстановить'));
    await tester.pumpAndSettle();
    await restoreFuture;
    await tester.pumpAndSettle();
    expect(StorageWriteGate.shared.isBusy, isFalse);
    expect(find.textContaining('не является резервной копией'), findsOneWidget);
    expect(store.workouts, hasLength(1));
  });

  testWidgets('успех: gate свободен после, reload выполнен', (tester) async {
    final context = await pumpHost(tester);
    final restoreFuture = BackupManager.restore(store: store, context: context);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Восстановить'));
    await tester.pumpAndSettle();
    await restoreFuture;
    await tester.pumpAndSettle();
    expect(StorageWriteGate.shared.isBusy, isFalse);
    expect(find.textContaining('Восстановлено'), findsOneWidget);
    expect(store.workouts, hasLength(1));
  });
}
