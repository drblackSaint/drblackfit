import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/data/profile_entry.dart';

void main() {
  group('ProfileEntry', () {
    test('fromMap нормализует Android-путь до имени файла', () {
      final entry = ProfileEntry.fromMap({
        'id': 1,
        'name': 'Test',
        'iconPath': '/data/user/0/ru.drblack.drblackfit/app_flutter/icons/icon_1789828844490.png',
      });
      expect(entry.iconPath, 'icon_1789828844490.png');
    });

    test('fromMap нормализует Windows-путь до имени файла', () {
      final entry = ProfileEntry.fromMap({
        'id': 1,
        'name': 'Test',
        'iconPath': r'C:\Users\User\Documents\icons\icon_1789828844490.png',
      });
      expect(entry.iconPath, 'icon_1789828844490.png');
    });

    test('fromMap оставляет имя файла как есть', () {
      final entry = ProfileEntry.fromMap({
        'id': 1,
        'name': 'Test',
        'iconPath': 'icon_1789828844490.png',
      });
      expect(entry.iconPath, 'icon_1789828844490.png');
    });
    
    test('fromJson с полными данными возвращает объект с iconPath', () {
      const map = <String, dynamic>{
        'id': 1,
        'name': 'Иван Иванов',
        'iconPath': 'assets/icons/profile_ivan.png',
      };

      final profile = ProfileEntry.fromMap(map);

      expect(profile.id, equals(1));
      expect(profile.name, equals('Иван Иванов'));
      expect(profile.iconPath, 'profile_ivan.png');
    });

    test('fromJson без опционального iconPath ожидает null', () {
      const map = <String, dynamic>{
        'id': 2,
        'name': 'Петр Петров',
      };

      final profile = ProfileEntry.fromMap(map);

      expect(profile.id, equals(2));
      expect(profile.name, equals('Петр Петров'));
      expect(profile.iconPath, isNull);
    });

    test('fromJson с null для iconPath возвращает null', () {
      const map = <String, dynamic>{
        'id': 3,
        'name': 'Анна Смирнова',
        'iconPath': null,
      };

      final profile = ProfileEntry.fromMap(map);

      expect(profile.id, equals(3));
      expect(profile.name, equals('Анна Смирнова'));
      expect(profile.iconPath, isNull);
    });

    test('toMap возвращает правильный map с id, name, iconPath', () {
      final profile = ProfileEntry(
        id: 100,
        name: 'Тест Профиль',
        iconPath: 'assets/icons/test.png',
      );

      final map = profile.toMap();

      expect(map['id'], equals(100));
      expect(map['name'], equals('Тест Профиль'));
      expect(map['iconPath'], equals('assets/icons/test.png'));
    });

    test('toMap возвращает null для iconPath если она не установлена', () {
      final profile = ProfileEntry(
        id: 200,
        name: 'Тест Профиль 2',
        // iconPath не устанавливаем
      );

      final map = profile.toMap();

      expect(map['id'], equals(200));
      expect(map['name'], equals('Тест Профиль 2'));
      expect(map['iconPath'], isNull);
    });

    test('Edge case: name может быть пустой строкой', () {
      final profile = ProfileEntry(
        id: 300,
        name: '',
      );

      expect(profile.name, equals(''));
      expect(profile.toMap()['name'], equals(''));
    });

        test('copyWith меняет только name', () {
      final p = ProfileEntry(id: 1, name: 'A', iconPath: 'a.png');
      final c = p.copyWith(name: 'B');

      expect(c.id, 1);
      expect(c.name, 'B');
      expect(c.iconPath, 'a.png');
    });

    test('copyWith меняет только iconPath', () {
      final p = ProfileEntry(id: 1, name: 'A', iconPath: 'a.png');
      final c = p.copyWith(iconPath: 'b.png');

      expect(c.id, 1);
      expect(c.name, 'A');
      expect(c.iconPath, 'b.png');
    });

    test('copyWith меняет только id', () {
      final p = ProfileEntry(id: 1, name: 'A', iconPath: 'a.png');
      final c = p.copyWith(id: 99);

      expect(c.id, 99);
      expect(c.name, 'A');
      expect(c.iconPath, 'a.png');
    });

    test('copyWith без аргументов возвращает эквивалентный объект', () {
      final p = ProfileEntry(id: 1, name: 'A', iconPath: 'a.png');
      final c = p.copyWith();

      expect(c.id, p.id);
      expect(c.name, p.name);
      expect(c.iconPath, p.iconPath);
      expect(c.toMap(), p.toMap());
    });

    test('copyWith(iconPath: null) стирает иконку (sentinel) — P3-3',
        () {
      final p = ProfileEntry(id: 1, name: 'A', iconPath: 'a.png');
      final c = p.copyWith(iconPath: null);

      expect(c.name, 'A');
      expect(c.iconPath, isNull);
      expect(c.toMap()['iconPath'], isNull);
    });
  });
}
