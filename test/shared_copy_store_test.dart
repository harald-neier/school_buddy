import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/open.dart';
import 'package:school_buddy/core/page_origin.dart';
import 'package:school_buddy/core/store.dart';

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  late SchoolStore store;
  late NoteEntry entry;
  const book = 'geo', day = '2026-12-22';
  const first = '11111111-1111-4111-8111-111111111111';
  const second = '22222222-2222-4222-8222-222222222222';
  Uint8List bytes(int n) => Uint8List.fromList([n]);
  SharedPageDraft draft(String id, int n) => SharedPageDraft(
    bytes(n),
    PageOrigin(sourcePageId: id, author: 'Anna', sourceDate: day),
  );

  setUp(() async {
    store = SchoolStore.forTesting(NativeDatabase.memory());
    await store.open();
    await store.saveNotebook(book, 'Geographie', 0xff315c9b);
    entry = await store.ensureDailyEntry(book, day);
  });
  tearDown(() async => store.close());

  test(
    'copy is a new personal page, duplicates skipped and no-notes reset',
    () async {
      await store.setNoNotes(book, day, true);
      expect(
        await store.copySharedPages(book, day, [
          draft(first, 1),
          draft(second, 2),
        ]),
        2,
      );
      expect(await store.noNotes(book, day), false);
      expect(await store.dailyPageCount(book, day), 2);
      final pages = await store.pages(entry.id);
      expect(pages.map((p) => p.bytes.first), [1, 2]);
      expect(pages.first.id, isNot(first));
      expect(pages.first.origin!.author, 'Anna');
      expect(await store.copySharedPages(book, day, [draft(first, 1)]), 0);
      expect(await store.dailyPageCount(book, day), 2);
    },
  );

  test('a cancelled batch rolls back images and origin', () async {
    var count = 0;
    await expectLater(
      store.copySharedPages(book, day, [
        draft(first, 1),
        draft(second, 2),
      ], stillAuthorized: () => ++count <= 2),
      throwsStateError,
    );
    expect(await store.pages(entry.id), isEmpty);
  });

  test('editing and undo keep provenance', () async {
    await store.copySharedPages(book, day, [draft(first, 1)]);
    final original = (await store.pages(entry.id)).single;
    await store.replacePage(entry.id, day, original.id, [
      PageDraft(bytes(2), day),
      PageDraft(bytes(3), day),
    ]);
    final parts = await store.pages(entry.id);
    expect(parts.map((p) => p.origin?.sourcePageId), [first, first]);
    expect(await store.copySharedPages(book, day, [draft(first, 1)]), 0);
    await store.undoPageEdit(parts.first.id);
    final restored = (await store.pages(entry.id)).single;
    expect(restored.bytes.first, 1);
    expect(restored.origin!.sourcePageId, first);
  });

  test(
    'cloud import carries attribution and legacy local page can recover it',
    () async {
      await store.importMetadata([], {entry.id: 'cloud-entry'});
      final origin = draft(first, 1).origin;
      expect(
        await store.importCloudPage(
          'copy',
          'cloud-entry',
          0,
          bytes(1),
          origin: origin,
        ),
        true,
      );
      expect(
        await store.importCloudPage('legacy', 'cloud-entry', 1, bytes(2)),
        true,
      );
      expect(
        await store.applyRemoteOrigin('legacy', draft(second, 2).origin),
        true,
      );
      expect(
        await store.applyRemoteOrigin('legacy', draft(second, 2).origin),
        false,
      );
      final rows = await store.pages(entry.id);
      expect(rows.map((p) => p.origin!.sourcePageId), [first, second]);
      expect(
        (await store.pageManifest()).every((p) => p['origin_json'] != null),
        true,
      );
    },
  );

  test('deleted copy may be imported again under a fresh id', () async {
    await store.copySharedPages(book, day, [draft(first, 1)]);
    final previous = (await store.pages(entry.id)).single.id;
    await store.deletePage(previous);
    expect(await store.copySharedPages(book, day, [draft(first, 1)]), 1);
    expect((await store.pages(entry.id)).single.id, isNot(previous));
  });
}
