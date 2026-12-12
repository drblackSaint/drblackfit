import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/app_state.dart';

void main() {
  group('AppState', () {
    test('значения по умолчанию: id=0, currentProfileId=0', () {
      final s = AppState(id: 0);
      expect(s.id, 0);
      expect(s.currentProfileId, 0);
    });

    test('toMap возвращает корректную карту', () {
      final s = AppState(id: 0, currentProfileId: 42);
      final map = s.toMap();

      expect(map['id'], 0);
      expect(map['currentProfileId'], 42);
    });

    test('fromMap читает currentProfileId', () {
      final s = AppState.fromMap({
        'id': 0,
        'currentProfileId': 42,
      });
      expect(s.id, 0);
      expect(s.currentProfileId, 42);
    });

    test('fromMap без currentProfileId даёт 0', () {
      final s = AppState.fromMap({'id': 0});
      expect(s.currentProfileId, 0);
    });

    test('fromMap с null currentProfileId даёт 0', () {
      final s = AppState.fromMap({'id': 0, 'currentProfileId': null});
      expect(s.currentProfileId, 0);
    });

    test('fromMap без id даёт 0', () {
      final s = AppState.fromMap(<String, dynamic>{});
      expect(s.id, 0);
      expect(s.currentProfileId, 0);
    });

    test('round-trip через toMap/fromMap', () {
      final original = AppState(id: 0, currentProfileId: 7);
      final restored = AppState.fromMap(original.toMap());
      expect(restored.currentProfileId, 7);
    });

    test('copyWith меняет currentProfileId', () {
      final s = AppState(id: 0, currentProfileId: 1);
      final c = s.copyWith(currentProfileId: 5);
      expect(c.id, 0);
      expect(c.currentProfileId, 5);
    });

    test('copyWith без аргументов сохраняет значения', () {
      final s = AppState(id: 0, currentProfileId: 3);
      final c = s.copyWith();
      expect(c.currentProfileId, 3);
    });
  });

  group('schemaVersion', () {
    test('дефолт — 0 (для старых файлов)', () {
      final state = AppState(id: 1, currentProfileId: 5);
      expect(state.schemaVersion, 0);
    });

    test('toMap/fromMap сохраняет schemaVersion', () {
      final state = AppState(
        id: 1,
        currentProfileId: 5,
        schemaVersion: 7,
      );
      final restored = AppState.fromMap(state.toMap());
      expect(restored.schemaVersion, 7);
      expect(restored.currentProfileId, 5);
    });

    test('fromMap без schemaVersion — 0', () {
      final restored = AppState.fromMap({
        'id': 1,
        'currentProfileId': 5,
      });
      expect(restored.schemaVersion, 0);
    });

    test('copyWith сохраняет schemaVersion, если не передан', () {
      final state = AppState(
        id: 1,
        currentProfileId: 5,
        schemaVersion: 7,
      );
      final copied = state.copyWith(currentProfileId: 10);
      expect(copied.schemaVersion, 7);
      expect(copied.currentProfileId, 10);
    });

    test('copyWith заменяет schemaVersion', () {
      final state = AppState(
        id: 1,
        currentProfileId: 5,
        schemaVersion: 3,
      );
      final copied = state.copyWith(schemaVersion: 5);
      expect(copied.schemaVersion, 5);
    });

    test('currentSchemaVersion — константа', () {
      expect(AppState.currentSchemaVersion, greaterThan(0));
    });
  });

}