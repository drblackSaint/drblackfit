import '../../../data/profile_entry.dart';
import '../../../repositories/app_data_store.dart';
import '../csv_helpers.dart';
import '../sheet_entity.dart';

/// Секция `profiles` — **только экспорт** активного профиля.
///
/// CSV: `id; name; icon_path`.
///
/// Импорт игнорируется (`DataImporter` пропускает секцию целиком, см.
/// план §6.5). `validateRow` возвращает пусто, `fromRow` бросает
/// [UnimplementedError] — если кто-то случайно вызовет, получит явную
/// ошибку, а не молчаливое поведение.
class ProfileSheet extends SheetEntity<ProfileEntry> {
  @override
  String get sectionName => 'profiles';

  @override
  int get importOrder => 25;

  @override
  List<String> get headers => const ['id', 'name', 'icon_path'];

  @override
  List<ProfileEntry> getEntries(AppDataStore store) {
    final current = store.currentProfile;
    return current == null ? const [] : [current];
  }

  @override
  List<String> toRow(ProfileEntry entry, SheetResolveContext ctx) => [
        csvFormatInt(entry.id),
        entry.name,
        entry.iconPath ?? '',
      ];

  @override
  List<ImportError> validateRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) =>
      const []; // export-only; импорт пропускается целиком

  @override
  ProfileEntry fromRow(
    Map<String, String> row,
    SheetResolveContext ctx,
    int rowNumber,
  ) {
    throw UnimplementedError(
      'ProfileSheet is export-only: import of profiles.csv is not supported',
    );
  }
}