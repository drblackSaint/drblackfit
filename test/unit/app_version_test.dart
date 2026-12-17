import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:drblackfit/constants.dart';

/// Версия в «О программе» (`kAppVersion`) должна совпадать с pubspec.yaml.
void main() {
  test('kAppVersion совпадает с версией в pubspec.yaml без номера сборки', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final match = RegExp(r'^version:\s*([^\s#]+)', multiLine: true)
        .firstMatch(pubspec);
    expect(match, isNotNull, reason: 'в pubspec.yaml нет строки version:');
    final full = match!.group(1)!;
    final parts = full.split('+');
    expect(parts, hasLength(2), reason: 'ожидается версия вида X.Y.Z+N');
    expect(parts.first, kAppVersion);
    expect(int.tryParse(parts[1]), isNotNull,
        reason: 'номер сборки после + должен быть числом');
  });
}
