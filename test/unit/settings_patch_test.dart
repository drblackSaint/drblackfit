import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/settings_entry.dart';
import 'package:drblackfit/data/settings_patch.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';

/// Тесты value object `SettingsPatch`.
///
/// Главный из них — guard-тест `fromEntry` (§ 3.4 плана): он перечисляет
/// **все 17 редактируемых полей** `SettingsEntry` в явной фикстуре и
/// применяет патч к «грязной» базе. Без рефлексии тест не найдёт новое
/// поле сам: правило «добавил поле в `SettingsEntry` — обнови фикстуру,
/// `fromEntry`, `applyTo` и патч `SettingsScreen`» держится дисциплиной
/// (см. `03-data-model.md § SettingsPatch`).
void main() {
  /// Редактируемые поля записи: `toMap()` без `id`/`profileId` и без
  /// внутренних флагов `workoutTips*` (их пишут только `mark*`).
  Map<String, dynamic> editable(SettingsEntry e) =>
      Map<String, dynamic>.of(e.toMap())
        ..remove('id')
        ..remove('profileId')
        ..remove('workoutTipsDoubleTapSeen')
        ..remove('workoutTipsLongPressSeen');

  /// Фикстура: **все** редактируемые поля в не-дефолтном значении,
  /// nullable-поля — непустые.
  SettingsEntry fullEntry() => SettingsEntry(
    id: 7,
    profileId: 3,
    gender: 'male',
    age: 30,
    weight: 80.5,
    height: 180.0,
    showWeight: false,
    showSets: true,
    showReps: true,
    showTonnage: true,
    showOneRM: true,
    showFiveRM: true,
    defaultSets: 5,
    defaultReps: 8,
    themeMode: 'dark',
    restDurationSeconds: 120,
    trackSetsProgress: true,
    autoStartRestTimer: true,
    treeFontSizes: const TreeFontSizes(
      year: 24,
      month: 20,
      day: 18,
      entryTitle: 24,
      entryDetails: 16,
    ),
  );

  /// «Грязная» база: значения, отличные и от дефолтов, и от фикстуры.
  /// Нужна, чтобы забытая проводка `clearX`/поля не прошла незамеченной
  /// (на `SettingsEntry(id: 0)` nullable-поля уже `null`).
  SettingsEntry dirtyBase() => SettingsEntry(
    id: 1,
    profileId: 9,
    gender: 'female',
    age: 45,
    weight: 60.0,
    height: 165.0,
    showWeight: true,
    showSets: false,
    showReps: false,
    showTonnage: false,
    showOneRM: false,
    showFiveRM: false,
    defaultSets: 2,
    defaultReps: 20,
    themeMode: 'light',
    restDurationSeconds: 45,
    trackSetsProgress: false,
    autoStartRestTimer: false,
    treeFontSizes: const TreeFontSizes(
      year: 10,
      month: 10,
      day: 10,
      entryTitle: 10,
      entryDetails: 10,
    ),
  );

  group('applyTo', () {
    test('пустой патч сохраняет все поля базы', () {
      final base = dirtyBase();
      expect(editable(const SettingsPatch().applyTo(base)), editable(base));
    });

    test(
      'пустой патч на SettingsEntry(id: 0) не меняет поля (seed-семантика)',
      () {
        final base = SettingsEntry(id: 0);
        expect(editable(const SettingsPatch().applyTo(base)), editable(base));
      },
    );

    // Табличный тест: каждое поле патча по отдельности. Ожидание задаётся
    // явными значениями (не через `copyWith`), чтобы поймать путаницу
    // параметров в проводке `applyTo`.
    final cases = <String, (SettingsPatch, String, Object?)>{
      'gender': (const SettingsPatch(gender: 'male'), 'gender', 'male'),
      'age': (const SettingsPatch(age: 30), 'age', 30),
      'weight': (const SettingsPatch(weight: 80.5), 'weightKg', 80.5),
      'height': (const SettingsPatch(height: 180.0), 'height', 180.0),
      'showWeight': (
        const SettingsPatch(showWeight: false),
        'showWeight',
        false,
      ),
      'showSets': (const SettingsPatch(showSets: true), 'showSets', true),
      'showReps': (const SettingsPatch(showReps: true), 'showReps', true),
      'showTonnage': (
        const SettingsPatch(showTonnage: true),
        'showTonnage',
        true,
      ),
      'showOneRM': (const SettingsPatch(showOneRM: true), 'showOneRM', true),
      'showFiveRM': (const SettingsPatch(showFiveRM: true), 'showFiveRM', true),
      'defaultSets': (const SettingsPatch(defaultSets: 5), 'defaultSets', 5),
      'defaultReps': (const SettingsPatch(defaultReps: 8), 'defaultReps', 8),
      'themeMode': (
        const SettingsPatch(themeMode: 'dark'),
        'themeMode',
        'dark',
      ),
      'restDurationSeconds': (
        const SettingsPatch(restDurationSeconds: 120),
        'restDurationSeconds',
        120,
      ),
      'trackSetsProgress': (
        const SettingsPatch(trackSetsProgress: true),
        'trackSetsProgress',
        true,
      ),
      'autoStartRestTimer': (
        const SettingsPatch(autoStartRestTimer: true),
        'autoStartRestTimer',
        true,
      ),
      'treeFontSizes': (
        const SettingsPatch(treeFontSizes: TreeFontSizes(day: 22)),
        'treeFontSizes',
        const TreeFontSizes(day: 22).toMap(),
      ),
    };

    test('таблица покрывает все 17 редактируемых полей', () {
      // Значений в фикстуре столько же, сколько мест в `fromEntry`.
      expect(cases.length, 17);
    });

    for (final entry in cases.entries) {
      test('применяет только ${entry.key}, остальное сохраняет', () {
        final (patch, key, value) = entry.value;
        final base = dirtyBase();
        final expected = editable(base)..[key] = value;
        expect(editable(patch.applyTo(base)), expected);
      });
    }

    test('clearGender/clearAge/clearWeight/clearHeight очищают поле', () {
      final base = dirtyBase();
      expect(
        editable(
          const SettingsPatch(clearGender: true).applyTo(base),
        )['gender'],
        isNull,
      );
      expect(
        editable(const SettingsPatch(clearAge: true).applyTo(base))['age'],
        isNull,
      );
      expect(
        editable(
          const SettingsPatch(clearWeight: true).applyTo(base),
        )['weightKg'],
        isNull,
      );
      expect(
        editable(
          const SettingsPatch(clearHeight: true).applyTo(base),
        )['height'],
        isNull,
      );
    });

    test('clear-флаг не трогает остальные nullable-поля', () {
      final base = dirtyBase();
      final result = const SettingsPatch(clearWeight: true).applyTo(base);
      expect(result.weight, isNull);
      expect(result.gender, base.gender);
      expect(result.age, base.age);
      expect(result.height, base.height);
    });

    test('null без clear-флага не стирает значение базы', () {
      final base = dirtyBase();
      final result = const SettingsPatch(
        gender: null,
        weight: null,
      ).applyTo(base);
      expect(result.gender, 'female');
      expect(result.weight, 60.0);
    });

    test('clearX побеждает значение в том же патче (контракт copyWith)', () {
      final base = dirtyBase();
      final result = const SettingsPatch(
        weight: 99.0,
        clearWeight: true,
      ).applyTo(base);
      expect(result.weight, isNull);
    });

    test('не меняет флаги workoutTips* базы (их в патче нет)', () {
      final base = dirtyBase().copyWith(
        workoutTipsDoubleTapSeen: true,
        workoutTipsLongPressSeen: true,
      );
      final result = const SettingsPatch(weight: 85.0).applyTo(base);
      expect(result.workoutTipsDoubleTapSeen, isTrue);
      expect(result.workoutTipsLongPressSeen, isTrue);
    });
  });

  group('merge', () {
    test('other задаёт поле — побеждает other', () {
      final merged = const SettingsPatch(
        age: 30,
      ).merge(const SettingsPatch(age: 40, themeMode: 'dark'));
      final result = merged.applyTo(dirtyBase());
      expect(result.age, 40);
      expect(result.themeMode, 'dark');
    });

    test('other не задаёт поле — сохраняется базовое', () {
      final merged = const SettingsPatch(
        age: 30,
      ).merge(const SettingsPatch(themeMode: 'dark'));
      final result = merged.applyTo(dirtyBase());
      expect(result.age, 30);
      expect(result.themeMode, 'dark');
    });

    test('clearAge в other очищает значение', () {
      final merged = const SettingsPatch(
        age: 30,
      ).merge(const SettingsPatch(clearAge: true));
      expect(merged.applyTo(dirtyBase()).age, isNull);
    });

    test('age в other снимает прежний clearAge', () {
      final merged = const SettingsPatch(
        clearAge: true,
      ).merge(const SettingsPatch(age: 50));
      expect(merged.applyTo(dirtyBase()).age, 50);
    });

    test('treeFontSizes из other побеждает целиком', () {
      final merged = const SettingsPatch(
        treeFontSizes: TreeFontSizes(year: 20),
      ).merge(const SettingsPatch(treeFontSizes: TreeFontSizes(day: 28)));
      final sizes = merged.applyTo(dirtyBase()).treeFontSizes;
      expect(sizes.day, 28);
      expect(sizes.year, TreeFontSizes.standard.year);
    });

    test('other без show* не трогает базовые show*', () {
      final merged = const SettingsPatch(
        showWeight: false,
      ).merge(const SettingsPatch(age: 40));
      final result = merged.applyTo(dirtyBase());
      expect(result.showWeight, isFalse);
      expect(result.age, 40);
    });

    test('withoutThemeMode сохраняет все поля, кроме темы', () {
      final entry = fullEntry();
      final result = SettingsPatch.fromEntry(
        entry,
      ).withoutThemeMode().applyTo(dirtyBase());
      expect(result.themeMode, dirtyBase().themeMode);
      final expected = editable(entry)..['themeMode'] = dirtyBase().themeMode;
      expect(editable(result), expected);
    });

    test('isEmpty: пустой true, с полем/clear — false', () {
      expect(const SettingsPatch().isEmpty, isTrue);
      expect(const SettingsPatch(age: 0).isEmpty, isFalse);
      expect(const SettingsPatch(clearAge: true).isEmpty, isFalse);
    });
  });

  group('fromEntry', () {
    test('guard: все редактируемые поля переносятся на грязную базу', () {
      final entry = fullEntry();
      final result = SettingsPatch.fromEntry(entry).applyTo(dirtyBase());

      // `id`/`profileId` намеренно не переносятся — их назначает store.
      expect(editable(result), editable(entry));
      expect(result.id, dirtyBase().id);
      expect(result.profileId, dirtyBase().profileId);
    });

    test(
      'guard: фикстура действительно не-дефолтная (иначе тест вакуумный)',
      () {
        final entry = fullEntry();
        final defaults = SettingsEntry(id: 0);
        expect(editable(entry), isNot(editable(defaults)));
        // Каждое nullable-поле непустое — иначе clear-ветка не проверяется.
        expect(entry.gender, isNotNull);
        expect(entry.age, isNotNull);
        expect(entry.weight, isNotNull);
        expect(entry.height, isNotNull);
      },
    );

    test('null-поля ставят соответствующие clear-флаги', () {
      final patch = SettingsPatch.fromEntry(SettingsEntry(id: 0));
      expect(patch.clearGender, isTrue);
      expect(patch.clearAge, isTrue);
      expect(patch.clearWeight, isTrue);
      expect(patch.clearHeight, isTrue);
      expect(patch.gender, isNull);
      expect(patch.age, isNull);
      expect(patch.weight, isNull);
      expect(patch.height, isNull);
      // Непустые non-nullable поля переносятся как есть.
      expect(patch.defaultSets, 3);
      expect(patch.defaultReps, 12);
    });

    test('null-поля очищают грязную базу', () {
      final patch = SettingsPatch.fromEntry(SettingsEntry(id: 0));
      final result = patch.applyTo(dirtyBase());
      expect(result.gender, isNull);
      expect(result.age, isNull);
      expect(result.weight, isNull);
      expect(result.height, isNull);
    });
  });
}
