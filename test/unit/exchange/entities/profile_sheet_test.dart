import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/data/data_manager.dart';
import 'package:drblackfit/data/profile_entry.dart';
import 'package:drblackfit/repositories/app_data_store.dart';
import 'package:drblackfit/utils/exchange/entities/profile_sheet.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  late Directory tempDir;
  late AppDataStore store;
  late ProfileSheet sheet;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('drblackfit_prof_');
    DataManager.directoryProvider = () async => tempDir;
    DataManager.persistChanges = false;
    store = await AppDataStore.createForTesting();
    sheet = ProfileSheet();
  });

  tearDown(() async {
    DataManager.persistChanges = true;
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('sectionName / importOrder / headers', () {
    expect(sheet.sectionName, 'profiles');
    expect(sheet.importOrder, 25);
    expect(sheet.headers, ['id', 'name', 'icon_path']);
  });

  test('getEntries возвращает только активный профиль', () {
    expect(sheet.getEntries(store), hasLength(1));
    expect(sheet.getEntries(store).first.id, store.currentProfileId);
  });

  test('toRow: без иконки → пустой icon_path', () {
    final profile = store.currentProfile!;
    final row = sheet.toRow(
      ProfileEntry(id: profile.id, name: profile.name),
      const SheetResolveContext(),
    );
    expect(row, [profile.id.toString(), profile.name, '']);
  });

  test('toRow: с иконкой', () {
    final row = sheet.toRow(
      ProfileEntry(id: 1, name: 'Основной', iconPath: '/path/to/icon.png'),
      const SheetResolveContext(),
    );
    expect(row, ['1', 'Основной', '/path/to/icon.png']);
  });

  test('validateRow → [] (export-only)', () {
    final errors = sheet.validateRow(
      {'id': '1', 'name': 'Основной', 'icon_path': ''},
      const SheetResolveContext(),
      2,
    );
    expect(errors, isEmpty);
  });

  test('fromRow бросает UnimplementedError (export-only)', () {
    expect(
      () => sheet.fromRow(
        {'id': '1', 'name': 'X', 'icon_path': ''},
        const SheetResolveContext(),
        2,
      ),
      throwsUnimplementedError,
    );
  });
}