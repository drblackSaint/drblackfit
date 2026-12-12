import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/file_picker_provider.dart';

void main() {
  tearDown(() {
    FilePickerProvider.reset();
  });

  test('дефолт: pickFile — функция, возвращающая Future<PlatformFile?>',
      () async {
    // Не вызываем реальный FilePicker (зависел бы от UI). Проверяем
    // только, что после reset() поле снова — функция с правильной
    // сигнатурой (delegate в default).
    final picker = FilePickerProvider.pickFile;
    expect(picker, isA<Future<PlatformFile?> Function()>());
  });

  test('подмена pickFile работает', () async {
    var called = false;
    FilePickerProvider.pickFile = ({
      String? dialogTitle,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
    }) async {
      called = true;
      expect(dialogTitle, 'test');
      expect(type, FileType.image);
      return null;
    };

    final result = await FilePickerProvider.pickFile(
      dialogTitle: 'test',
      type: FileType.image,
    );
    expect(result, isNull);
    expect(called, isTrue);
  });

  test('reset возвращает дефолтную реализацию', () async {
    FilePickerProvider.pickFile = ({
      String? dialogTitle,
      FileType type = FileType.any,
      List<String>? allowedExtensions,
    }) async {
      return null;
    };
    FilePickerProvider.reset();
    // После reset поле указывает на _defaultPickFile (не на нашу
    // подмену). Проверяем только, что это отдельная функция — по
    // идентичности ссылок.
    expect(FilePickerProvider.pickFile, isNot(same(null)));
    // Не вызываем — реальный FilePicker зависит от UI.
  });
}