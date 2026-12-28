import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/open.dart';
import 'package:school_buddy/core/store.dart';
import 'package:school_buddy/features/notebooks/notebook_context.dart';
import 'package:school_buddy/features/notebooks/notebook_types.dart';

const subjectId = '22222222-2222-4222-8222-222222222222';
const yearId = '11111111-1111-4111-8111-111111111111';
const typeId = '33333333-3333-4333-8333-333333333333';
const date = '2026-12-22';
const row = {
  'subject_id': subjectId,
  'year_id': yearId,
  'name': 'Englisch',
  'year_name': '2026/27',
  'color': '#315c9b',
  'symbol': 'book',
};

NotebookTypeCatalog catalog({
  String label = 'Grammar',
  bool archived = false,
}) => NotebookTypeCatalog([
  {
    'id': typeId,
    'year_id': yearId,
    'subject_id': subjectId,
    'name': label,
    'color': '#00aa88',
    'symbol': 'book',
    'archived': archived,
  },
]);

void main() {
  if (Platform.isWindows) {
    open.overrideFor(
      OperatingSystem.windows,
      () => DynamicLibrary.open('winsqlite3.dll'),
    );
  }
  late SchoolStore store;
  setUp(() async {
    store = SchoolStore.forTesting(NativeDatabase.memory());
    await store.open();
  });
  tearDown(() async => store.close());

  test('legacy and typed IDs are stable and never collide', () async {
    final base = store.managedId(subjectId, yearId);
    expect(base, '6d714d69-aa7a-5acc-9cda-930bffdc5fef');
    final typed = store.managedId(subjectId, yearId, typeId: typeId);
    expect(typed, '4b4de560-85b9-5287-b963-12702ba96c3d');
    expect(typed, isNot(base));
    expect(store.managedId(subjectId, yearId, typeId: null), base);
    expect(
      store.managedId(subjectId, 'other year', typeId: typeId),
      isNot(typed),
    );
  });

  test(
    'existing pages survive adding, renaming and archiving a typed book',
    () async {
      final old = await ensureSubjectBook(
        store,
        row,
        catalog().typesFor(row).first,
      );
      final oldEntry = await store.ensureDailyEntry(old.id, date);
      await store.addPage(oldEntry.id, Uint8List.fromList([1]));
      final typed = await ensureSubjectBook(
        store,
        row,
        catalog().typesFor(row)[1],
      );
      final typedEntry = await store.ensureDailyEntry(typed.id, date);
      await store.addPage(typedEntry.id, Uint8List.fromList([2]));
      final renamed = await ensureSubjectBook(
        store,
        row,
        catalog(label: 'New').typesFor(row)[1],
      );
      expect(renamed.id, typed.id);
      expect(renamed.name, contains('New'));
      expect((await store.pages(oldEntry.id)).single.bytes.first, 1);
      expect((await store.pages(typedEntry.id)).single.bytes.first, 2);
      final books = await subjectBooks(
        store,
        catalog(archived: true),
        row,
        date,
      );
      expect(books[1].type.archived, true);
      expect(subjectPageCount(books), 2);
      final index = await SubjectDayIndex.load(store, catalog(archived: true));
      expect(subjectPageCount(await index.booksFor(row, date)), 2);
      expect(subjectPageCount(await index.booksFor(row, '2026-12-23')), 0);
    },
  );

  test('adding typed pages clears the whole-subject no-notes state', () async {
    final base = await ensureSubjectBook(
      store,
      row,
      catalog().typesFor(row).first,
    );
    await store.setNoNotes(base.id, date, true);
    final typed = await ensureSubjectBook(
      store,
      row,
      catalog().typesFor(row)[1],
    );
    final entry = await store.ensureDailyEntry(typed.id, date);
    await store.addPage(entry.id, Uint8List.fromList([9]));
    final books = await subjectBooks(store, catalog(), row, date);
    expect(subjectPageCount(books), 1);
    expect(await store.noNotes(base.id, date), false);
    final index = await SubjectDayIndex.load(store, catalog());
    expect(index.noNotes(base.id, date), false);
  });

  test(
    'a deleted typed notebook is recreated independently of the default',
    () async {
      final types = catalog().typesFor(row);
      final base = await ensureSubjectBook(store, row, types.first);
      final book = await ensureSubjectBook(store, row, types[1]);
      await store.deleteNotebook(book.id);
      final next = await ensureSubjectBook(
        store,
        row,
        types[1],
        recreate: true,
      );
      expect(next.id, isNot(book.id));
      expect(next.id, await store.nextLiveId(book.id));
      expect((await ensureSubjectBook(store, row, types.first)).id, base.id);
    },
  );
}
