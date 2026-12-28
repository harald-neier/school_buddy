import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/store.dart';
import '../curriculum/curriculum.dart' show symbols;
import 'notebook_types.dart';

/// The type catalog is an owner-scoped offline snapshot. It is not a permission
/// grant. On explicit authorization failures do not use a previous snapshot.
Future<NotebookTypeCatalog> loadNotebookTypes(
  SupabaseClient client,
  String owner,
) async {
  final prefs = await SharedPreferences.getInstance();
  final key = 'notebook_types_v1_$owner';
  void check() {
    if (client.auth.currentUser?.id != owner)
      throw StateError('Konto gewechselt.');
  }

  check();
  List cachedRows() {
    final saved = prefs.getString(key);
    return saved == null ? [] : jsonDecode(saved) as List;
  }

  List rows;
  try {
    final connectivity = await Connectivity().checkConnectivity();
    check();
    if (connectivity.every((result) => result == ConnectivityResult.none)) {
      return NotebookTypeCatalog(cachedRows());
    }
  } catch (_) {
    check();
    // If connectivity inspection itself failed, try the actual RPC below.
  }
  try {
    rows =
        (await client
                .rpc('sb_my_notebook_types')
                .timeout(const Duration(seconds: 8)))
            as List;
    check();
    await prefs.setString(key, jsonEncode(rows));
  } on AuthException {
    rethrow;
  } on PostgrestException {
    rethrow;
  } catch (_) {
    check();
    // An installation that has never been online on this version has no
    // configured extra books locally yet. Its old default books still work.
    rows = cachedRows();
  }
  check();
  return NotebookTypeCatalog(rows);
}

Future<List<SubjectBook>> subjectBooks(
  SchoolStore store,
  NotebookTypeCatalog catalog,
  Map row,
  String date,
) async {
  final subject = row['subject_id'] as String, year = row['year_id'] as String;
  final books = <SubjectBook>[];
  for (final type in catalog.typesFor(row)) {
    final id = await store.nextLiveId(
      store.managedId(subject, year, typeId: type.id),
    );
    books.add(SubjectBook(type, id, await store.dailyPageCount(id, date)));
  }
  // Existing no-mitschrift state belongs to the default book. Once any
  // typed book has pages, clear the old whole-subject marker, including sync.
  if (subjectPageCount(books) > 0 &&
      await store.noNotes(books.first.bookId, date)) {
    await store.setNoNotes(books.first.bookId, date, false);
  }
  return books;
}

Future<Notebook> ensureSubjectBook(
  SchoolStore store,
  Map row,
  NotebookType type, {
  bool recreate = false,
}) => store.ensureManagedNotebook(
  row['subject_id'] as String,
  row['year_id'] as String,
  type.name,
  type.color,
  type.symbol,
  typeId: type.id,
  recreate: recreate,
);

Future<SubjectBook?> chooseSubjectBook(
  BuildContext context,
  List<SubjectBook> choices, {
  String title = 'Schulheft auswählen',
}) async {
  if (choices.isEmpty) return null;
  if (choices.length == 1) return choices.single;
  return showDialog<SubjectBook>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(title),
      children: [
        for (final book in choices)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, book),
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                symbols[book.type.symbol] ?? Icons.book,
                color: Color(book.type.color),
              ),
              title: Text(book.type.label),
              subtitle: Text(
                '${book.pageCount} Seiten${book.type.archived ? ' · Archiviert' : ''}',
              ),
            ),
          ),
      ],
    ),
  );
}

/// A single local snapshot for the missing list/badge instead of a separate
/// SQL count per subject, notebook and date of an entire school year.
class SubjectDayIndex {
  SubjectDayIndex._(this.store, this.catalog, this._pages, this._skipped);
  final SchoolStore store;
  final NotebookTypeCatalog catalog;
  final Map<(String, String), int> _pages;
  final Set<(String, String)> _skipped;
  final _ids = <(String, String, String), String>{};

  static Future<SubjectDayIndex> load(
    SchoolStore store,
    NotebookTypeCatalog catalog,
  ) async {
    final pages = await store.dailyPageCountsSnapshot();
    final skipped = await store.dailyNoNotesSnapshot();
    return SubjectDayIndex._(
      store,
      catalog,
      {
        for (final p in pages)
          (p['notebook_id'] as String, p['date'] as String): p['n'] as int,
      },
      {
        for (final r in skipped)
          (r['notebook_id'] as String, r['date'] as String),
      },
    );
  }

  bool noNotes(String book, String date) => _skipped.contains((book, date));

  Future<List<SubjectBook>> booksFor(Map row, String date) async {
    final subject = row['subject_id'] as String,
        year = row['year_id'] as String;
    final result = <SubjectBook>[];
    for (final type in catalog.typesFor(row)) {
      final key = (year, subject, type.key);
      final id = _ids[key] ??= await store.nextLiveId(
        store.managedId(subject, year, typeId: type.id),
      );
      result.add(SubjectBook(type, id, _pages[(id, date)] ?? 0));
    }
    return result;
  }
}
