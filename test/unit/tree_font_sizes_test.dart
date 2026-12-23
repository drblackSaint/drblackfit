import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/tree_font_sizes.dart';
import 'package:drblackfit/data/settings_entry.dart';

/// Unit-тесты value object `TreeFontSizes`.
///
/// Ключевые риски, которые закрывает файл:
///  * non-finite значение в `settings.json` роняло бы загрузку всей
///    записи настроек (`toInt()` на `Infinity` бросает `UnsupportedError`);
///  * конструктор не клампит — значит нормализация обязана быть на
///    границах (`fromMap`, `AppDataStore.treeFontSizes`);
///  * формулы производных размеров — единственная точка правды.
void main() {
  final standard = TreeFontSizes.standard;

  group('дефолты', () {
    test('standard = 16/14/12/16/14', () {
      expect(standard.year, 16);
      expect(standard.month, 14);
      expect(standard.day, 12);
      expect(standard.entryTitle, 16);
      expect(standard.entryDetails, 14);
    });

    test('конструктор без аргументов повторяет standard', () {
      expect(const TreeFontSizes(), standard);
    });

    test('диапазон ползунков 10..32, производных — 9..34', () {
      expect(TreeFontSizes.minSize, 10);
      expect(TreeFontSizes.maxSize, 32);
    });
  });

  group('toMap/fromMap', () {
    test('round-trip сохраняет все пять полей', () {
      const sizes = TreeFontSizes(
        year: 18,
        month: 15,
        day: 13,
        entryTitle: 17,
        entryDetails: 11,
      );
      expect(TreeFontSizes.fromMap(sizes.toMap()), sizes);
    });

    test('toMap содержит ровно пять ключей', () {
      expect(
        standard.toMap().keys.toSet(),
        {'year', 'month', 'day', 'entryTitle', 'entryDetails'},
      );
    });

    test('fromMap(null) → standard', () {
      expect(TreeFontSizes.fromMap(null), standard);
    });

    test('fromMap(5) → standard без исключения', () {
      expect(TreeFontSizes.fromMap(5), standard);
    });

    test("fromMap('x') → standard без исключения", () {
      expect(TreeFontSizes.fromMap('x'), standard);
    });

    test('fromMap(<String, dynamic>{}) → standard', () {
      expect(TreeFontSizes.fromMap(<String, dynamic>{}), standard);
    });

    test('fromMap([1]) → standard (не Map)', () {
      expect(TreeFontSizes.fromMap([1]), standard);
    });

    test('частичный map → недостающие поля = дефолты ролей', () {
      final sizes = TreeFontSizes.fromMap({'day': 20});
      expect(sizes.day, 20);
      expect(sizes.year, standard.year);
      expect(sizes.month, standard.month);
      expect(sizes.entryTitle, standard.entryTitle);
      expect(sizes.entryDetails, standard.entryDetails);
    });
  });

  group('парсинг значений', () {
    for (final raw in <Object?>[20, 20.0, '20', ' 20 ', '20.0']) {
      test('${raw.runtimeType} $raw → 20', () {
        expect(TreeFontSizes.fromMap({'year': raw}).year, 20);
      });
    }

    for (final raw in <Object?>[20.5, '20.5', 'abc', true, {'x': 1}]) {
      test('${raw.runtimeType} $raw → дефолт роли (16)', () {
        expect(TreeFontSizes.fromMap({'year': raw}).year, 16);
      });
    }

    group('non-finite → дефолт, без throw (регресс K1)', () {
      // `1e999` в JSON декодируется в `double.infinity`.
      final values = <Object?>[
        1e999,
        -1e999,
        '1e999',
        'Infinity',
        '-Infinity',
        'NaN',
        double.infinity,
        double.negativeInfinity,
        double.nan,
      ];
      for (final raw in values) {
        test('$raw', () {
          late TreeFontSizes sizes;
          expect(
            () => sizes = TreeFontSizes.fromMap({'year': raw, 'month': raw}),
            returnsNormally,
          );
          expect(sizes.year, standard.year);
          expect(sizes.month, standard.month);
        });
      }

      test('одно non-finite поле не портит остальные', () {
        final sizes = TreeFontSizes.fromMap({
          'year': double.infinity,
          'month': 22,
          'day': 10,
          'entryTitle': 30,
          'entryDetails': 18,
        });
        expect(sizes.year, 16);
        expect(sizes.month, 22);
        expect(sizes.day, 10);
        expect(sizes.entryTitle, 30);
        expect(sizes.entryDetails, 18);
      });
    });

    group('клампинг на чтении', () {
      test('year: 100 → 32', () {
        expect(TreeFontSizes.fromMap({'year': 100}).year, 32);
      });
      test('year: -5 → 10', () {
        expect(TreeFontSizes.fromMap({'year': -5}).year, 10);
      });
      test("year: '999' → 32", () {
        expect(TreeFontSizes.fromMap({'year': '999'}).year, 32);
      });
    });
  });

  group('normalized()', () {
    test('приводит все значения к 10..32', () {
      const raw = TreeFontSizes(
        year: 100,
        month: 0,
        day: 32,
        entryTitle: 10,
        entryDetails: -1,
      );
      final norm = raw.normalized();
      expect(norm.year, 32);
      expect(norm.month, 10);
      expect(norm.day, 32);
      expect(norm.entryTitle, 10);
      expect(norm.entryDetails, 10);
    });

    test('конструктор сам не клампит (фиксируем факт)', () {
      const raw = TreeFontSizes(year: 100, month: 0);
      expect(raw.year, 100);
      expect(raw.month, 0);
    });

    test('нормализованное значение идемпотентно', () {
      const raw = TreeFontSizes(year: 40, month: 5, day: 20);
      expect(raw.normalized().normalized(), raw.normalized());
    });
  });

  group('производные размеры', () {
    test('дефолтные производные: 11 / 12 / 16 / 14', () {
      expect(standard.daySubtitle, 11);
      expect(standard.entryMeta, 12);
      expect(standard.entryEmphasis, 16);
      expect(standard.trainingDayExerciseTitle, 14);
    });

    test('формулы: day−1, entryDetails−2, entryDetails+2, entryTitle−2', () {
      const sizes = TreeFontSizes(
        day: 20,
        entryTitle: 26,
        entryDetails: 18,
      );
      expect(sizes.daySubtitle, 19);
      expect(sizes.entryMeta, 16);
      expect(sizes.entryEmphasis, 20);
      expect(sizes.trainingDayExerciseTitle, 24);
    });

    test('trainingDayExerciseTitle при entryTitle = 10 → кламп к 9', () {
      expect(const TreeFontSizes(entryTitle: 10).trainingDayExerciseTitle, 9);
    });

    test('entryMeta при entryDetails = 10 → кламп к 9', () {
      expect(const TreeFontSizes(entryDetails: 10).entryMeta, 9);
    });

    test('entryMeta при entryDetails = 9 (сырое) → кламп к 9', () {
      expect(const TreeFontSizes(entryDetails: 9).entryMeta, 9);
    });

    test('daySubtitle при day = 32 → 31', () {
      expect(const TreeFontSizes(day: 32).daySubtitle, 31);
    });

    test('entryEmphasis при entryDetails = 32 → кламп к 34', () {
      expect(const TreeFontSizes(entryDetails: 32).entryEmphasis, 34);
    });

    test('daySubtitle при day = 9 (сырое) → кламп к 9', () {
      expect(const TreeFontSizes(day: 9).daySubtitle, 9);
    });
  });

  group('copyWith', () {
    test('без аргументов эквивалентен исходному (по toMap)', () {
      const sizes = TreeFontSizes(year: 20, month: 18, day: 16);
      expect(sizes.copyWith().toMap(), sizes.toMap());
    });

    test('copyWith(year: 20) меняет только год', () {
      final copy = standard.copyWith(year: 20);
      expect(copy.year, 20);
      expect(copy.month, standard.month);
      expect(copy.day, standard.day);
      expect(copy.entryTitle, standard.entryTitle);
      expect(copy.entryDetails, standard.entryDetails);
    });

    test('copyWith не мутирует исходный', () {
      final copy = standard.copyWith(day: 30);
      expect(standard.day, 12);
      expect(copy.day, 30);
    });
  });

  group('== / hashCode', () {
    test('равные значения равны и имеют одинаковый hash', () {
      const a = TreeFontSizes(year: 20, month: 18);
      const b = TreeFontSizes(year: 20, month: 18);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
    });

    test('разные значения не равны', () {
      expect(
        const TreeFontSizes(year: 20),
        isNot(const TreeFontSizes(year: 21)),
      );
    });

    test('любое поле участвует в равенстве', () {
      final base = const TreeFontSizes(
        year: 11,
        month: 12,
        day: 13,
        entryTitle: 14,
        entryDetails: 15,
      );
      final variants = [
        base.copyWith(year: 21),
        base.copyWith(month: 22),
        base.copyWith(day: 23),
        base.copyWith(entryTitle: 24),
        base.copyWith(entryDetails: 25),
      ];
      for (final v in variants) {
        expect(v, isNot(base));
      }
    });

    test('standard == TreeFontSizes.standard', () {
      expect(standard, TreeFontSizes.standard);
    });
  });

  group('интеграция с SettingsEntry', () {
    test('toMap содержит вложенный treeFontSizes с пятью ключами', () {
      final map = SettingsEntry(id: 1).toMap();
      expect(map['treeFontSizes'], isA<Map<String, dynamic>>());
      expect((map['treeFontSizes'] as Map).keys.toSet(), {
        'year',
        'month',
        'day',
        'entryTitle',
        'entryDetails',
      });
    });

    test('fromMap без treeFontSizes → стандарт', () {
      final s = SettingsEntry.fromMap({'id': 1});
      expect(s.treeFontSizes, TreeFontSizes.standard);
    });

    test('copyWith(treeFontSizes:) меняет поле и не трогает остальные', () {
      final s = SettingsEntry(id: 1, weight: 80.0, defaultSets: 5);
      final updated = s.copyWith(
        treeFontSizes: const TreeFontSizes(year: 24, day: 20),
      );
      expect(updated.treeFontSizes.year, 24);
      expect(updated.treeFontSizes.day, 20);
      expect(updated.weight, 80.0);
      expect(updated.defaultSets, 5);
      // остальные ключи toMap не изменились
      final before = Map<String, dynamic>.of(s.toMap())
        ..remove('treeFontSizes');
      final after = Map<String, dynamic>.of(updated.toMap())
        ..remove('treeFontSizes');
      expect(after, before);
    });

    test('copyWith() без аргументов не меняет toMap', () {
      final s = SettingsEntry(
        id: 3,
        profileId: 2,
        treeFontSizes: const TreeFontSizes(month: 22),
      );
      expect(s.copyWith().toMap(), s.toMap());
    });

    test('round-trip SettingsEntry сохраняет размеры', () {
      final s = SettingsEntry(
        id: 1,
        profileId: 7,
        treeFontSizes: const TreeFontSizes(
          year: 20,
          month: 18,
          day: 16,
          entryTitle: 22,
          entryDetails: 12,
        ),
      );
      expect(SettingsEntry.fromMap(s.toMap()).treeFontSizes, s.treeFontSizes);
    });
  });
}
