import 'base_entry.dart';
import 'base_extend_entry.dart';

/// Промежуточный предок для сущностей, наследующих [BaseEntry] напрямую
/// и привязанных к профилю пользователя.
///
/// Sentinel-значение [profileId] == -1 означает «профиль не задан».
/// Такое состояние допускается только до миграции; после неё
/// у всех записей должен быть валидный id профиля.
///
/// [profileId] — `final`: меняется только через `copyWith` наследника.
abstract class ProfileOwnedEntry extends BaseEntry {
  final int profileId;

  ProfileOwnedEntry({
    required super.id,
    this.profileId = -1,
  });

  @override
  Map<String, dynamic> toMap() => {
        'id': id,
        'profileId': profileId,
      };
}

/// Промежуточный предок для сущностей, наследующих [BaseExtendEntry]
/// и привязанных к профилю пользователя.
///
/// [profileId] — `final`: меняется только через `copyWith` наследника
/// (`WorkoutEntry.copyWith`).
abstract class ProfileOwnedExtendEntry extends BaseExtendEntry {
  final int profileId;

  ProfileOwnedExtendEntry({
    required super.id,
    this.profileId = -1,
    required super.sets,
    required super.reps,
    required super.weight,
    super.targetWeight = 0.0,
    super.intensity = 0,
    super.duration = 0,
    super.comment = '',
  });

  @override
  Map<String, dynamic> toMap() {
    final map = super.toMap();
    map['profileId'] = profileId;
    return map;
  }
}
