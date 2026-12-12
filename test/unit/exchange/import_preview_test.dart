import 'package:flutter_test/flutter_test.dart';

import 'package:drblackfit/utils/exchange/import_preview.dart';
import 'package:drblackfit/utils/exchange/sheet_entity.dart';

void main() {
  test('ImportCounts: дефолты', () {
    const c = ImportCounts();
    expect(c.added, 0);
    expect(c.updated, 0);
    expect(c.deleted, 0);
  });

  test('ImportCounts: toString', () {
    const c = ImportCounts(added: 1, updated: 2, deleted: 3);
    expect(c.toString(), contains('added=1'));
    expect(c.toString(), contains('updated=2'));
    expect(c.toString(), contains('deleted=3'));
  });

  test('DeletionItem: поля', () {
    const d = DeletionItem(sectionName: 'x', id: 5, label: 'id=5');
    expect(d.sectionName, 'x');
    expect(d.id, 5);
    expect(d.label, 'id=5');
  });

  test('ImportPreview.failed: hasErrors, isReady=false', () {
    final p = ImportPreview.failed([
      ImportError.error('x', 'e'),
    ]);
    expect(p.hasErrors, isTrue);
    expect(p.isReady, isFalse);
    expect(p.errors, hasLength(1));
    expect(p.warnings, isEmpty);
    expect(p.deletions, isEmpty);
    expect(p.isExecChangeCount, 0);
  });

  test('ImportPreview.ready: counts, deletions, isExec', () {
    final p = ImportPreview.ready(
      withDelete: const ImportCounts(added: 1, updated: 2, deleted: 3),
      withoutDelete: const ImportCounts(added: 1, updated: 2),
      warnings: [ImportError.warning('x', 'w')],
      deletions: const [DeletionItem(sectionName: 'x', id: 1, label: 'l')],
      isExecChangeCount: 5,
    );
    expect(p.hasErrors, isFalse);
    expect(p.isReady, isTrue);
    expect(p.withDelete.deleted, 3);
    expect(p.withoutDelete.deleted, 0);
    expect(p.warnings, hasLength(1));
    expect(p.deletions, hasLength(1));
    expect(p.isExecChangeCount, 5);
  });

  test('toString', () {
    final p = ImportPreview.ready(
      withDelete: const ImportCounts(added: 1),
      withoutDelete: const ImportCounts(added: 1),
    );
    expect(p.toString(), contains('ready'));
    expect(p.toString(), contains('added=1'));
  });
}