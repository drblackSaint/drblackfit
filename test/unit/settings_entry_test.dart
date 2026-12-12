import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/settings_entry.dart';

void main() {
  group('SettingsEntry', () {
    test('fromJson с полным комментарием', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
        'iconPath': 'user_icon.png',
        'showWeight': true,
        'showSets': true,
        'showReps': true,
        'showTonnage': true,
        'showOneRM': true,
        'showFiveRM': true,
      };

      final settings = SettingsEntry.fromMap(settingsMap);

      expect(settings.id, equals(1));
      expect(settings.gender, equals('male'));
      expect(settings.age, equals(30));
      expect(settings.weight, equals(80.0));
      expect(settings.height, equals(180.0));
      expect(settings.showWeight, equals(true));
      expect(settings.showSets, equals(true));
      expect(settings.showReps, equals(true));
      expect(settings.showTonnage, equals(true));
      expect(settings.showOneRM, equals(true));
      expect(settings.showFiveRM, equals(true));
    });

    test('fromJson без опциональных полей', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        // отсутствуют поля gender, age, weight, height, iconPath
        'showWeight': true,
        'showSets': false,
        'showReps': false,
        'showTonnage': false,
        'showOneRM': false,
        'showFiveRM': false,
      };

      final settings = SettingsEntry.fromMap(settingsMap);

      expect(settings.id, equals(1));
      // все поля должны иметь значения по умолчанию (null для опциональных)
      expect(settings.gender, isNull);
      expect(settings.age, isNull);
      expect(settings.weight, isNull);
      expect(settings.height, isNull);
      expect(settings.showWeight, equals(true));   // default true
      expect(settings.showSets, equals(false));    // default false
      expect(settings.showReps, equals(false));
      expect(settings.showTonnage, equals(false));
      expect(settings.showOneRM, equals(false));
      expect(settings.showFiveRM, equals(false));
    });

    test('toMap возвращает корректную map с weightKg', () {
      final settings = SettingsEntry(
        id: 1,
        profileId: 42,          // заодно проверяем новое поле
        gender: 'male',
        age: 30,
        weight: 80.0,
        height: 180.0,
        showWeight: true,
        showSets: false,
        showReps: false,
        showTonnage: false,
        showOneRM: false,
        showFiveRM: false,
      );

      final map = settings.toMap();

      expect(map['id'], equals(1));
      expect(map['profileId'], equals(42));
      expect(map['gender'], equals('male'));
      expect(map['age'], equals(30));
      expect(map['weightKg'], equals(80.0));
      expect(map['height'], equals(180.0));
      expect(map.containsKey('iconPath'), isFalse);   // deprecated, не пишется
      expect(map['showWeight'], equals(true));
      expect(map['showSets'], equals(false));
      expect(map['showReps'], equals(false));
      expect(map['showTonnage'], equals(false));
      expect(map['showOneRM'], equals(false));
      expect(map['showFiveRM'], equals(false));
    });

    test('edge case: null gender remains null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': null,
        'weightKg': 80.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.gender, isNull);
    });

    test('edge case: null age remains null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'age': null,
        'weightKg': 80.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.age, isNull);
    });

    test('edge case: null weight remains null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'age': 30,
        'weightKg': null,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.weight, isNull);
    });

    test('edge case: null height remains null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'age': 30,
        'weightKg': 80.0,
        'height': null,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.height, isNull);
    });

    test('edge case: missing gender defaults to null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.gender, isNull);
    });

    test('edge case: missing age defaults to null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.age, isNull);
    });

    test('edge case: missing weight defaults to null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.weight, isNull);
    });

    test('edge case: missing height defaults to null', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.height, isNull);
    });

    test('edge case: missing showWeight defaults to true', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
        'showSets': false,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.showWeight, equals(true));
    });

    test('edge case: missing showSets defaults to false', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.showSets, equals(false));
    });

    test('edge case: missing showReps defaults to false', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.showReps, equals(false));
    });

    test('edge case: missing showTonnage defaults to false', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.showTonnage, equals(false));
    });

    test('edge case: missing showOneRM defaults to false', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.showOneRM, equals(false));
    });

    test('edge case: missing showFiveRM defaults to false', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 180.0,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.showFiveRM, equals(false));
    });

    test('edge case: numeric weight converts to double', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 85,
        'height': 180,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.weight, equals(85.0));
    });

    test('edge case: numeric height converts to double', () {
      final settingsMap = <String, dynamic>{
        'id': 1,
        'gender': 'male',
        'age': 30,
        'weightKg': 80.0,
        'height': 175,
      };

      final settings = SettingsEntry.fromMap(settingsMap);
      expect(settings.height, equals(175.0));
    });

       test('profileId default is -1', () {
      final s = SettingsEntry(id: 1);
      expect(s.profileId, -1);
    });

    test('profileId round-trip через toMap/fromMap', () {
      final s = SettingsEntry(
        id: 1,
        profileId: 42,
        gender: 'male',
        age: 30,
        weight: 80.0,
        height: 180.0,
        defaultSets: 4,
        defaultReps: 8,
      );
      final map = s.toMap();

      expect(map['profileId'], 42);
      expect(map['id'], 1);
      expect(map['gender'], 'male');
      expect(map['defaultSets'], 4);

      final restored = SettingsEntry.fromMap(map);
      expect(restored.profileId, 42);
      expect(restored.defaultSets, 4);
    });

    test('fromMap без profileId даёт -1', () {
      final restored = SettingsEntry.fromMap({
        'id': 1,
        'gender': 'male',
      });
      expect(restored.profileId, -1);
    });

   test('workoutTipsDoubleTapSeen по умолчанию false', () {
      final s = SettingsEntry(id: 1);
      expect(s.workoutTipsDoubleTapSeen, isFalse);
    });

    test('workoutTipsLongPressSeen по умолчанию false', () {
      final s = SettingsEntry(id: 1);
      expect(s.workoutTipsLongPressSeen, isFalse);
    });

    test('toMap содержит флаги подсказок', () {
      final s = SettingsEntry(
        id: 1,
        workoutTipsDoubleTapSeen: true,
        workoutTipsLongPressSeen: true,
      );
      final map = s.toMap();
      expect(map['workoutTipsDoubleTapSeen'], isTrue);
      expect(map['workoutTipsLongPressSeen'], isTrue);
    });

    test('fromMap без флагов даёт false для обоих', () {
      final restored = SettingsEntry.fromMap({
        'id': 1,
        'gender': 'male',
      });
      expect(restored.workoutTipsDoubleTapSeen, isFalse);
      expect(restored.workoutTipsLongPressSeen, isFalse);
    });

    test('round-trip с флагами подсказок', () {
      final original = SettingsEntry(
        id: 1,
        profileId: 5,
        workoutTipsDoubleTapSeen: true,
        workoutTipsLongPressSeen: true,
      );
      final restored = SettingsEntry.fromMap(original.toMap());
      expect(restored.workoutTipsDoubleTapSeen, isTrue);
      expect(restored.workoutTipsLongPressSeen, isTrue);
    });

    test('fromMap с одним флагом сохраняет состояние обоих', () {
      final restored = SettingsEntry.fromMap({
        'id': 1,
        'workoutTipsDoubleTapSeen': true,
      });
      expect(restored.workoutTipsDoubleTapSeen, isTrue);
      expect(restored.workoutTipsLongPressSeen, isFalse);
    });
  });

    test('restDurationSeconds по умолчанию 90', () {
      expect(SettingsEntry(id: 1).restDurationSeconds, 90);
    });

    test('toMap содержит restDurationSeconds', () {
      final s = SettingsEntry(id: 1, restDurationSeconds: 120);
      expect(s.toMap()['restDurationSeconds'], 120);
    });

    test('fromMap без поля → 90', () {
      final s = SettingsEntry.fromMap({'id': 1});
      expect(s.restDurationSeconds, 90);
    });

    test('fromMap с полем → значение сохранено', () {
      final s = SettingsEntry.fromMap({
        'id': 1,
        'restDurationSeconds': 180,
      });
      expect(s.restDurationSeconds, 180);
    });

    test('round-trip restDurationSeconds', () {
      final original = SettingsEntry(id: 1, restDurationSeconds: 60);
      final restored = SettingsEntry.fromMap(original.toMap());
      expect(restored.restDurationSeconds, 60);
    });

    test('copyWith restDurationSeconds', () {
      final s = SettingsEntry(id: 1, restDurationSeconds: 60);
      final updated = s.copyWith(restDurationSeconds: 120);
      expect(updated.restDurationSeconds, 120);
      expect(s.restDurationSeconds, 60); // исходный не меняется
    });  

  group('SettingsEntry.copyWith', () {
    test('сохраняет unspecified поля', () {
      final e = SettingsEntry(id: 1, gender: 'male', age: 30, weight: 80.0);
      final copy = e.copyWith(weight: 85.0);
      expect(copy.gender, 'male');
      expect(copy.age, 30);
      expect(copy.weight, 85.0);
      expect(copy.id, 1);
    });

    test('устанавливает указанные поля', () {
      final copy = SettingsEntry(id: 1).copyWith(
        themeMode: 'dark',
        restDurationSeconds: 120,
      );
      expect(copy.themeMode, 'dark');
      expect(copy.restDurationSeconds, 120);
    });

    test('clearWeight обнуляет weight', () {
      final e = SettingsEntry(id: 1, weight: 80.0);
      expect(e.copyWith(clearWeight: true).weight, isNull);
    });

    test('clearAge обнуляет age', () {
      final e = SettingsEntry(id: 1, age: 30);
      expect(e.copyWith(clearAge: true).age, isNull);
    });

    test('clearHeight обнуляет height', () {
      final e = SettingsEntry(id: 1, height: 180.0);
      expect(e.copyWith(clearHeight: true).height, isNull);
    });

    test('clearGender обнуляет gender', () {
      final e = SettingsEntry(id: 1, gender: 'male');
      expect(e.copyWith(clearGender: true).gender, isNull);
    });

    test('copyWith без аргументов возвращает эквивалент (все поля)', () {
      final e = SettingsEntry(
        id: 5,
        profileId: 2,
        gender: 'female',
        age: 25,
        weight: 60.0,
        height: 165.0,
        showWeight: true,
        showSets: true,
        showReps: true,
        showTonnage: true,
        showOneRM: true,
        showFiveRM: true,
        defaultSets: 4,
        defaultReps: 8,
        workoutTipsDoubleTapSeen: true,
        workoutTipsLongPressSeen: true,
        themeMode: 'dark',
        restDurationSeconds: 120,
        trackSetsProgress: true,
        autoStartRestTimer: true,
      );
      expect(e.copyWith().toMap(), e.toMap());
    });
  });

  group('SettingsEntry: выполнение по подходам', () {
    test('оба флага по умолчанию false', () {
      final s = SettingsEntry(id: 1);
      expect(s.trackSetsProgress, isFalse);
      expect(s.autoStartRestTimer, isFalse);
    });

    test('toMap содержит оба флага', () {
      final map = SettingsEntry(
        id: 1,
        trackSetsProgress: true,
        autoStartRestTimer: true,
      ).toMap();
      expect(map['trackSetsProgress'], isTrue);
      expect(map['autoStartRestTimer'], isTrue);
    });

    test('fromMap старых JSON (без полей) → false', () {
      final s = SettingsEntry.fromMap({
        'id': 1,
        'restDurationSeconds': 120,
        'themeMode': 'dark',
      });
      expect(s.trackSetsProgress, isFalse);
      expect(s.autoStartRestTimer, isFalse);
      // Остальные поля читаются как раньше.
      expect(s.restDurationSeconds, 120);
      expect(s.themeMode, 'dark');
    });

    test('fromMap с полями → значения сохранены', () {
      final s = SettingsEntry.fromMap({
        'id': 1,
        'trackSetsProgress': true,
        'autoStartRestTimer': true,
      });
      expect(s.trackSetsProgress, isTrue);
      expect(s.autoStartRestTimer, isTrue);
    });

    test('copyWith меняет только указанный флаг', () {
      final s = SettingsEntry(
        id: 1,
        trackSetsProgress: true,
        autoStartRestTimer: true,
      );
      final onlyB = s.copyWith(autoStartRestTimer: false);
      expect(onlyB.trackSetsProgress, isTrue);
      expect(onlyB.autoStartRestTimer, isFalse);

      final onlyA = s.copyWith(trackSetsProgress: false);
      expect(onlyA.trackSetsProgress, isFalse);
      expect(onlyA.autoStartRestTimer, isTrue, reason: 'B не сбрасывается в B off');
    });

    test('round-trip обоих флагов', () {
      final original = SettingsEntry(
        id: 1,
        profileId: 7,
        trackSetsProgress: true,
        autoStartRestTimer: true,
      );
      final restored = SettingsEntry.fromMap(original.toMap());
      expect(restored.trackSetsProgress, isTrue);
      expect(restored.autoStartRestTimer, isTrue);
    });

    test('guard: набор ключей toMap зафиксирован', () {
      // Новое поле настроек обязано попасть в toMap/fromMap/copyWith —
      // и в этот список (см. `08-testing.md § guard-тесты`).
      expect(SettingsEntry(id: 1).toMap().keys.toSet(), {
        'id',
        'profileId',
        'gender',
        'age',
        'weightKg',
        'height',
        'showWeight',
        'showSets',
        'showReps',
        'showTonnage',
        'showOneRM',
        'showFiveRM',
        'defaultSets',
        'defaultReps',
        'workoutTipsDoubleTapSeen',
        'workoutTipsLongPressSeen',
        'themeMode',
        'restDurationSeconds',
        'trackSetsProgress',
        'autoStartRestTimer',
        'treeFontSizes',
      });
    });
  });
}
