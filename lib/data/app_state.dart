import 'base_entry.dart';
import 'json_helpers.dart';

/// Глобальное состояние приложения, не привязанное к профилю.
class AppState extends BaseEntry {
  /// Версия схемы данных. Инкрементируется, когда набор миграций
  /// в AppDataStore расширяется. Если `schemaVersion == currentSchemaVersion`,
  /// `init()` пропускает миграции. `reloadAll()` всё равно прогоняет их
  /// принудительно (после restore, в тестах).
  static const int currentSchemaVersion = 1;

  /// id профиля, который сейчас активен.
  /// 0 — «не выбран» (например, до первого запуска).
  int currentProfileId;

  /// Версия схемы данных, применённая к текущему файлу.
  /// Для старых файлов (где поля не было) — `0` через `fromMap`.
  int schemaVersion;

  AppState({
    required super.id,
    this.currentProfileId = 0,
    this.schemaVersion = 0,
  });

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'currentProfileId': currentProfileId,
        'schemaVersion': schemaVersion,
      };

  factory AppState.fromMap(Map<String, dynamic> map) => AppState(
        id: int.tryParse(map['id']?.toString() ?? '') ?? 0,
        currentProfileId: asIntOr(
          map['currentProfileId'], 0,
          field: 'currentProfileId',
        ),
        schemaVersion: asIntOr(
          map['schemaVersion'], 0,
          field: 'schemaVersion',
        ),
      );

  AppState copyWith({
    int? id,
    int? currentProfileId,
    int? schemaVersion,
  }) =>
      AppState(
        id: id ?? this.id,
        currentProfileId: currentProfileId ?? this.currentProfileId,
        schemaVersion: schemaVersion ?? this.schemaVersion,
      );
}