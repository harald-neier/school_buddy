import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/open.dart';
import 'package:school_buddy/core/store.dart';

void main() {
  // Flutter's Windows test runner does not bundle sqlite3_flutter_libs.
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  late SchoolStore store;
  late NoteEntry monday;
  const book = 'physics';
  const date = '2026-12-21', otherDay = '2026-12-22';
  Uint8List bytes(int n) => Uint8List.fromList([n]);
  Future<List<int>> contents(String entry) async =>
      (await store.pages(entry)).map((p) => p.bytes.first).toList();

  setUp(() async {
    store = SchoolStore.forTesting(NativeDatabase.memory());
    await store.open();
    await store.saveNotebook(book, 'Physik', 0xff315c9b);
    monday = await store.ensureDailyEntry(book, date);
  });
  tearDown(() async => store.close());

  test(
    'Sharing resolves the synced entry and preserves local page order',
    () async {
      expect(await store.cloudEntryId(monday.id), isNull);
      await store.addPages(monday.id, [bytes(1), bytes(2)]);
      final localPages = await store.pages(monday.id);
      await store.importMetadata([], {monday.id: 'cloud-entry-id'});
      expect(await store.cloudEntryId(monday.id), 'cloud-entry-id');
      expect(await store.cloudEntryId('missing-entry'), isNull);
      expect(
        await store.pageIds(monday.id),
        localPages.map((p) => p.id).toList(),
      );
    },
  );

  test(
    'Split keeps order, creates the target day and clears no-notes',
    () async {
      await store.addPages(monday.id, [bytes(1), bytes(2), bytes(3)]);
      final original = (await store.pages(monday.id))[1];
      await store.setNoNotes(book, otherDay, true);
      await store.replacePage(monday.id, date, original.id, [
        PageDraft(bytes(4), date),
        PageDraft(bytes(5), otherDay),
        PageDraft(bytes(6), date),
      ]);
      final tuesday = (await store.entries(book))
          .firstWhere((e) => e.date == otherDay);
      expect(await contents(monday.id), [1, 4, 6, 3]);
      expect(await contents(tuesday.id), [5]);
      expect(await store.noNotes(book, otherDay), false);
      expect(await store.pageBytes(original.id), isNull);
      expect(await store.isHidden('page/${original.id}'), true);
      expect(
        await store.deletionSnapshot(),
        isNot(contains('page/${original.id}')),
      );
      final parts = [
        ...(await store.pages(monday.id)).where((p) => p.hasLocalOriginal),
        ...(await store.pages(tuesday.id)),
      ];
      for (final part in parts.take(2)) {
        await store.acknowledgePageUpload(part.id);
      }
      expect(
        await store.deletionSnapshot(),
        isNot(contains('page/${original.id}')),
      );
      await store.acknowledgePageUpload(parts.last.id);
      expect(await store.deletionSnapshot(), contains('page/${original.id}'));
      await store.undoPageEdit((await store.pages(tuesday.id)).single.id);
      expect(await contents(monday.id), [1, 2, 3]);
      expect(await contents(tuesday.id), isEmpty);
      expect((await store.pages(monday.id))[1].id, isNot(original.id));
    },
  );

  test('Scan batch retains original only for edited groups', () async {
    final original = bytes(9), unchanged = bytes(8);
    await store.saveEditedScan(monday.id, date, [
      PageDraft(bytes(1), date, original: original),
      PageDraft(unchanged, date, original: unchanged),
      PageDraft(bytes(2), otherDay, original: original),
    ]);
    final pages = await store.pages(monday.id);
    expect(pages.map((p) => p.hasLocalOriginal), [true, false]);
    await store.undoPageEdit(pages.first.id);
    expect(await contents(monday.id), [9, 8]);
    expect(await store.dailyPageCount(book, otherDay), 0);
  });

  test(
    'Keeping only one fragment from a saved page retains the full original',
    () async {
      await store.addPage(monday.id, bytes(9));
      final original = (await store.pages(monday.id)).single;
      await store.replacePage(monday.id, date, original.id, [
        PageDraft(bytes(1), otherDay),
      ]);
      final tuesday = (await store.entries(book))
          .firstWhere((e) => e.date == otherDay);
      expect(await contents(monday.id), isEmpty);
      final kept = (await store.pages(tuesday.id)).single;
      expect(kept.bytes.first, 1);
      expect(kept.hasLocalOriginal, true);
      await store.undoPageEdit(kept.id);
      expect(await contents(monday.id), [9]);
      expect(await contents(tuesday.id), isEmpty);
    },
  );

  test('Keeping only one scan fragment retains the full original', () async {
    final original = bytes(9);
    await store.saveEditedScan(monday.id, date, [
      PageDraft(bytes(1), date, original: original),
    ]);
    final kept = (await store.pages(monday.id)).single;
    expect(kept.hasLocalOriginal, true);
    await store.undoPageEdit(kept.id);
    expect(await contents(monday.id), [9]);
  });

  test('Invalid second part rolls back entire edit and new day', () async {
    await store.addPage(monday.id, bytes(1));
    final original = (await store.pages(monday.id)).single;
    await expectLater(
      store.replacePage(monday.id, date, original.id, [
        PageDraft(bytes(2), otherDay),
        PageDraft(Uint8List(0), date),
      ]),
      throwsStateError,
    );
    expect(await contents(monday.id), [1]);
    expect(await store.entries(book), hasLength(1));
    expect(await store.isHidden('page/${original.id}'), false);
  });

  test('Consecutive edits retain upload dependency and undo chain', () async {
    await store.addPage(monday.id, bytes(1));
    final first = (await store.pages(monday.id)).single.id;
    await store.replacePage(monday.id, date, first, [
      PageDraft(bytes(2), date),
    ]);
    final second = (await store.pages(monday.id)).single.id;
    await store.replacePage(monday.id, date, second, [
      PageDraft(bytes(3), date),
    ]);
    final third = (await store.pages(monday.id)).single.id;
    expect(await store.deletionSnapshot(), isEmpty);
    await store.undoPageEdit(third);
    final restored = (await store.pages(monday.id)).single;
    expect(restored.bytes.first, 2);
    expect(restored.hasLocalOriginal, true);
    await store.undoPageEdit(restored.id);
    final finalPage = (await store.pages(monday.id)).single;
    expect(finalPage.bytes.first, 1);
    expect(await store.deletionSnapshot(), isEmpty);
    await store.acknowledgePageUpload(finalPage.id);
    expect(
      await store.deletionSnapshot(),
      containsAll(['page/$first', 'page/$second', 'page/$third']),
    );
  });
}
