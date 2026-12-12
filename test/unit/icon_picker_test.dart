import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/icon_picker.dart';
import 'package:drblackfit/utils/file_picker_provider.dart';

void main() {
  // ОБЯЗАТЕЛЬНО: инициализируем биндинг, чтобы работал TestDefaultBinaryMessengerBinding
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  
  // Канал, через который path_provider общается с нативной частью
  const MethodChannel channel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    // Создаём временную папку для тестов
    tempDir = await Directory.systemTemp.createTemp('drblackfit_icon_picker_');

    // Мокаем MethodChannel для path_provider, чтобы getApplicationDocumentsDirectory()
    // возвращал нашу временную папку
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall methodCall) async {
      if (methodCall.method == 'getApplicationDocumentsDirectory') {
        return tempDir.path;
      }
      return null;
    });

    await initIconPicker(); 
  });

  tearDown(() async {
    // Сбрасываем мок канала
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
        
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
    FilePickerProvider.reset(); // Сбрасываем возможные моки FilePicker
  });

  group('resolveIconPath', () {
    test('возвращает null до вызова initIconPicker', () {
      resetIconPickerForTesting(); 
      expect(resolveIconPath('icon_1.png'), isNull);
    });

    test('возвращает null для null или пустой строки', () async {
      await initIconPicker();
      expect(resolveIconPath(null), isNull);
      expect(resolveIconPath(''), isNull);
    });

    test('возвращает корректный путь после initIconPicker', () async {
      await initIconPicker();
      final expected = '${tempDir.path}/icons/icon_1.png';
      expect(resolveIconPath('icon_1.png'), expected);
    });
  });

  group('deleteIconFile', () {
    test('удаляет файл по имени', () async {
      final iconsDir = Directory('${tempDir.path}/icons');
      await iconsDir.create();
      final file = File('${iconsDir.path}/icon_test.png');
      await file.writeAsString('dummy');

      expect(await file.exists(), isTrue);

      await deleteIconFile('icon_test.png');
      
      expect(await file.exists(), isFalse);
    });

    test('молча ничего не делает, если файла нет', () async {
      await expectLater(deleteIconFile('non_existent.png'), completes);
    });

    test('без initIconPicker (каталог иконок неизвестен) — no-op, '
        'не бросает и не дёргает platform channel', () async {
      resetIconPickerForTesting();
      await expectLater(deleteIconFile('icon_test.png'), completes);
      // Возвращаем кэш, чтобы не влиять на следующие тесты.
      await initIconPicker();
    });
  });

  group('deleteAllIcons', () {
    test('удаляет только файлы, содержащие icon_', () async {
      final iconsDir = Directory('${tempDir.path}/icons');
      await iconsDir.create();
      
      final file1 = File('${iconsDir.path}/icon_1.png');
      final file2 = File('${iconsDir.path}/icon_2.png');
      final otherFile = File('${iconsDir.path}/other_file.txt');
      
      await file1.writeAsString('1');
      await file2.writeAsString('2');
      await otherFile.writeAsString('3');

      await deleteAllIcons();

      expect(await file1.exists(), isFalse);
      expect(await file2.exists(), isFalse);
      expect(await otherFile.exists(), isTrue, 
          reason: 'Файлы без префикса icon_ не должны удаляться');
    });
  });

  group('buildIconFileName', () {
    // `pickAndSaveIcon` требует `PlatformFile` (`abstract base class`,
    // снаружи не реализуется/не конструируется), поэтому правило имени
    // покрыто на выделенной функции.
    test('сохраняет реальное расширение исходника', () {
      expect(buildIconFileName('/tmp/photo.jpg', 1), 'icon_1.jpg');
      expect(buildIconFileName('/tmp/photo.JPEG', 1), 'icon_1.jpeg');
      expect(buildIconFileName('/tmp/pic.webp', 1), 'icon_1.webp');
      expect(buildIconFileName('/tmp/pic.png', 1), 'icon_1.png');
    });

    test('неизвестное расширение → fallback .png', () {
      expect(buildIconFileName('/tmp/anim.gif', 1), 'icon_1.png');
      expect(buildIconFileName('/tmp/pic.bmp', 1), 'icon_1.png');
      expect(buildIconFileName('/tmp/pic.heic', 1), 'icon_1.png');
      expect(buildIconFileName('/tmp/noext', 1), 'icon_1.png');
    });
  });

  group('pickAndSaveIcon', () {
    test('возвращает null, если выбор отменён', () async {
      FilePickerProvider.pickFile = ({
        String? dialogTitle,
        FileType type = FileType.any,
        List<String>? allowedExtensions,
      }) async {
        return null; // Пользователь нажал "Отмена"
      };

      final result = await pickAndSaveIcon();
      expect(result, isNull);
    });
  });
}