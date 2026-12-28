import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'base_entry.dart';

import 'package:flutter/foundation.dart';

import 'entity_repository.dart';
import 'leased_entity_repository.dart';
import 'repository_exceptions.dart';
import 'storage_recovery_registry.dart';
import 'storage_write_gate.dart';
import '../constants.dart';
import '../utils/timestamp.dart';
import '../utils/corruption_recovery.dart';

/// Один файл карантина, найденный рядом с основным файлом.
///
/// `baseName` — имя сущности без `.json` (`workouts`). Для карантина
/// самого pending-файла (`<base>.recovery-pending.corrupt-*.json`)
/// `baseName == '<base>.recovery-pending'`, `isPendingCorrupt == true`.
class CorruptFile {
  final File file;
  final String baseName;
  final DateTime timestamp;
  final int sizeBytes;
  final bool isPendingCorrupt;

  const CorruptFile({
    required this.file,
    required this.baseName,
    required this.timestamp,
    required this.sizeBytes,
    required this.isPendingCorrupt,
  });
}

/// Результат `DataManager.applyRecovery`.
///
/// `applied` — сколько recovered-записей получило слот в файле (как есть
/// или клоном с новым id). Существующие записи не считаются, поэтому
/// `applied == recovered.length` всегда: каждая recovered-запись либо
/// добавляется со своим id, либо клонируется под свободный.
/// `droppedConflicts` — сколько recovered-записей получили новые id
/// из-за конфликта по `id` (для листовых таблиц). `preRecoveryBackupPath`
/// — путь к `pre-recovery-<ts>[_N].json`, созданному до merge (для
/// ручного отката).
class RecoveryApplyResult {
  final bool success;
  final int applied;
  final int droppedConflicts;
  final String? preRecoveryBackupPath;
  final String? error;

  const RecoveryApplyResult._({
    required this.success,
    this.applied = 0,
    this.droppedConflicts = 0,
    this.preRecoveryBackupPath,
    this.error,
  });

  factory RecoveryApplyResult.success({
    required int applied,
    int droppedConflicts = 0,
    required String? preRecoveryBackupPath,
  }) => RecoveryApplyResult._(
    success: true,
    applied: applied,
    droppedConflicts: droppedConflicts,
    preRecoveryBackupPath: preRecoveryBackupPath,
  );

  factory RecoveryApplyResult.failure(String error) =>
      RecoveryApplyResult._(success: false, error: error);
}

class DataManager<T extends BaseEntry>
    implements EntityRepository<T>, LeasedEntityRepository<T> {
  final String fileName;
  final T Function(Map<String, dynamic>) _fromMap;

  /// Reference-таблица: id используется как FK из других файлов
  /// (profiles, exercises, categories, measurement_categories,
  /// day_categories, settings). При `applyRecovery` конфликт id —
  /// отказ, переназначение id запрещено (сломает связи).
  final bool isReferenceTable;

  /// Дополнительный уникальный ключ (кроме `id`). Для `SettingsEntry`
  /// — `(s) => s.profileId`: `_settingsByProfile` keyed by profileId,
  /// дубликат по profileId → тихая потеря. `null` — только `id`.
  final Object? Function(T)? uniqueKeyOf;

  late File _file;
  List<T> _entries = [];
  @override
  List<T> getAllEntries() => List.unmodifiable(_entries);

  /// Следующий свободный id. ...
  int _nextId = 1;

  /// Флаг «файл находится в карантине»: с момента `init` до явного
  /// разрешения (`applyRecovery` / `dismissQuarantine`).
  /// Пока `true`, `_saveData` пишет в `<base>.recovery-pending.json`,
  /// а не в основной файл. Ставится в pending-ветке, в main-ветке
  /// (битый main) и в legacy-ветке (main отсутствует, но рядом есть
  /// `.corrupt-*`/pending-corrupt). Восстанавливается на каждом
  /// `init`/`reloadAll` из состояния диска, а не живёт только до конца
  /// процесса.
  bool _wasQuarantined = false;
  bool get wasQuarantined => _wasQuarantined;

  /// Флаг «основной файл повреждён или отсутствует, но есть/был его
  /// карантин». В отличие от [wasQuarantined] не ставится для битого
  /// pending при валидном main и сбрасывается при разрешении карантина.
  ///
  /// Main для невалидного UTF-8 больше не переименовывается: рядом
  /// создаётся байтовая копия `.corrupt-*` (см. `_quarantineBytes`),
  /// поэтому флаг восстанавливается на каждом старте/`reloadAll`.
  /// При валидном pending `_probeMainWhilePending` диагностирует main:
  /// битый main или отсутствующий main с corrupt-копией тоже даёт
  /// `mainQuarantined = true`.
  ///
  /// Нужен `deleteCorruptFile`: удаление последней main-копии разрешает
  /// карантин **только** когда main битый/отсутствует; для битого
  /// pending main перезаписывать нельзя.
  bool _mainQuarantined = false;
  bool get mainQuarantined => _mainQuarantined;

  /// Флаг «есть `<base>.recovery-pending.json`». Кэшируется в
  /// `_loadData` / `_saveData` / `applyRecovery` / `dismissQuarantine` /
  /// `deleteCorruptFile`, чтобы геттер не делал sync I/O. UI дёргает
  /// геттер часто.
  bool _hasPendingRecovery = false;
  bool get hasPendingRecovery => _hasPendingRecovery;

  /// `app_state.json` — спец-режим: pending для него **не** используется
  /// (это состояние, не пользовательские данные; следующая
  /// `_saveAppState` перезапишет main). `_saveData` / `_loadData`
  /// игнорируют pending для этого файла.
  bool get _isAppState => fileName == kAppStateFileName;

  /// Провайдер директории. В проде — каталог документов приложения.
  /// В тестах подменяется на временный каталог.
  @visibleForTesting
  static Future<Directory> Function() directoryProvider =
      getApplicationDocumentsDirectory;

  /// Флаг отключения записи на диск. В widget-тестах реальный I/O
  /// в FakeAsync может не завершиться; для таких тестов выставляется `false`.
  @visibleForTesting
  static bool persistChanges = true;

  /// Счётчик вызовов `_saveData`. Используется в тестах, чтобы
  /// проверить, что batch-операции пишут файл один раз, а не N раз.
  @visibleForTesting
  static int saveDataCallCount = 0;

  /// Сколько записей не удалось разобрать в последнем `_loadData`.
  /// Сбрасывается в начале каждой загрузки. Публичный геттер (не
  /// `@visibleForTesting`): `AppDataStore` агрегирует его в production —
  /// UI показывает баннер «часть записей не прочитана».
  int _skippedCount = 0;
  int get skippedCount => _skippedCount;

  /// Файл, из которого реально загружены `_entries` (main или pending).
  /// Источник снимка перед первым «затирающим» сохранением
  /// (`_snapshotBeforeLossySave`).
  File? _loadedFromFile;

  /// Последний снимок `<base>.pre-skip-save-<ts>.json` (null — снимка нет).
  String? _preSkipSnapshotPath;
  String? get preSkipSnapshotPath => _preSkipSnapshotPath;

  /// Есть ли рядом хотя бы один marker lossy-save. Переживает restart:
  /// после потери skipped-записей `skippedCount == 0`, но marker не даёт
  /// создать дефолты/перепривязать записи.
  Future<bool> hasPreSkipSnapshot() async {
    try {
      final prefix = '${_baseName()}.pre-skip-save-';
      await for (final entity in _file.parent.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        if (name.startsWith(prefix) && name.endsWith('.json')) {
          _preSkipSnapshotPath ??= entity.path;
          return true;
        }
      }
    } catch (e) {
      debugPrint('DataManager<$fileName>: hasPreSkipSnapshot failed: $e');
    }
    return false;
  }

  // Обычный конструктор (не фабричный)
  DataManager(
    this.fileName,
    this._fromMap, {
    this.isReferenceTable = false,
    this.uniqueKeyOf,
  });

  /// Этот метод нужно вызывать после создания объекта.
  ///
  /// Может бросить [RepositoryIoException] (`operation: 'load'`), если
  /// основной файл существует, но реально не читается (нет прав, сбой
  /// диска). Отсутствие файла — норма, не ошибка. Нечитаемый pending
  /// не бросает наружу: он переименовывается в
  /// `<base>.recovery-pending.corrupt-*.json` (см. `_loadData`), а
  /// основной файл грузится как обычно.
  /// Канонический ключ каталога, вычисленный при `init`, для guard'а
  /// записи (план 10). Сбрасывается на каждую инициализацию.
  String? _guardDirKey;

  void _checkLease(StorageLease lease) {
    if (!identical(lease.gate, StorageWriteGate.shared) || !lease.isActive) {
      throw StateError(
        'DataManager<$fileName>: lease неактивен или принадлежит не '
        'StorageWriteGate.shared',
      );
    }
  }

  /// init/initLeased блокируются только prepared-журналом; cache-барьер
  /// игнорируется — доверенная перезагрузка обязана уметь пересоздать
  /// менеджеры.
  Future<void> _guardInit(Directory directory) async {
    if (!persistChanges) return;
    try {
      final key = await StorageRecoveryRegistry.canonicalize(directory);
      _guardDirKey = key;
      if (await StorageRecoveryRegistry.hasPreparedJournal(Directory(key))) {
        throw const RepositoryIoException(
          fileName: '.drblackfit_tx',
          operation: 'transaction-recovery',
        );
      }
    } on RepositoryIoException {
      rethrow;
    } catch (e, st) {
      throw RepositoryIoException(
        fileName: '.drblackfit_tx',
        operation: 'transaction-recovery',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Guard мутирующих хуков: prepared (только объявленный tx-владелец),
  /// затем cache (только resync-владелец store).
  Future<void> _guardWrite(StorageLease lease) async {
    if (!persistChanges) return;
    try {
      var key = _guardDirKey;
      if (key == null) {
        key = await StorageRecoveryRegistry.canonicalize(_file.parent);
        _guardDirKey = key;
      }
      if (await StorageRecoveryRegistry.hasPreparedJournal(Directory(key))) {
        if (!StorageRecoveryRegistry.isTransactionOwner(
          lease,
          key,
          fileName,
        )) {
          throw const RepositoryIoException(
            fileName: '.drblackfit_tx',
            operation: 'transaction-recovery',
          );
        }
      }
      if (StorageRecoveryRegistry.cacheNeedsResync(key) &&
          !StorageRecoveryRegistry.isResyncOwner(lease, key)) {
        throw const RepositoryIoException(
          fileName: '.drblackfit_tx',
          operation: 'transaction-recovery',
        );
      }
    } on RepositoryIoException {
      rethrow;
    } catch (e, st) {
      throw RepositoryIoException(
        fileName: '.drblackfit_tx',
        operation: 'transaction-recovery',
        cause: e,
        stackTrace: st,
      );
    }
  }

  @override
  Future<void> init() async {
    await StorageWriteGate.shared.run((lease) async {
      final directory = await directoryProvider();
      await performInit(directory: directory, lease: lease);
    });
  }

  @override
  Future<void> initLeased({
    required Directory directory,
    required StorageLease lease,
  }) async {
    _checkLease(lease);
    await performInit(directory: directory, lease: lease);
  }

  /// Единый хук инициализации для публичного и leased-входа.
  @protected
  Future<void> performInit({
    required Directory directory,
    required StorageLease lease,
  }) async {
    await _guardInit(directory);
    _file = File('${directory.path}/$fileName');
    await _cleanupTempFile();
    await _loadData();
  }

  /// Удаляет orphan-временные файлы, оставшиеся после падения процесса
  /// между writeAsString и rename. Покрывает:
  ///  * `<file>.tmp` — из `_saveData` (main);
  ///  * `<file>.recovery-pending.json.tmp` — из `_saveData` (pending);
  ///  * `<base>.corrupt-*.json.tmp` — из `_quarantineBytes` (живой шаблон);
  ///  * `<base>.recovery-pending.corrupt-*.json.tmp` — новым кодом не
  ///    создаётся (pending-карантин — `rename`), шаблон оставлен для
  ///    старых установок;
  ///  * `<base>.pre-skip-save-*.json.tmp` — из `_snapshotBeforeLossySave`;
  ///  * `<base>.pre-dismiss-*/resolved-*/pending-*.json.tmp` — снимки.
  ///
  /// Основной файл не тронут, данные не потеряны — удаляем только мусор.
  /// При ошибке ФС не бросает (init не должен падать из-за cleanup).
  Future<void> _cleanupTempFile() async {
    try {
      final fileName = _file.path.split(RegExp(r'[\\/]')).last;
      final base = _baseName();
      await for (final entity in _file.parent.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        final isTemp =
            name == '$fileName.tmp' ||
            name == '$fileName.recovery-pending.json.tmp' ||
            (name.startsWith('$base.pre-skip-save-') &&
                name.endsWith('.json.tmp')) ||
            (name.startsWith('$base.pre-dismiss-') &&
                name.endsWith('.json.tmp')) ||
            (name.startsWith('$base.resolved-') &&
                name.endsWith('.json.tmp')) ||
            (name.startsWith('$base.pending-') && name.endsWith('.json.tmp')) ||
            (name.startsWith('$base.corrupt-') && name.endsWith('.json.tmp')) ||
            (name.startsWith('$base.recovery-pending.corrupt-') &&
                name.endsWith('.json.tmp'));
        if (!isTemp) continue;
        try {
          await entity.delete();
          debugPrint('DataManager<$fileName>: removed orphan temp: $name');
        } catch (e) {
          debugPrint('DataManager<$fileName>: failed to remove temp $name: $e');
        }
      }
    } catch (e) {
      debugPrint('DataManager<$fileName>: temp cleanup failed: $e');
    }
  }

  /// Загружает `_entries` из `<base>.recovery-pending.json` (приоритетно)
  /// либо из основного файла.
  ///
  /// Бросает [RepositoryIoException] (`operation: 'load'`) только при
  /// реальном IO-сбое чтения основного файла: файл есть (`exists()`),
  /// но `readAsBytes()` падает (нет прав, сбой диска). Отсутствие
  /// файла — пустой список, но при наличии legacy-доказательств
  /// (`_hasCorruptEvidenceForLegacy`) — активный карантин: `_entries = []`,
  /// `_wasQuarantined = true`, `_mainQuarantined = true` (кроме
  /// `app_state`). Ошибка листинга в legacy-проверке не маскируется как
  /// свежая установка — бросается [RepositoryIoException].
  ///
  /// Невалидный UTF-8 в основном файле — не IO-сбой: main **остаётся на
  /// диске** байт-в-байт, рядом атомарно создаётся копия
  /// `<base>.corrupt-<ts>[_N].json` (`_quarantineBytes`, `List<int>` →
  /// `writeAsBytes`, без перекодирования), `_entries = []`, а
  /// `_wasQuarantined = true`, `_mainQuarantined = true` (кроме
  /// `app_state`) — приложение стартует, recovery-UI доступен, флаги
  /// восстанавливаются на каждом `init`/`reloadAll`. Если копию создать
  /// не удалось, main остаётся и флаги всё равно ставятся; следующий
  /// `init` повторит попытку.
  ///
  /// Нечитаемый pending (read упал, JSON битый или это не список) не
  /// остаётся на диске: он переименовывается байт-в-байт в
  /// `<base>.recovery-pending.corrupt-*.json` (см. `_quarantinePending`),
  /// `_hasPendingRecovery = false`, `_wasQuarantined = true`, дальше
  /// грузится main. Иначе следующий `_saveData` молча перезаписал бы
  /// нечитаемый pending и он был бы потерян.
  ///
  /// Валидный pending приоритетен, но main после его загрузки
  /// диагностируется `_probeMainWhilePending`: битый main → dedup-копия и
  /// `_mainQuarantined = true`; main отсутствует с corrupt-копией →
  /// `_mainQuarantined = true`; main валиден → без изменений; ошибка
  /// чтения main только логируется (pending работает). `_entries` и
  /// `_loadedFromFile` при этом остаются из pending.
  ///
  /// Битый **main** в JSON-ветке (`_decodeOrQuarantine`) не
  /// переименовывается: файл остаётся на диске, а рядом создаётся ровно
  /// одна копия `<base>.corrupt-*` (дедуп по байтам в `_quarantineBytes`).
  /// Main нельзя удалить: `_wasQuarantined`/`_mainQuarantined` должны
  /// переживать рестарт, иначе после рестарта без main `_populateIfNeeded`
  /// создал бы дефолты вопреки инварианту «при карантине дефолты не
  /// создаются».
  Future<void> _loadData() async {
    _skippedCount = 0;
    _nextId = 1;
    _wasQuarantined = false;
    _mainQuarantined = false;
    _hasPendingRecovery = false;
    _loadedFromFile = null;
    _preSkipSnapshotPath = null;

    // app_state: pending не используется (см. _isAppState).
    if (!_isAppState) {
      final pending = File('${_file.path}.recovery-pending.json');
      if (await pending.exists()) {
        _hasPendingRecovery = true;
        _wasQuarantined = true;

        String? pendingContents;
        try {
          pendingContents = await pending.readAsString();
        } catch (e, st) {
          // Нечитаемый pending — переименовываем в .corrupt-,
          // чтобы следующий _saveData не перезаписал его молча.
          await _quarantinePending(
            sourceFile: pending,
            reason: 'read failed: $e',
          );
          debugPrint(
            'DataManager<$fileName>: pending read failed, '
            'renamed to .corrupt-: $e\n$st',
          );
          _hasPendingRecovery = false;
          // _wasQuarantined = true — пользователь видит проблему.
          // Fallthrough в main.
        }

        if (pendingContents != null) {
          try {
            final decoded = jsonDecode(_stripBom(pendingContents));
            if (decoded is List) {
              _entries = _parseList(decoded);
              _recomputeNextId();
              // Источник снимка перед «затирающим» сохранением — pending:
              // main в этой ветке не подменяет записи, но диагностируется
              // `_probeMainWhilePending` (копия битого main, флаг).
              _loadedFromFile = pending;
              await _probeMainWhilePending();
              return;
            }
            // Не список — карантиним pending, fallthrough в main.
            // `rename` сохраняет исходные байты (копия через String
            // теряла бы байты невалидного UTF-8).
            await _quarantinePending(
              sourceFile: pending,
              reason: 'not a JSON list',
            );
          } catch (e, st) {
            await _quarantinePending(sourceFile: pending, reason: '$e');
            debugPrint(
              'DataManager<$fileName>: pending jsonDecode failed: '
              '$e\n$st',
            );
          }
        }
        // Pending был, но не прочитан — _hasPendingRecovery = false,
        // _wasQuarantined остаётся true (пользователь должен видеть
        // проблему). Fallthrough в main.
        _hasPendingRecovery = false;
      }
    }

    // Источник снимка перед «затирающим» сохранением — main (даже если
    // файла нет: `_snapshotBeforeLossySave` проверит `exists()`).
    _loadedFromFile = _file;
    if (!await _file.exists()) {
      _entries = [];
      // Legacy-сирота: main нет, но рядом остались копии старого карантина
      // (main-копия или копия потерянного pending). Таблица incomplete:
      // дефолты не создаются, новые записи идут в pending.
      if (!_isAppState && await _hasCorruptEvidenceForLegacy()) {
        _wasQuarantined = true;
        _mainQuarantined = true;
      }
      return;
    }

    String contents;
    List<int> bytes;
    try {
      bytes = await _file.readAsBytes();
    } on FileSystemException catch (e, st) {
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'load',
        cause: e,
        stackTrace: st,
      );
    }
    try {
      contents = utf8.decode(bytes);
    } on FormatException catch (e, st) {
      // Невалидный UTF-8: main остаётся байт-в-байт, копия пишется из
      // исходных байт (String/readAsString не используются). Флаги
      // ставятся независимо от успеха копии.
      await _quarantineBytes(bytes, reason: 'utf8 decode failed: $e');
      if (!_isAppState) {
        _wasQuarantined = true;
        _mainQuarantined = true;
      }
      debugPrint(
        'DataManager<$fileName>: utf8 decode failed, main kept, '
        'corrupt copy attempted: $e\n$st',
      );
      _entries = [];
      return;
    }

    final jsonList = await _decodeOrQuarantine(contents, bytes);
    if (jsonList.isEmpty) {
      _entries = [];
      return;
    }

    _entries = _parseList(jsonList);
    _recomputeNextId();
  }

  /// Парсит список JSON-значений в `List<T>`. Невалидные элементы
  /// (не-map, ошибка `_fromMap`) пропускаются со `_skippedCount++`.
  /// Используется и для основного файла, и для pending (см. `_loadData`).
  List<T> _parseList(List<dynamic> jsonList) {
    final loaded = <T>[];
    for (var i = 0; i < jsonList.length; i++) {
      try {
        final item = jsonList[i];
        if (item is! Map<String, dynamic>) {
          debugPrint(
            'DataManager<$fileName>: entry at index $i is not a map, skipping',
          );
          _skippedCount++;
          continue;
        }
        loaded.add(_fromMap(item));
      } catch (e, st) {
        // Одна битая запись не должна валить весь файл — пропускаем.
        _skippedCount++;
        debugPrint(
          'DataManager<$fileName>: failed to parse entry at index $i: $e\n$st',
        );
      }
    }
    return loaded;
  }

  void _recomputeNextId() {
    _nextId = _entries.isEmpty
        ? 1
        : _entries.map((e) => e.id).reduce((a, b) => a > b ? a : b) + 1;
  }

  /// Пытается распарсить JSON. При ошибке (битый JSON, пустой файл,
  /// файл не-список) — создаёт карантинную копию из **оригинальных**
  /// байт main (`_quarantineBytes`, дедуп по байтам) и возвращает пустой
  /// список.
  ///
  /// **Main остаётся на диске** намеренно: `_wasQuarantined` /
  /// `_mainQuarantined` должны переживать рестарт, а если main исчезнет,
  /// следующий запуск увидит «файла нет», создаст дефолты
  /// (`_populateIfNeeded`) и нарушит инвариант «при карантине дефолты не
  /// создаются». Копия — единственная защита от потери данных; оригинал
  /// не удаляется и не переименовывается автоматически.
  Future<List<dynamic>> _decodeOrQuarantine(
    String contents,
    List<int> originalBytes,
  ) async {
    try {
      final decoded = jsonDecode(_stripBom(contents));
      if (decoded is! List) {
        await _quarantineBytes(originalBytes, reason: 'not a JSON list');
        // app_state — спец-режим: pending не используется, флаг не
        // ставим. Следующая _saveAppState перезапишет main.
        if (!_isAppState) {
          _wasQuarantined = true;
          _mainQuarantined = true;
        }
        return const [];
      }
      return decoded;
    } catch (e, st) {
      await _quarantineBytes(originalBytes, reason: '$e');
      if (!_isAppState) {
        _wasQuarantined = true;
        _mainQuarantined = true;
      }
      debugPrint('DataManager<$fileName>: jsonDecode failed: $e\n$st');
      return const [];
    }
  }

  /// Снимает ведущий UTF-8 BOM (U+FEFF) перед `jsonDecode`: `utf8.decode`
  /// сохраняет BOM в строке как символ, и `jsonDecode` на нём падает.
  /// В карантин при этом попадает исходное содержимое (с BOM).
  static String _stripBom(String contents) =>
      contents.startsWith('\uFEFF') ? contents.substring(1) : contents;

  /// Сохраняет битые байты в `<base>.corrupt-<timestamp>[_N].json`
  /// рядом с основным файлом. Main **не** удаляется и не переименовывается:
  /// `_wasQuarantined`/`_mainQuarantined` восстанавливаются на каждом
  /// init/reload по main/копиям, а `pre-recovery`/ZIP-бэкап получают
  /// настоящие байты.
  ///
  /// **Дедуп по байтам:** если рядом уже есть `<base>.corrupt-*` с теми же
  /// байтами, новая копия не пишется. Сравнение — `List<int>` через
  /// `listEquals` (не `readAsString`: в каталоге могут лежать бинарные
  /// копии). Ошибка листинга/чтения старой копии не мешает попытке
  /// записи.
  ///
  /// Копия пишется атомарно: `<target>.tmp` (`writeAsBytes`, flush) →
  /// `rename(target)`. При любой ошибке — `debugPrint`, best-effort
  /// удаление temp; исключение не бросается, main остаётся, следующий
  /// init повторит попытку.
  ///
  /// При совпадении имени (две ошибки в одну секунду) добавляет
  /// суффикс `_1`, `_2`, … — как `BackupManager._createAutoBackup`.
  ///
  /// Опциональный [timestamp] — только для тестов (детерминизм
  /// коллизии). В проде — `DateTime.now()`.
  ///
  /// Формат таймстампа `YYYY-MM-DDTHH-MM-SS[_N]` — менять только
  /// вместе с логикой ротации: лексикографическая сортировка должна
  /// совпадать с хронологией (`.` < `_` < цифры).
  Future<void> _quarantineBytes(
    List<int> bytes, {
    required String reason,
    DateTime? timestamp,
  }) async {
    final base = _baseName();

    // Дедуп: идентичная копия уже есть — второй раз не пишем.
    try {
      await for (final e in _file.parent.list()) {
        if (e is! File) continue;
        final name = e.path.split(RegExp(r'[\\/]')).last;
        if (!name.startsWith('$base.corrupt-') || !name.endsWith('.json')) {
          continue;
        }
        try {
          if (listEquals(await e.readAsBytes(), bytes)) {
            debugPrint(
              'DataManager<$fileName>: identical corrupt copy exists: '
              '$name',
            );
            return;
          }
        } catch (_) {
          // Нечитаемая старая копия — пропускаем, пишем новую.
        }
      }
    } catch (_) {
      // Листинг каталога не удался — пробуем записать копию.
    }

    final now = timestamp ?? DateTime.now();
    final ts = formatTimestamp(now);
    var corruptFile = File('${_file.parent.path}/$base.corrupt-$ts.json');
    var suffix = 1;
    while (await corruptFile.exists()) {
      corruptFile = File(
        '${_file.parent.path}/$base.corrupt-${ts}_$suffix.json',
      );
      suffix++;
    }
    final temp = File('${corruptFile.path}.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(corruptFile.path);
      debugPrint(
        'DataManager<$fileName>: corrupt copy written to '
        '${corruptFile.path} ($reason)',
      );
    } catch (e) {
      debugPrint('DataManager<$fileName>: failed to write corrupt copy: $e');
      try {
        await temp.delete();
      } catch (_) {}
    }
  }

  /// Тонкая обёртка для JSON-ветки и `debugQuarantine`: байты UTF-8
  /// эквивалентны строке, но копия пишется через `_quarantineBytes`.
  Future<void> _quarantine(
    String contents, {
    required String reason,
    DateTime? timestamp,
  }) => _quarantineBytes(
    utf8.encode(contents),
    reason: reason,
    timestamp: timestamp,
  );

  /// Переименовывает [source] в [target]; при сбое `rename` (locked
  /// файл на Windows, права) — `copy` + `delete`.
  ///
  /// Best-effort: при двойном сбое источник остаётся на диске (данные не
  /// теряются, следующий старт повторит попытку). Не бросает.
  Future<void> _renameOrCopyDelete(File source, File target) async {
    try {
      await source.rename(target.path);
    } catch (e) {
      debugPrint(
        'DataManager<$fileName>: rename failed: $e; fallback copy+delete',
      );
      try {
        await source.copy(target.path);
        await source.delete();
      } catch (e2) {
        debugPrint('DataManager<$fileName>: copy+delete failed: $e2');
      }
    }
  }

  /// Карантин **pending**-файла: имя
  /// `<base>.recovery-pending.corrupt-<ts>[_N].json`. Отдельно от
  /// `_quarantine`, чтобы не смешивать с main-карантинами в UI и
  /// сортировке (см. `listCorruptFiles` → `isPendingCorrupt`).
  ///
  /// Источник **всегда переименовывается** (`rename`, fallback
  /// `copy`+`delete`), байты сохраняются как есть, исходный
  /// `<base>.recovery-pending.json` исчезает. Копия через `String` не
  /// нужна: `rename` дешевле и не теряет байты невалидного UTF-8.
  /// Win-win: `hasPendingRecovery == false` больше не расходится с
  /// диском и повторный старт не создаёт новую копию.
  ///
  /// Вызывается только из `_loadData` (все ветки битого pending:
  /// read-fail, decode-fail, not-a-list).
  Future<void> _quarantinePending({
    required File sourceFile,
    required String reason,
  }) async {
    final ts = formatTimestamp(DateTime.now());
    final base = _baseName();
    var corruptFile = File(
      '${_file.parent.path}/$base.recovery-pending.corrupt-$ts.json',
    );
    var suffix = 1;
    while (await corruptFile.exists()) {
      corruptFile = File(
        '${_file.parent.path}/$base.recovery-pending.corrupt-'
        '${ts}_$suffix.json',
      );
      suffix++;
    }
    await _renameOrCopyDelete(sourceFile, corruptFile);
    debugPrint(
      'DataManager<$fileName>: pending quarantined to '
      '${corruptFile.path} ($reason)',
    );
  }

  /// Legacy-доказательство карантина: main отсутствует, но рядом есть
  /// `<base>.corrupt-*.json` (main-копия старой версии или текущая) либо
  /// `<base>.recovery-pending.corrupt-*.json` (копия потерянного pending).
  /// Вызывается только при отсутствии main и не для `app_state`.
  ///
  /// Отсутствие самого каталога — `false` (копий быть не может, это не
  /// «неизвестное состояние»). Ошибка листинга существующего каталога
  /// **не** маскируется как свежая установка: `debugPrint` +
  /// [RepositoryIoException] (`operation: 'load'`), чтобы init/reload не
  /// создали дефолты при неизвестном состоянии диска.
  Future<bool> _hasCorruptEvidenceForLegacy() async {
    final parent = _file.parent;
    final base = _baseName();
    try {
      if (!await parent.exists()) return false;
    } catch (e, st) {
      debugPrint(
        'DataManager<$fileName>: legacy corrupt evidence check failed '
        '(exists): $e',
      );
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'load',
        cause: e,
        stackTrace: st,
      );
    }
    try {
      await for (final entity in parent.list()) {
        if (entity is! File) continue;
        final name = entity.path.split(RegExp(r'[\\/]')).last;
        if (!name.endsWith('.json')) continue;
        if (name.startsWith('$base.corrupt-') ||
            name.startsWith('$base.recovery-pending.corrupt-')) {
          return true;
        }
      }
    } catch (e, st) {
      debugPrint(
        'DataManager<$fileName>: legacy corrupt evidence check failed: $e',
      );
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'load',
        cause: e,
        stackTrace: st,
      );
    }
    return false;
  }

  /// Диагностирует main после загрузки **валидного** pending.
  ///
  /// `_entries`, `_nextId`, `_loadedFromFile` не меняются: источник записей
  /// — pending. Но main — часть состояния диска, и его порча должна быть
  /// видна (копия + `mainQuarantined`), иначе backup/UI считали бы main
  /// валидным или отсутствующим:
  ///  * main отсутствует + есть corrupt-копия → `_mainQuarantined = true`;
  ///  * main не читается → `debugPrint`, pending работает,
  ///    `_mainQuarantined` не выставляется (backup затем fail-closed);
  ///  * main битый целиком (UTF-8/JSON/не-список) → та же байтовая
  ///    dedup-копия `_quarantineBytes`, `_mainQuarantined = true`;
  ///  * main валиден → без изменений. Валидность отдельных записей
  ///    (`_parseList`) не проверяется, `skippedCount` не меняется.
  Future<void> _probeMainWhilePending() async {
    if (!await _file.exists()) {
      if (await _hasCorruptEvidenceForLegacy()) {
        _mainQuarantined = true;
      }
      return;
    }
    List<int> bytes;
    try {
      bytes = await _file.readAsBytes();
    } catch (e, st) {
      debugPrint(
        'DataManager<$fileName>: probe main read failed while pending: '
        '$e\n$st',
      );
      return;
    }
    String contents;
    try {
      contents = utf8.decode(bytes);
    } catch (e, st) {
      await _quarantineBytes(bytes, reason: 'main corrupt while pending: $e');
      _mainQuarantined = true;
      debugPrint(
        'DataManager<$fileName>: main corrupt while pending (utf8): $e\n$st',
      );
      return;
    }
    try {
      final decoded = jsonDecode(_stripBom(contents));
      if (decoded is! List) {
        await _quarantineBytes(
          bytes,
          reason: 'main corrupt while pending: not a JSON list',
        );
        _mainQuarantined = true;
      }
    } catch (e, st) {
      await _quarantineBytes(bytes, reason: 'main corrupt while pending: $e');
      _mainQuarantined = true;
      debugPrint(
        'DataManager<$fileName>: main corrupt while pending (json): $e\n$st',
      );
    }
  }

  /// Basename без директории и `.json`: `workouts.json` → `workouts`.
  /// Используется для `_quarantineBytes`, `_quarantine`, `_quarantinePending`,
  /// `_cleanupTempFile` и публичного `listCorruptFiles`. Regex `[\\/]` —
  /// кроссплатформенно (`_file.path` строится с `/`, а `Directory.list()`
  /// на Windows отдаёт `\`).
  String _baseName() {
    final name = _file.path.split(RegExp(r'[\\/]')).last;
    return name.endsWith('.json') ? name.substring(0, name.length - 5) : name;
  }

  /// `<file>.recovery-pending.json` рядом с main.
  File _pendingFile() => File('${_file.path}.recovery-pending.json');

  /// Тестовая обёртка: позволяет задать `timestamp` явно.
  /// Используется в `data_manager_test.dart` для проверки коллизии
  /// двух карантинов в одну секунду (суффиксы `_1`, `_2`).
  @visibleForTesting
  Future<void> debugQuarantine(String contents, {DateTime? timestamp}) =>
      _quarantine(contents, reason: 'test', timestamp: timestamp);

  /// Fail-closed снимок источника перед первым сохранением, которое
  /// затрёт файл без нечитаемых записей.
  ///
  /// Источник — `_loadedFromFile` (main или pending). Имя уникальное
  /// (`<base>.pre-skip-save-<ts>[_N].json`): несколько инцидентов
  /// сохраняются, первый не перезаписывается. При ошибке копии
  /// сохранение **не выполняется** (`RepositoryIoException`), main
  /// остаётся нетронутым.
  Future<void> _snapshotBeforeLossySave() async {
    if (_skippedCount == 0 || _isAppState) return;
    if (_preSkipSnapshotPath != null) return;
    final source = _loadedFromFile;
    if (source == null) return;
    if (!await source.exists()) return;

    final ts = formatTimestamp(DateTime.now());
    final base = _baseName();
    var target = File('${_file.parent.path}/$base.pre-skip-save-$ts.json');
    var suffix = 1;
    while (await target.exists()) {
      target = File(
        '${_file.parent.path}/$base.pre-skip-save-${ts}_$suffix.json',
      );
      suffix++;
    }
    final temp = File('${target.path}.tmp');
    try {
      await temp.writeAsBytes(await source.readAsBytes(), flush: true);
      await temp.rename(target.path);
      _preSkipSnapshotPath = target.path;
      debugPrint('DataManager<$fileName>: pre-skip snapshot -> ${target.path}');
    } on FileSystemException catch (e, st) {
      try {
        await temp.delete();
      } catch (_) {}
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'snapshot',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Записывает `_entries` на диск (pending или main).
  ///
  /// Перед первой записью при `skippedCount > 0` делает best-effort
  /// снимок источника (`_snapshotBeforeLossySave`): записи, которые не
  /// удалось разобрать при загрузке, иначе исчезли бы безвозвратно.
  ///
  /// Бросает [RepositoryIoException] на реальном IO-сбое
  /// (`operation: 'save-pending'` / `'save'`), предварительно удаляя
  /// temp-файл best-effort. `persistChanges == false` — no-op (файл не
  /// пишется, `saveDataCallCount` не растёт) — для widget-тестов.
  Future<void> _saveData({bool forceMain = false}) async {
    if (!persistChanges) return;
    // Снимок «до» — до сериализации и до записи, которая затрёт источник.
    await _snapshotBeforeLossySave();
    saveDataCallCount++;
    final String content;
    try {
      final jsonList = _entries.map((e) => e.toMap()).toList();
      content = jsonEncode(jsonList);
    } on JsonUnsupportedObjectError catch (e, st) {
      throw RepositorySerializationException(
        fileName: fileName,
        cause: e,
        stackTrace: st,
      );
    }

    // app_state не ходит в pending: это состояние, не данные.
    // _wasQuarantined && forceMain=false — пишем в pending, основной
    // файл не трогаем (защита от затирания битого main до разрешения
    // карантина).
    if (_wasQuarantined && !forceMain && !_isAppState) {
      final pending = File('${_file.path}.recovery-pending.json');
      final temp = File('${pending.path}.tmp');
      try {
        await temp.writeAsString(content, flush: true);
        await temp.rename(pending.path);
      } on FileSystemException catch (e, st) {
        try {
          await temp.delete();
        } catch (_) {}
        throw RepositoryIoException(
          fileName: fileName,
          operation: 'save-pending',
          cause: e,
          stackTrace: st,
        );
      }
      _hasPendingRecovery = true;
      return;
    }

    // Атомарная запись: пишем во временный файл в ТОЙ ЖЕ директории,
    // затем rename поверх основного. На POSIX rename атомарен — на
    // диске всегда либо старый валидный файл, либо новый, но никогда
    // частичный. На Windows Dart использует MoveFileEx с replace —
    // тоже атомарная подмена.
    final tempFile = File('${_file.path}.tmp');
    try {
      await tempFile.writeAsString(content, flush: true);
      await tempFile.rename(_file.path);
    } on FileSystemException catch (e, st) {
      try {
        await tempFile.delete();
      } catch (_) {}
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'save',
        cause: e,
        stackTrace: st,
      );
    }
    if (!_isAppState) _hasPendingRecovery = false;
  }

  /// Сохраняет `_entries`; при ошибке `_saveData` откатывает память к
  /// состоянию до мутации. Диск при ошибке не менялся (`_saveData` пишет
  /// через tmp+rename), поэтому память снова совпадает с диском.
  Future<void> _saveOrRollback(List<T> entriesBefore, int nextIdBefore) async {
    try {
      await _saveData();
    } catch (_) {
      _entries
        ..clear()
        ..addAll(entriesBefore);
      _nextId = nextIdBefore;
      rethrow;
    }
  }

  @override
  Future<int> addEntry(T entry) => StorageWriteGate.shared.run(
    (lease) => performAddEntry(entry, lease),
  );

  @override
  Future<int> addEntryLeased(T entry, StorageLease lease) {
    _checkLease(lease);
    return performAddEntry(entry, lease);
  }

  @protected
  Future<int> performAddEntry(T entry, StorageLease lease) async {
    await _guardWrite(lease);
    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;
    final newId = _nextId++;
    final newEntry = _cloneWithId(entry, newId);
    _entries.add(newEntry);
    await _saveOrRollback(entriesBefore, nextIdBefore);
    return newId;
  }

  /// Добавляет запись как есть, с сохранением её id.
  /// Используется для восстановления после Undo.
  ///
  /// Не проверяет коллизию id — за окно undo (5 секунд) пользователь
  /// не успеет создать запись, которая займёт тот же id.
  @override
  Future<void> insertEntry(T entry) => StorageWriteGate.shared.run(
    (lease) => performInsertEntry(entry, lease),
  );

  @override
  Future<void> insertEntryLeased(T entry, StorageLease lease) {
    _checkLease(lease);
    return performInsertEntry(entry, lease);
  }

  @protected
  Future<void> performInsertEntry(T entry, StorageLease lease) async {
    await _guardWrite(lease);
    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;
    _entries.add(entry);
    // Undo восстанавливает запись с её прежним id — если он выше
    // текущего счётчика, сдвигаем, чтобы следующий addEntry не выдал
    // тот же id (защита от будущих коллизий, а не от undo-окна).
    if (entry.id >= _nextId) {
      _nextId = entry.id + 1;
    }
    await _saveOrRollback(entriesBefore, nextIdBefore);
  }

  /// Вставляет записи с сохранением `id`. См. Javadoc в
  /// `EntityRepository.insertAll` — контракт A–E §5.3.
  ///
  /// Объекты с `id == 0` **мутируются на месте** (получают новый id).
  /// Это отличается от [addEntry], который клонирует через
  /// `toMap/fromMap` — но для `DataImporter` (единственного
  /// потребителя `insertAll`) входные объекты одноразовые (созданы
  /// из `fromRows`), мутация безопасна и совпадает с планом §5.3.
  @override
  Future<void> insertAll(List<dynamic> entries) => StorageWriteGate.shared.run(
    (lease) => performInsertAll(entries, lease),
  );

  @override
  Future<void> insertAllLeased(List<dynamic> entries, StorageLease lease) {
    _checkLease(lease);
    return performInsertAll(entries, lease);
  }

  @protected
  Future<void> performInsertAll(
    List<dynamic> entries,
    StorageLease lease,
  ) async {
    await _guardWrite(lease);
    if (entries.isEmpty) return;
    // `cast<T>()` — no-op для уже типизированных списков, runtime
    // type check для чужих (упадёт с TypeError, что и нужно).
    final typedEntries = entries.cast<T>().toList();

    final withId = <T>[];
    final withoutId = <T>[];
    for (final e in typedEntries) {
      if (e.id > 0) {
        withId.add(e);
      } else {
        withoutId.add(e);
      }
    }

    final batchIds = <int>{};
    for (final e in withId) {
      if (!batchIds.add(e.id)) {
        throw ArgumentError('insertAll: дубликат id=${e.id} в batch');
      }
    }

    final existingIds = _entries.map((e) => e.id).toSet();
    for (final id in batchIds) {
      if (existingIds.contains(id)) {
        throw ArgumentError('insertAll: id=$id уже существует в хранилище');
      }
    }

    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;

    if (withId.isNotEmpty) {
      final maxId = withId.map((e) => e.id).reduce((a, b) => a > b ? a : b);
      if (maxId >= _nextId) _nextId = maxId + 1;
    }

    for (final e in withoutId) {
      e.id = _nextId++;
    }

    _entries.addAll(typedEntries);
    try {
      await _saveOrRollback(entriesBefore, nextIdBefore);
    } catch (_) {
      // `insertAll` мутирует входные объекты с id == 0; при откате
      // возвращаем им 0, чтобы повторный вызов не принял их за записи с id.
      for (final e in withoutId) {
        e.id = 0;
      }
      rethrow;
    }
  }

  @override
  Future<void> updateEntry(int id, T updatedEntry) =>
      StorageWriteGate.shared.run(
        (lease) => performUpdateEntry(id, updatedEntry, lease),
      );

  @override
  Future<void> updateEntryLeased(int id, T entry, StorageLease lease) {
    _checkLease(lease);
    return performUpdateEntry(id, entry, lease);
  }

  @protected
  Future<void> performUpdateEntry(
    int id,
    T updatedEntry,
    StorageLease lease,
  ) async {
    await _guardWrite(lease);
    final index = _entries.indexWhere((e) => e.id == id);
    if (index != -1) {
      final entriesBefore = List<T>.of(_entries);
      final nextIdBefore = _nextId;
      final correctedEntry = _cloneWithId(updatedEntry, id);
      _entries[index] = correctedEntry;
      await _saveOrRollback(entriesBefore, nextIdBefore);
    }
  }

  @override
  Future<void> deleteEntry(int id) => StorageWriteGate.shared.run(
    (lease) => performDeleteEntry(id, lease),
  );

  @override
  Future<void> deleteEntryLeased(int id, StorageLease lease) {
    _checkLease(lease);
    return performDeleteEntry(id, lease);
  }

  @protected
  Future<void> performDeleteEntry(int id, StorageLease lease) async {
    await _guardWrite(lease);
    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;
    final before = _entries.length;
    _entries.removeWhere((e) => e.id == id);
    if (_entries.length != before) {
      await _saveOrRollback(entriesBefore, nextIdBefore);
    }
  }

  @override
  Future<List<int>> addAll(List<T> entries) => StorageWriteGate.shared.run(
    (lease) => performAddAll(entries, lease),
  );

  @override
  Future<List<int>> addAllLeased(List<T> entries, StorageLease lease) {
    _checkLease(lease);
    return performAddAll(entries, lease);
  }

  @protected
  Future<List<int>> performAddAll(
    List<T> entries,
    StorageLease lease,
  ) async {
    await _guardWrite(lease);
    if (entries.isEmpty) return const [];
    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;
    final ids = <int>[];
    for (final entry in entries) {
      _entries.add(_cloneWithId(entry, _nextId));
      ids.add(_nextId);
      _nextId++;
    }
    await _saveOrRollback(entriesBefore, nextIdBefore);
    return ids;
  }

  @override
  Future<void> updateAll(Map<int, dynamic> entries) =>
      StorageWriteGate.shared.run(
        (lease) => performUpdateAll(entries, lease),
      );

  @override
  Future<void> updateAllLeased(Map<int, dynamic> entries, StorageLease lease) {
    _checkLease(lease);
    return performUpdateAll(entries, lease);
  }

  @protected
  Future<void> performUpdateAll(
    Map<int, dynamic> entries,
    StorageLease lease,
  ) async {
    await _guardWrite(lease);
    if (entries.isEmpty) return;
    final typedEntries = <int, T>{
      for (final e in entries.entries) e.key: e.value as T,
    };
    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;
    bool changed = false;
    for (final e in typedEntries.entries) {
      final index = _entries.indexWhere((x) => x.id == e.key);
      if (index != -1) {
        _entries[index] = _cloneWithId(e.value, e.key);
        changed = true;
      }
    }
    if (changed) await _saveOrRollback(entriesBefore, nextIdBefore);
  }

  @override
  Future<void> deleteAll(List<int> ids) => StorageWriteGate.shared.run(
    (lease) => performDeleteAll(ids, lease),
  );

  @override
  Future<void> deleteAllLeased(List<int> ids, StorageLease lease) {
    _checkLease(lease);
    return performDeleteAll(ids, lease);
  }

  @protected
  Future<void> performDeleteAll(List<int> ids, StorageLease lease) async {
    await _guardWrite(lease);
    if (ids.isEmpty) return;
    final idSet = ids.toSet();
    final entriesBefore = List<T>.of(_entries);
    final nextIdBefore = _nextId;
    final before = _entries.length;
    _entries.removeWhere((e) => idSet.contains(e.id));
    if (_entries.length != before) {
      await _saveOrRollback(entriesBefore, nextIdBefore);
    }
  }

  T _cloneWithId(T entry, int newId) {
    final map = entry.toMap();
    map['id'] = newId;
    return _fromMap(map);
  }

  // ==================== Публичный API recovery ====================

  /// Возвращает список файлов карантина рядом с основным файлом:
  ///  * `<base>.corrupt-<ts>[_N].json` — карантин main;
  ///  * `<base>.recovery-pending.corrupt-<ts>[_N].json` — карантин
  ///    битого pending (см. `_quarantinePending`).
  ///
  /// Сортировка — по `timestamp` (хронология), tie-break по
  /// `file.path`. Path-only не годится между main и pending:
  /// префиксы разные (`corrupt-*` vs `recovery-pending.corrupt-*`),
  /// `c < r` — не совпадает с хронологией. Битые имена с невалидным
  /// `<ts>` дают `DateTime.fromMillisecondsSinceEpoch(0)` — не теряем
  /// файл из списка.
  Future<List<CorruptFile>> listCorruptFiles() async {
    final base = _baseName();
    final result = <CorruptFile>[];
    await for (final entity in _file.parent.list()) {
      if (entity is! File) continue;
      final name = entity.path.split(RegExp(r'[\\/]')).last;
      if (!name.endsWith('.json')) continue;

      if (name.startsWith('$base.corrupt-')) {
        result.add(
          CorruptFile(
            file: entity,
            baseName: base,
            timestamp: _parseCorruptTimestamp(name, prefix: '$base.corrupt-'),
            sizeBytes: await entity.length(),
            isPendingCorrupt: false,
          ),
        );
      } else if (name.startsWith('$base.recovery-pending.corrupt-')) {
        result.add(
          CorruptFile(
            file: entity,
            baseName: '$base.recovery-pending',
            timestamp: _parseCorruptTimestamp(
              name,
              prefix: '$base.recovery-pending.corrupt-',
            ),
            sizeBytes: await entity.length(),
            isPendingCorrupt: true,
          ),
        );
      }
    }
    // Сортировка по timestamp (хронология). Tie-break по path —
    // чтобы `_1`, `_2` шли после базового имени и порядок был
    // стабильным. Path-only не годится: `corrupt-*` и
    // `recovery-pending.corrupt-*` — разные префиксы, `c < r`, и
    // лексикографический порядок не совпадает с хронологическим
    // между ними.
    result.sort((a, b) {
      final byTs = a.timestamp.compareTo(b.timestamp);
      if (byTs != 0) return byTs;
      return a.file.path.compareTo(b.file.path);
    });
    return result;
  }

  /// Пробует восстановить содержимое `corruptFile` через
  /// `tryRecoverFromString`. Файл может быть как main-карантином
  /// (`<base>.corrupt-*`), так и pending-карантином
  /// (`<base>.recovery-pending.corrupt-*`) — формат содержимого
  /// одинаковый, `fromMap` один и тот же.
  ///
  /// Читает **байты** и декодирует UTF-8. Невалидный UTF-8 — не
  /// «восстановление»: возвращается понятный failure с советом
  /// «Выгрузить» и восстановить вручную (автоматического binary salvage
  /// нет). Ошибка чтения файла → `RecoveryAttempt.failure`, не бросает.
  /// Байты копии не изменяются.
  Future<RecoveryAttempt<T>> tryRecoverCorrupt(File corruptFile) async {
    List<int> bytes;
    try {
      bytes = await corruptFile.readAsBytes();
    } catch (e) {
      debugPrint('DataManager<$fileName>: failed to read corrupt file: $e');
      return RecoveryAttempt<T>.failure('Не удалось прочитать файл: $e');
    }
    String contents;
    try {
      contents = utf8.decode(bytes);
    } on FormatException {
      return RecoveryAttempt<T>.failure(
        'Файл содержит невалидный UTF-8 и не может быть восстановлен '
        'автоматически. Используйте «Выгрузить» и восстановите вручную.',
      );
    }
    return tryRecoverFromString<T>(contents, _fromMap);
  }

  /// Применяет восстановленные записи к текущему состоянию.
  ///
  /// Шаги:
  ///  1. Guard: `recovered.isEmpty` → failure; для reference
  ///     `id <= 0` → failure.
  ///  2. `pre-recovery-<ts>[_N].json` — копия текущего состояния
  ///     (pending, если есть, иначе main). Best-effort: если копия
  ///     не удалась, recovery продолжается, `preRecoveryBackupPath = null`.
  ///  3. Reference-защита: конфликт id → failure (файлы не тронуты).
  ///     Для `uniqueKeyOf != null` (settings) — конфликт по ключу
  ///     (`profileId`) → failure.
  ///  4. Merge: существующие записи имеют приоритет. Для leaf-таблиц
  ///     recovered-записи с конфликтом получают **свободный** id —
  ///     с пропуском занятых среди существующих, всех recovered и уже
  ///     выданных в этом merge (`dropped++`). Recovered-запись с
  ///     `id <= 0` (leaf) тоже получает новый id и в `droppedConflicts`
  ///     **не** входит (это не конфликт, а присвоение слота).
  ///  5. Pending удаляется **до** `_saveData(forceMain: true)`: если save
  ///     упадёт, pending не «воскресает» со старым содержимым.
  ///  6. Main записывается с `forceMain: true`, `_wasQuarantined = false`,
  ///     `_mainQuarantined = false`, `_hasPendingRecovery = false`,
  ///     `_recomputeNextId()` (откат флагов при ошибке save).
  ///  7. Применённый `.corrupt-*` переименовывается в
  ///     `<base>.applied-<ts>.json` (best-effort) — повторное
  ///     «Применить» недоступно, данные не удалены.
  ///
  /// `applied == recovered.length` — каждая recovered-запись получает
  /// валидный слот (как есть или клоном), `droppedConflicts` — сколько
  /// получили новый id из-за конфликта по `id`.
  Future<RecoveryApplyResult> applyRecovery(
    File corruptFile,
    List<dynamic> recoveredRaw,
  ) => StorageWriteGate.shared.run(
    (lease) => performApplyRecovery(corruptFile, recoveredRaw, lease),
  );

  @override
  Future<RecoveryApplyResult> applyRecoveryLeased(
    File corruptFile,
    List<dynamic> recoveredRaw,
    StorageLease lease,
  ) {
    _checkLease(lease);
    return performApplyRecovery(corruptFile, recoveredRaw, lease);
  }

  @protected
  Future<RecoveryApplyResult> performApplyRecovery(
    File corruptFile,
    List<dynamic> recoveredRaw,
    StorageLease lease,
  ) async {
    await _guardWrite(lease);
    // `recoveredRaw` — `List<dynamic>` по той же причине, что
    // `EntityRepository.insertAll`: `AppDataStore._managerByBase`
    // возвращает `EntityRepository<dynamic>`, и на этапе вызова T
    // неизвестен. `.cast<T>().toList()` создаёт НОВЫЙ `List<T>`
    // с правильным runtime-типом (в отличие от `.cast<T>()` —
    // CastList, который `is List<WorkoutEntry>` не проходит).
    final recovered = recoveredRaw.cast<T>().toList();
    if (recovered.isEmpty) {
      return RecoveryApplyResult.failure('Список восстановленных записей пуст');
    }

    // 1. Guard: id <= 0 для reference.
    if (isReferenceTable) {
      for (final e in recovered) {
        if (e.id <= 0) {
          return RecoveryApplyResult.failure(
            'Некорректный id=${e.id} в восстановленных данных. '
            'Восстановление справочника с id<=0 невозможно. '
            'Выгрузите файл и восстановите вручную.',
          );
        }
      }
    }

    // 2. Pre-recovery backup (fail-closed).
    final base = _baseName();
    final ts = formatTimestamp(DateTime.now());
    var preRecovery = File('${_file.parent.path}/$base.pre-recovery-$ts.json');
    var suffix = 1;
    while (await preRecovery.exists()) {
      preRecovery = File(
        '${_file.parent.path}/$base.pre-recovery-${ts}_$suffix.json',
      );
      suffix++;
    }
    String? preRecoveryPath;
    try {
      final pendingFile = _pendingFile();
      final source = await pendingFile.exists() ? pendingFile : _file;
      if (await source.exists()) {
        await source.copy(preRecovery.path);
        preRecoveryPath = preRecovery.path;
      }
    } catch (e, st) {
      debugPrint('DataManager<$fileName>: pre-recovery backup failed: $e\n$st');
      return RecoveryApplyResult.failure(
        'Не удалось создать снимок перед восстановлением. '
        'Файл карантина не изменён; повторите после устранения проблемы с диском.',
      );
    }

    // 3. Reference: конфликт id → failure.
    if (isReferenceTable) {
      for (final e in recovered) {
        if (_entries.any((c) => c.id == e.id)) {
          return RecoveryApplyResult.failure(
            'Конфликт id=${e.id}: запись с таким id уже существует. '
            'Восстановление справочника с переназначением id сломало бы '
            'связи ($fileName.id используется как FK). '
            'Выгрузите файл и восстановите вручную.',
          );
        }
      }
    }

    // 3а. Settings: конфликт по uniqueKeyOf (profileId).
    if (isReferenceTable && uniqueKeyOf != null) {
      for (final e in recovered) {
        final key = uniqueKeyOf!(e);
        if (_entries.any((c) => uniqueKeyOf!(c) == key)) {
          return RecoveryApplyResult.failure(
            'Конфликт уникального ключа ($key) в $fileName. '
            'Восстановление приведёт к дубликату. '
            'Выгрузите файл и восстановите вручную.',
          );
        }
      }
    }

    // 4. Merge.
    //
    // `usedIds` включает **все** id: существующие, все recovered (а не
    // только уже обработанные — иначе клон занял бы id записи, которая
    // ещё не обработана) и уже выданные в этом проходе. Свободный id
    // выбирается с пропуском занятых: `_nextId` может быть занят
    // recovered-записью, из-за чего раньше клон затирал только что
    // добавленную запись (silent loss при `applied == recovered.length`).
    final byId = <int, T>{for (final e in _entries) e.id: e};
    final usedIds = <int>{
      for (final e in _entries) e.id,
      for (final e in recovered) e.id,
    };
    var dropped = 0;
    var nextId = _nextId;

    /// Следующий свободный id: не пересекается ни с существующими, ни с
    /// recovered, ни с уже выданными в этом проходе.
    int allocateId() {
      while (usedIds.contains(nextId)) {
        nextId++;
      }
      final id = nextId;
      usedIds.add(id);
      nextId++;
      return id;
    }

    for (final e in recovered) {
      if (e.id <= 0) {
        // leaf: id 0 — невалидный слот (запись из `.corrupt-*` без `id`
        // после `_fromMap` имеет 0 и не годится для update/delete).
        // Это не конфликт по id, поэтому `dropped` не растёт.
        final id = allocateId();
        byId[id] = _cloneWithId(e, id);
        continue;
      }
      if (byId.containsKey(e.id)) {
        if (isReferenceTable) {
          // Уже отловлено в шаге 3, но на всякий случай.
          return RecoveryApplyResult.failure(
            'Конфликт id=${e.id} (reference-таблица)',
          );
        }
        final id = allocateId();
        byId[id] = _cloneWithId(e, id);
        dropped++;
      } else {
        byId[e.id] = e;
      }
    }
    final merged = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));

    // 5. Снимок main/pending/corrupt и pending-aside — после всех
    // ранних проверок и merge, непосредственно перед записью main.
    final snapshots = await _snapshotBeforeDismiss(source: corruptFile);
    preRecoveryPath ??= snapshots.isEmpty ? null : snapshots.first;

    final pendingFile = _pendingFile();
    File? pendingAside;
    if (await pendingFile.exists()) {
      final ts2 = formatTimestamp(DateTime.now());
      pendingAside = File(
        '${_file.parent.path}/$base.pending-recovery-$ts2.json',
      );
      await pendingFile.rename(pendingAside.path);
    }

    // 6. Записать main, откат при ошибке.
    final savedEntries = _entries;
    final savedWasQuarantined = _wasQuarantined;
    final savedMainQuarantined = _mainQuarantined;
    _entries = merged;
    _wasQuarantined = false;
    _mainQuarantined = false;
    try {
      await _saveData(forceMain: true);
    } catch (e) {
      _wasQuarantined = savedWasQuarantined;
      _mainQuarantined = savedMainQuarantined;
      _entries = savedEntries;
      if (pendingAside != null) {
        try {
          await pendingAside.rename(pendingFile.path);
        } catch (_) {}
      }
      _hasPendingRecovery = await pendingFile.exists();
      return RecoveryApplyResult.failure('Не удалось записать: $e');
    }
    _hasPendingRecovery = false;
    if (pendingAside != null) {
      try {
        await pendingAside.delete();
      } catch (_) {}
    }
    _recomputeNextId();

    // 7. Потребление применённого карантина: `<base>.applied-<ts>.json`.
    // Данные сохраняются, но `listCorruptFiles()` файл больше не видит —
    // повторное «Применить» недоступно и баннер не висит вечно.
    await _markApplied(corruptFile);

    return RecoveryApplyResult.success(
      applied: recovered.length,
      droppedConflicts: dropped,
      preRecoveryBackupPath: preRecoveryPath,
    );
  }

  /// Помечает карантинный файл применённым: переименовывает
  /// (`<base>.corrupt-*` или `<base>.recovery-pending.corrupt-*`) в
  /// `<base>.applied-<ts>[_N].json`.
  ///
  /// Не удаляет: байты остаются на диске для ручного разбора, но
  /// `listCorruptFiles()` (префикс `<base>.corrupt-`) его больше не
  /// находит — кнопка «Восстановить» исчезает, повторное применение
  /// (и дубли записей) невозможно.
  ///
  /// Best-effort: сбой `rename` только логируется (main уже записан,
  /// данные не потеряны; копия останется видимой).
  Future<void> _markApplied(File corruptFile) async {
    try {
      if (!await corruptFile.exists()) return;
      final ts = formatTimestamp(DateTime.now());
      final base = _baseName();
      var target = File('${_file.parent.path}/$base.applied-$ts.json');
      var suffix = 1;
      while (await target.exists()) {
        target = File('${_file.parent.path}/$base.applied-${ts}_$suffix.json');
        suffix++;
      }
      await corruptFile.rename(target.path);
      debugPrint(
        'DataManager<$fileName>: applied corrupt file -> ${target.path}',
      );
    } catch (e) {
      debugPrint(
        'DataManager<$fileName>: failed to mark corrupt file applied: $e',
      );
    }
  }

  /// Снимок одного файла в `<base>.pre-dismiss-<ts>-<tag>.json`.
  Future<String> _snapshotFile(File source, {required String tag}) async {
    final ts = formatTimestamp(DateTime.now());
    final base = _baseName();
    var target = File('${_file.parent.path}/$base.pre-dismiss-$ts-$tag.json');
    var suffix = 1;
    while (await target.exists()) {
      target = File(
        '${_file.parent.path}/$base.pre-dismiss-${ts}_$suffix-$tag.json',
      );
      suffix++;
    }
    final temp = File('${target.path}.tmp');
    try {
      await temp.writeAsBytes(await source.readAsBytes(), flush: true);
      await temp.rename(target.path);
      return target.path;
    } on FileSystemException catch (e, st) {
      try {
        await temp.delete();
      } catch (_) {}
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'snapshot',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// Снимок main, pending и (если передан) конкретной corrupt-копии перед
  /// необратимой перезаписью. Fail closed: любая ошибка копии — исключение,
  /// вызывающий не трогает данные.
  Future<List<String>> _snapshotBeforeDismiss({File? source}) async {
    final files = <File>[];
    final seen = <String>{};
    void add(File? f) {
      if (f == null) return;
      final key = f.absolute.path;
      if (seen.add(key)) files.add(f);
    }

    if (await _file.exists()) add(_file);
    final pending = _pendingFile();
    if (await pending.exists()) add(pending);
    if (source != null && await source.exists()) add(source);

    final result = <String>[];
    for (final f in files) {
      final name = f.path.split(RegExp(r'[\\/]')).last;
      final tag = name == _file.path.split(RegExp(r'[\\/]')).last
          ? 'main'
          : (name == pending.path.split(RegExp(r'[\\/]')).last
                ? 'pending'
                : 'copy');
      result.add(await _snapshotFile(f, tag: tag));
    }
    return result;
  }

  /// Разрешает карантин без восстановления: пользователь явно
  /// отказывается от данных в карантине.
  ///
  /// Данные не удаляются безвозвратно: до перезаписи main снимаются
  /// main/pending/(source), pending убирается в сторону, а при сбое
  /// возвращается. Для `app_state` — обычный save.
  Future<List<String>> dismissQuarantine({File? source}) =>
      StorageWriteGate.shared.run(
        (lease) => performDismissQuarantine(source: source, lease: lease),
      );

  @override
  Future<List<String>> dismissQuarantineLeased(
    StorageLease lease, {
    File? source,
  }) {
    _checkLease(lease);
    return performDismissQuarantine(source: source, lease: lease);
  }

  @protected
  Future<List<String>> performDismissQuarantine({
    File? source,
    required StorageLease lease,
  }) async {
    await _guardWrite(lease);
    if (!_wasQuarantined) return const [];

    final snapshots = await _snapshotBeforeDismiss(source: source);

    final pending = _pendingFile();
    File? pendingAside;
    if (await pending.exists()) {
      final ts = formatTimestamp(DateTime.now());
      pendingAside = File(
        '${_file.parent.path}/${_baseName()}.pending-dismiss-$ts.json',
      );
      await pending.rename(pendingAside.path);
    }

    final savedEntries = _entries;
    final savedWasQuarantined = _wasQuarantined;
    final savedMainQuarantined = _mainQuarantined;

    _wasQuarantined = false;
    _mainQuarantined = false;
    try {
      await _saveData(forceMain: true);
    } catch (e) {
      _entries = savedEntries;
      _wasQuarantined = savedWasQuarantined;
      _mainQuarantined = savedMainQuarantined;
      if (pendingAside != null) {
        try {
          await pendingAside.rename(pending.path);
        } catch (_) {}
      }
      _hasPendingRecovery = await pending.exists();
      rethrow;
    }
    _hasPendingRecovery = false;
    if (pendingAside != null) {
      try {
        await pendingAside.delete();
      } catch (_) {}
    }
    return snapshots;
  }

  /// Удаляет один файл карантина без потери данных.
  ///
  /// - последняя main-копия leaf: snapshot → dismiss (если нужно) →
  ///   rename в `.resolved-*` (не delete);
  /// - последняя main-копия reference при активном карантине
  ///   (`_mainQuarantined || _wasQuarantined || _hasPendingRecovery`):
  ///   удаление запрещено, копия остаётся;
  /// - последняя main-копия reference при неактивном карантине (main
  ///   валиден, pending нет): rename в `.resolved-*` (не delete) — выход
  ///   из баннера после restore/замены без потери байт;
  /// - last leaf с pending: удаление запрещено до разрешения pending;
  /// - остальные копии: snapshot → delete;
  /// - pending-corrupt: snapshot → delete, main не трогается.
  Future<void> deleteCorruptFile(File f) => StorageWriteGate.shared.run(
    (lease) => performDeleteCorruptFile(f, lease),
  );

  @override
  Future<void> deleteCorruptFileLeased(File f, StorageLease lease) {
    _checkLease(lease);
    return performDeleteCorruptFile(f, lease);
  }

  @protected
  Future<void> performDeleteCorruptFile(File f, StorageLease lease) async {
    await _guardWrite(lease);
    final name = f.path.split(RegExp(r'[\\/]')).last;
    final isMainCopy = name.startsWith('${_baseName()}.corrupt-');

    if (!isMainCopy) {
      await _snapshotFile(f, tag: 'copy');
      if (await f.exists()) await f.delete();
      if (!_mainQuarantined && !_hasPendingRecovery) {
        _wasQuarantined = false;
      }
      return;
    }

    final remaining = await listCorruptFiles();
    // Сравниваем basename, а не полный путь: вызывающий может передать
    // File, собранный с другим разделителем (Windows `\` vs `/`), —
    // это тот же файл в том же каталоге.
    final hasOtherMain = remaining.any(
      (c) =>
          !c.isPendingCorrupt &&
          c.file.path.split(RegExp(r'[\\/]')).last != name,
    );

    if (hasOtherMain) {
      await _snapshotFile(f, tag: 'copy');
      if (await f.exists()) await f.delete();
      return;
    }

    // Последняя main-копия.
    if (isReferenceTable) {
      if (_mainQuarantined || _wasQuarantined || _hasPendingRecovery) {
        throw RepositoryDeleteRefusedException(
          fileName: fileName,
          reason:
              'последняя копия справочника не удаляется; сначала выгрузите её.',
        );
      }
      // Карантин неактивен (main валиден, pending нет): не удаляем, а
      // архивируем в `.resolved-*` — баннер можно закрыть без потери байт.
      await _renameToResolved(f);
      return;
    }
    if (_hasPendingRecovery) {
      throw RepositoryDeleteRefusedException(
        fileName: fileName,
        reason: 'сначала разрешите несохранённые изменения (pending).',
      );
    }

    if (_mainQuarantined || _wasQuarantined) {
      // Приватное ядро напрямую: публичный dismissQuarantine взял бы
      // gate повторно (StateError).
      await performDismissQuarantine(source: f, lease: lease);
    }
    await _renameToResolved(f);
  }

  Future<void> _renameToResolved(File f) async {
    if (!await f.exists()) return;
    final ts = formatTimestamp(DateTime.now());
    final base = _baseName();
    var target = File('${_file.parent.path}/$base.resolved-$ts.json');
    var suffix = 1;
    while (await target.exists()) {
      target = File('${_file.parent.path}/$base.resolved-${ts}_$suffix.json');
      suffix++;
    }
    try {
      await f.rename(target.path);
    } on FileSystemException catch (e, st) {
      throw RepositoryIoException(
        fileName: fileName,
        operation: 'resolved-rename',
        cause: e,
        stackTrace: st,
      );
    }
  }

  /// `<ts>[_N]` из `<prefix><ts>[_N].json`. Невалидный `<ts>` —
  /// `DateTime.fromMillisecondsSinceEpoch(0)`.
  DateTime _parseCorruptTimestamp(String fileName, {required String prefix}) {
    if (!fileName.startsWith(prefix) || !fileName.endsWith('.json')) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }
    var ts = fileName.substring(
      prefix.length,
      fileName.length - 5, // без .json
    );
    // Суффикс `_N` — часть коллизии, к таймстампу не относится.
    final underscore = ts.lastIndexOf('_');
    if (underscore > 0) {
      ts = ts.substring(0, underscore);
    }
    // `YYYY-MM-DDTHH-MM-SS` — разбираем вручную, без промежуточной
    // строки. `String.replaceFirst(RegExp, ...)` НЕ подставляет
    // `$1`-группы (это работает только через `replaceFirstMapped`);
    // `DateTime.tryParse` на literal `$1T$2:$3:$4` даёт null.
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})T(\d{2})-(\d{2})-(\d{2})$')
        .firstMatch(ts);
    if (m == null) return DateTime.fromMillisecondsSinceEpoch(0);
    return DateTime(
      int.parse(m[1]!),
      int.parse(m[2]!),
      int.parse(m[3]!),
      int.parse(m[4]!),
      int.parse(m[5]!),
      int.parse(m[6]!),
    );
  }
}
