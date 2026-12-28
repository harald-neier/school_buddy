import 'dart:async';
import 'dart:convert';
import 'page_origin.dart';
import 'package:sqlite3/common.dart' show SqliteException;
import 'diagnostics.dart';
import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

class Notebook {
  const Notebook(this.id, this.name, this.color, [this.symbol]);
  final String? symbol;
  final String id, name;
  final int color;
}

class NoteEntry {
  const NoteEntry(this.id, this.title, this.date);
  final String id, title, date;
}

class NotePage {
  const NotePage(this.id, this.bytes, [this.hasLocalOriginal = false, this.origin]);
  final String id;
  final Uint8List bytes;
  final bool hasLocalOriginal;
  final PageOrigin? origin;
}

/// A page prepared for a particular day in the same notebook.
/// Scan fragments share the same [original] byte buffer.
class PageDraft {
  const PageDraft(this.bytes, this.date, {this.original});
  final Uint8List bytes;
  final String date;
  final Uint8List? original;
}

class SchoolStore {
  SchoolStore({this.owner}) : _shared = _acquire(owner), _isolated = false;
  SchoolStore.forTesting(QueryExecutor executor)
      : owner = null, _shared = _SharedDatabase(_SchoolDatabase(executor)), _isolated = true;
  final bool _isolated;
  final String? owner;
  static final _cloudEvents = StreamController<String>.broadcast();
  static void cloudChanges(String owner) => _cloudEvents.add(owner);
  Stream<String> get cloudUpdates => _cloudEvents.stream.where((id) => id == owner);
  static final _connections = <String?, _SharedDatabase>{};
  static final _closing = <String?, Future<void>>{};
  static _SharedDatabase _acquire(String? owner) {
    final existing = _connections[owner];
    if (existing != null) { existing.users++; return existing; }
    final previous = _closing[owner];
    final shared = _SharedDatabase(_SchoolDatabase(LazyDatabase(() async {
      if (previous != null) await previous;
      return driftDatabase(
        name: owner == null ? 'school_buddy' : 'school_buddy_$owner',
        web: DriftWebOptions(
          sqlite3Wasm: Uri.base.resolve('sqlite3.wasm'),
          driftWorker: Uri.base.resolve('drift_worker.js'),
        ),
      );
    })));
    _connections[owner] = shared;
    return shared;
  }
  final _SharedDatabase _shared;
  _SchoolDatabase get _db => _shared.db;
  bool _closed = false;
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (--_shared.users != 0) return;
    if (_isolated) { await _shared.db.close(); return; }
    _connections.remove(owner);
    final closing = _shared.db.close();
    _closing[owner] = closing;
    try { await closing; } finally {
      if (identical(_closing[owner], closing)) _closing.remove(owner);
    }
  }
  final _uuid = const Uuid();
  Future<void> open() async {
    await _db.customSelect('SELECT 1').get();
  }

  Future<T> _transaction<T>(String operation, Future<T> Function() action) async {
    for (var attempt = 0; ; attempt++) {
      final timer = Stopwatch()..start();
      try {
        return await _db.transaction(action);
      } catch (error, stack) {
        await Diagnostics.record(owner, operation, error, stack, elapsedMs: timer.elapsedMilliseconds);
        // Retry only after Drift has completed transaction cleanup. Do not retry
        // constraints or arbitrary exceptions. LOCKED can indicate a logic bug.
        if (error is! SqliteException || (error.extendedResultCode & 255) != 5 || attempt >= 2) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 150 * (attempt + 1)));
      }
    }
  }

  Future<List<Map<String, Object?>>> _select(
    String sql,
    List<Object> args,
  ) async =>
      (await _db
              .customSelect(
                sql,
                variables: [
                  for (final arg in args) Variable<String>(arg as String),
                ],
              )
              .get())
          .map((row) => row.data)
          .toList();

  Future<List<Notebook>> notebooks() async =>
      (await _select('SELECT n.*, m.symbol FROM notebooks n LEFT JOIN managed_notebooks m ON m.id=n.id ORDER BY n.name', []))
          .map(
            (r) => Notebook(
              r['id'] as String,
              r['name'] as String,
              r['color'] as int,
              r['symbol'] as String?,
            ),
          )
          .toList();
  Future<void> saveNotebook(String? id, String name, int color) async {
    await _db.customStatement(
      'INSERT INTO notebooks VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,color=excluded.color',
      [id ?? _uuid.v4(), name, color],
    );
  }

  String managedId(String subject, String year, {String? typeId}) => _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'school-buddy/$year/$subject${typeId == null ? '' : '/$typeId'}');
  Future<String> nextLiveId(String base, {String prefix = ''}) async {
    var id = base;
    while (await isHidden('$prefix$id')) {
      id = _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'school-buddy/replacement/$id');
    }
    return id;
  }
  Future<Notebook> ensureManagedNotebook(String subject, String year, String name, int color, String symbol, {bool recreate = false, String? typeId}) async {
    return _transaction('ensureManagedNotebook', () async {
      final base = managedId(subject, year, typeId: typeId);
      final id = await nextLiveId(base);
      if (id != base && !recreate && (await _select('SELECT id FROM notebooks WHERE id=?', [id])).isEmpty) {
        return Notebook(id, name, color, symbol);
      }
      final existing = await _select('SELECT n.name,n.color,m.symbol FROM notebooks n LEFT JOIN managed_notebooks m ON m.id=n.id WHERE n.id=?', [id]);
      if (existing.isEmpty || (typeId != null &&
          (existing.first['name'] != name || existing.first['color'] != color))) {
        await saveNotebook(id, name, color);
      }
      if (existing.isEmpty || existing.first['symbol'] != symbol) await _db.customStatement('INSERT INTO managed_notebooks(id,symbol) VALUES (?,?) ON CONFLICT(id) DO UPDATE SET symbol=excluded.symbol', [id,symbol]);
      return Notebook(id, existing.isEmpty || typeId != null ? name : existing.first['name'] as String, existing.isEmpty || typeId != null ? color : existing.first['color'] as int, symbol);
    });
  }
  Future<NoteEntry> ensureDailyEntry(String notebook, String date) async {
    return _transaction('ensureDailyEntry', () async {
      final existing = await entries(notebook);
      for (final entry in existing) {
        if (entry.date == date) return entry;
      }
      final base = _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'school-buddy/daily/$notebook/$date');
      final id = await nextLiveId(base, prefix: 'entry/');
      await saveEntry(notebook, id, 'Mitschrift', date);
      await _db.customStatement('INSERT OR IGNORE INTO sync_daily VALUES (?)', [id]);
      return NoteEntry(id, 'Mitschrift', date);
    });
  }

  Future<bool> noNotes(String book, String date) async =>
      (await _select('SELECT notebook_id FROM no_notes WHERE notebook_id=? AND date=?', [book,date])).isNotEmpty;
  Future<void> setNoNotes(String book, String date, bool value) async {
    await _transaction('setNoNotes', () async {
      if (value) {
        final existing = await _select('SELECT p.id FROM pages p JOIN entries e ON e.id=p.entry_id WHERE e.notebook_id=? AND e.date=? LIMIT 1', [book,date]);
        if (existing.isNotEmpty) throw StateError('Es sind bereits Seiten vorhanden.');
        await _db.customStatement('INSERT OR IGNORE INTO no_notes(notebook_id,date) VALUES (?,?)', [book,date]);
      } else {
        await _db.customStatement('DELETE FROM no_notes WHERE notebook_id=? AND date=?', [book,date]);
      }
      await _writeNoNotesVersion(book, date, value);
    });
  }
  Future<void> _writeNoNotesVersion(String book, String date, bool value) async {
    await _db.customStatement("INSERT INTO sync_no_notes VALUES (?,?,?,strftime('%Y-%m-%dT%H:%M:%fZ','now')) ON CONFLICT(notebook_id,date) DO UPDATE SET value=excluded.value,stamp=excluded.stamp", [book,date,value ? 1 : 0]);
  }
  Future<List<Map<String,Object?>>> noNotesSnapshot() => _select('SELECT s.* FROM sync_no_notes s JOIN notebooks n ON n.id=s.notebook_id', []);
  Future<bool> applyNoNotes(List<dynamic> rows) async {
    return _transaction('applyNoNotes', () async {
      var changed = false;
      for (final raw in rows) {
        final r = Map<String,dynamic>.from(raw as Map);
        final book = r['notebook_id'] as String, date = r['date'] as String, stamp = r['stamp'] as String;
        if ((await _select('SELECT id FROM notebooks WHERE id=?',[book])).isEmpty) continue;
        final value = r['value'] == 1;
        final old = await _select('SELECT value,stamp FROM sync_no_notes WHERE notebook_id=? AND date=?',[book,date]);
        if (old.isNotEmpty && ((old.first['stamp'] as String).compareTo(stamp)>0 || (old.first['stamp']==stamp && old.first['value']==0 && value))) continue;
        final effective = value && await dailyPageCount(book,date)==0;
        final before = await noNotes(book,date);
        await _db.customStatement('INSERT OR REPLACE INTO sync_no_notes VALUES (?,?,?,?)',[book,date,effective ? 1 : 0,stamp]);
        if (effective) {
          await _db.customStatement('INSERT OR IGNORE INTO no_notes VALUES (?,?)',[book,date]);
        } else {
          await _db.customStatement('DELETE FROM no_notes WHERE notebook_id=? AND date=?',[book,date]);
        }
        if (before != effective) changed = true;
      }
      return changed;
    });
  }
  Future<List<Map<String, Object?>>> dailyPageCountsSnapshot() =>
      _select('SELECT e.notebook_id,e.date,COUNT(*) AS n FROM entries e JOIN pages p ON p.entry_id=e.id GROUP BY e.notebook_id,e.date', []);
  Future<List<Map<String, Object?>>> dailyNoNotesSnapshot() =>
      _select('SELECT notebook_id,date FROM no_notes', []);

  Future<int> dailyPageCount(String book, String date) async =>
      (await _select('SELECT COUNT(*) AS n FROM pages p JOIN entries e ON e.id=p.entry_id WHERE e.notebook_id=? AND e.date=?', [book,date])).first['n'] as int;

  // Additive metadata pilot: no remote updates or deletions.
  Future<List<Map<String, Object?>>> metadataSnapshot() async {
    return _transaction('metadataSnapshot', () async {
      final books = (await _select('SELECT n.*, m.symbol FROM notebooks n LEFT JOIN managed_notebooks m ON m.id=n.id', [])).map((r) => Map<String, Object?>.of(r)).toList();
      for (final book in books) {
        book['entries'] = await _select('SELECT e.*, a.cloud_id, CASE WHEN d.id IS NOT NULL THEN 1 ELSE 0 END AS daily FROM entries e LEFT JOIN sync_entry_alias a ON a.local_id=e.id LEFT JOIN sync_daily d ON d.id=e.id WHERE e.notebook_id=?', [book['id'] as String]);
      }
      return books;
    });
  }

  Future<Map<String, int>> importMetadata(List<dynamic> books, Map<String, dynamic> aliases) async {
    return _transaction('importMetadata', () async {
      var conflicts = 0, downloaded = 0, skipped = 0, downloadedBooks = 0;
      for (final alias in aliases.entries) {
        await _db.customStatement('INSERT OR REPLACE INTO sync_entry_alias VALUES (?,?)', [alias.key, alias.value as String]);
      }
      for (final raw in books) {
        final b = Map<String, dynamic>.from(raw as Map);
        final id = b['client_id'] as String;
        if ((await _select('SELECT id FROM sync_hidden WHERE id=?', [id])).isNotEmpty) {
          skipped += (b['entries'] as List).length;
          continue;
        }
        final existing = await _select('SELECT * FROM notebooks WHERE id=?', [id]);
        if (existing.isEmpty) {
          await saveNotebook(id, b['name'] as String, b['color'] as int);
          downloadedBooks++;
          if (b['symbol'] != null) await _db.customStatement('INSERT OR IGNORE INTO managed_notebooks VALUES (?,?)', [id,b['symbol']]);
        } else if (existing.first['name'] != b['name'] || existing.first['color'] != b['color']) {
          conflicts++;
        }
        for (final rawEntry in b['entries'] as List) {
          final e = Map<String, dynamic>.from(rawEntry as Map);
          final date = e['date'] as String;
          final cloudId = e['id'] as String;
          final local = await _select('SELECT e.* FROM entries e LEFT JOIN sync_entry_alias a ON a.local_id=e.id WHERE e.notebook_id=? AND (e.id=? OR a.cloud_id=?)', [id,cloudId,cloudId]);
          if (local.isNotEmpty) {
            if (local.any((r) => r['title'] != e['title'] || r['date'] != date)) conflicts++;
            skipped++;
            continue;
          }
          if ((await _select('SELECT id FROM sync_hidden WHERE id IN (?,?)', ['entry/$cloudId','$id/$date'])).isNotEmpty) {
            skipped++;
            continue;
          }
          await saveEntry(id, cloudId, e['title'] as String, date);
          await _db.customStatement('INSERT OR REPLACE INTO sync_entry_alias VALUES (?,?)', [cloudId,cloudId]);
          if (e['daily'] == true) await _db.customStatement('INSERT OR IGNORE INTO sync_daily VALUES (?)', [cloudId]);
          downloaded++;
        }
      }
      return {'conflicts': conflicts, 'downloaded': downloaded, 'downloadedBooks': downloadedBooks, 'skipped': skipped};
    });
  }

  Future<List<Map<String, Object?>>> fieldSnapshot() => _select(
    "SELECT j.kind, CASE WHEN j.kind='entry' THEN COALESCE(a.cloud_id,j.id) ELSE j.id END AS id,j.field,j.value,j.stamp FROM sync_fields j LEFT JOIN sync_entry_alias a ON j.kind='entry' AND a.local_id=j.id", []);

  Future<bool> applyFields(List<dynamic> rows) async => _transaction('applyFields', () async {
    var changed = false;
    await _db.customStatement('UPDATE sync_field_guard SET importing=1');
    try {
      for (final raw in rows) {
        final r = Map<String,dynamic>.from(raw as Map);
        final kind = r['kind'] as String, id = r['id'] as String, field = r['field'] as String;
        final table = switch (kind) { 'book' => 'notebooks', 'entry' => 'entries', 'page' => 'pages', _ => '' };
        if (!(switch (kind) { 'book' => ['name','color'], 'entry' => ['title','date'], 'page' => ['position'], _ => <String>[] }).contains(field)) continue;
        final targets = await _select(kind == 'entry' ? 'SELECT e.id,e.$field AS value FROM entries e LEFT JOIN sync_entry_alias a ON a.local_id=e.id WHERE e.id=? OR a.cloud_id=?' : 'SELECT id,$field AS value FROM $table WHERE id=?', kind == 'entry' ? [id,id] : [id]);
        for (final target in targets) {
          final local = target['id'] as String;
          final pending = await _select('SELECT stamp,value FROM sync_fields WHERE kind=? AND id=? AND field=?', [kind,local,field]);
          final stamp = r['stamp'] as String, value = r['value'] as String;
          if (pending.isNotEmpty) {
            final cmp = (pending.first['stamp'] as String).compareTo(stamp);
            if (cmp > 0 || (cmp == 0 && (pending.first['value'] as String).compareTo(value) > 0)) continue;
          }
          if (target['value'].toString() != value) {
            await _db.customStatement('UPDATE $table SET $field=? WHERE id=?', [field == 'color' || field == 'position' ? int.parse(value) : value,local]);
            changed = true;
          }
          await _db.customStatement('DELETE FROM sync_fields WHERE kind=? AND id=? AND field=?', [kind,local,field]);
        }
      }
    } finally { await _db.customStatement('UPDATE sync_field_guard SET importing=0'); }
    return changed;
  });

  Future<List<String>> deletionSnapshot() async =>
      (await _select('SELECT h.id FROM sync_hidden h WHERE NOT EXISTS (SELECT 1 FROM sync_edit_wait w JOIN pages p ON p.id=w.replacement_id WHERE w.hidden_id=h.id)', [])).map((r) => r['id'] as String).toList();

  // An edit hides the old ID locally immediately, but its cloud tombstone
  // is sent only after the new images have been acknowledged by the server.
  Future<void> _deferEditDeletion(String old, List<String> replacements) async {
    final ancestors = await _select('SELECT hidden_id FROM sync_edit_wait WHERE replacement_id=?', [old]);
    await _db.customStatement('DELETE FROM sync_edit_wait WHERE replacement_id=?', [old]);
    for (final hidden in {'page/$old', ...ancestors.map((r) => r['hidden_id'] as String)}) {
      for (final replacement in replacements) {
        await _db.customStatement('INSERT OR IGNORE INTO sync_edit_wait VALUES (?,?)', [hidden,replacement]);
      }
    }
  }

  Future<void> acknowledgePageUpload(String id) => acknowledgePageUploads({id});

  Future<void> acknowledgePageUploads(Set<String> ids) async {
    if (ids.isEmpty) return;
    await _transaction('acknowledgePageUploads', () async {
      final pending = await _select('SELECT DISTINCT replacement_id FROM sync_edit_wait', []);
      for (final row in pending) {
        final id = row['replacement_id'] as String;
        if (ids.contains(id)) {
          await _db.customStatement('DELETE FROM sync_edit_wait WHERE replacement_id=?', [id]);
        }
      }
    });
  }
  Future<bool> isHidden(String id) async => (await _select('SELECT id FROM sync_hidden WHERE id=?', [id])).isNotEmpty;
  Future<bool> applyCloudDeletions(List<dynamic> keys) async {
    return _transaction('applyCloudDeletions', () async {
      var changed = false;
      for (final raw in keys) {
        final key = raw as String;
        await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', [key]);
        if (key.startsWith('entry/')) {
          final id = key.substring(6);
          final rows = await _select('SELECT e.id FROM entries e LEFT JOIN sync_entry_alias a ON a.local_id=e.id WHERE e.id=? OR a.cloud_id=?', [id,id]);
          for (final row in rows) {
            final local = row['id'] as String;
            await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', ['entry/$local']);
            await _db.customStatement('DELETE FROM entries WHERE id=?', [local]);
            changed = true;
          }
        } else if (key.startsWith('page/')) {
          final id = key.substring(5);
          if ((await _select('SELECT id FROM pages WHERE id=?', [id])).isNotEmpty) {
            await _db.customStatement('DELETE FROM pages WHERE id=?', [id]);
            changed = true;
          }
        } else if (!key.contains('/')) {
          if ((await _select('SELECT id FROM notebooks WHERE id=?', [key])).isNotEmpty) {
            await _db.customStatement('DELETE FROM notebooks WHERE id=?', [key]);
            changed = true;
          }
        }
      }
      return changed;
    });
  }

  Future<void> deleteNotebook(String id) async {
    await _transaction('deleteNotebook', () async {
      await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', [id]);
      await _db.customStatement('DELETE FROM notebooks WHERE id=?', [id]);
    });
  }

  Future<List<NoteEntry>> entries(String id) async =>
      (await _select(
            'SELECT * FROM entries WHERE notebook_id=? ORDER BY date DESC, title',
            [id],
          ))
          .map(
            (r) => NoteEntry(
              r['id'] as String,
              r['title'] as String,
              r['date'] as String,
            ),
          )
          .toList();
  Future<void> saveEntry(
    String notebook,
    String? id,
    String title,
    String date,
  ) async {
    await _db.customStatement(
      'INSERT INTO entries VALUES (?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,date=excluded.date',
      [id ?? _uuid.v4(), notebook, title, date],
    );
  }

  Future<void> deleteEntry(String id) async {
    await _transaction('deleteEntry', () async {
      final rows = await _select('SELECT cloud_id FROM sync_entry_alias WHERE local_id=?', [id]);
      for (final r in rows) { await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', ['entry/${r['cloud_id']}']); }
      await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', ['entry/$id']);
      await _db.customStatement('DELETE FROM entries WHERE id=?', [id]);
    });
  }

  PageOrigin? _decodeOrigin(Object? encoded) => encoded == null ? null :
      PageOrigin.fromJson(jsonDecode(encoded as String) as Map);

  Future<PageOrigin?> _originForPage(String id) async {
    final rows = await _select('SELECT origin_json FROM page_origins WHERE page_id=?', [id]);
    return rows.isEmpty ? null : _decodeOrigin(rows.first['origin_json']);
  }

  Future<void> _writeOrigin(String id, PageOrigin? origin) async {
    if (origin != null) {
      await _db.customStatement(
        'INSERT INTO page_origins(page_id,source_page_id,origin_json) VALUES (?,?,?) ON CONFLICT(page_id) DO UPDATE SET source_page_id=excluded.source_page_id,origin_json=excluded.origin_json',
        [id, origin.sourcePageId, jsonEncode(origin.toJson())]);
    }
  }

  Future<List<NotePage>> pages(String id) async => (await _select(
    'SELECT p.id,p.bytes,o.origin_json,EXISTS(SELECT 1 FROM page_edit_parts h WHERE h.page_id=p.id) AS edited FROM pages p LEFT JOIN page_origins o ON o.page_id=p.id WHERE p.entry_id=? ORDER BY p.position,p.id',
    [id],
  )).map((r) => NotePage(r['id'] as String, r['bytes'] as Uint8List, r['edited'] == 1, _decodeOrigin(r['origin_json']))).toList();

  /// Copy only verified, explicitly selected bytes into a personal notebook.
  /// This operation is all-or-nothing; images, attribution and no-note
  /// changes are committed together. Existing copies (including edits) skip.
  Future<int> copySharedPages(String book, String date, List<SharedPageDraft> drafts,
      {bool Function()? stillAuthorized}) async {
    if (drafts.isEmpty) return 0;
    for (final draft in drafts) {
      if (draft.origin.sourceDate != date || draft.bytes.isEmpty ||
          draft.bytes.length > 20 * 1024 * 1024) {
        throw StateError('Ungültige übernommene Seite');
      }
    }
    void check() {
      if (stillAuthorized != null && !stillAuthorized()) {
        throw StateError('Übernahme wurde unterbrochen');
      }
    }
    return _transaction('copySharedPages', () async {
      check();
      if ((await _select('SELECT id FROM notebooks WHERE id=?', [book])).isEmpty ||
          await isHidden(book)) throw StateError('Zielheft nicht mehr vorhanden');
      final entry = await _editTarget('', '', book, date);
      var imported = 0;
      for (final draft in drafts) {
        check();
        final source = draft.origin.sourcePageId;
        final existing = await _select(
          'SELECT p.id FROM page_origins o JOIN pages p ON p.id=o.page_id JOIN entries e ON e.id=p.entry_id WHERE e.notebook_id=? AND e.date=? AND o.source_page_id=? LIMIT 1',
          [book, date, source]);
        if (existing.isNotEmpty) continue;
        // A recipient-owned UUID, stable across devices for the same target.
        // Deleted copies can be intentionally imported again under a new ID.
        final account = owner ?? (_isolated ? 'test-account' : '');
        if (account.isEmpty) throw StateError('Konto fehlt');
        final base = _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8',
          'school-buddy/copy/$account/$book/$date/$source');
        final id = await nextLiveId(base, prefix: 'page/');
        if ((await _select('SELECT id FROM pages WHERE id=?', [id])).isNotEmpty) {
          continue;
        }
        await _insertEditedPage(entry, draft.bytes, origin: draft.origin, pageId: id);
        imported++;
      }
      check();
      return imported;
    });
  }
  Future<void> addPage(String entry, Uint8List bytes) => addPages(entry, [bytes]);

  Future<void> addPages(String entry, List<Uint8List> images) async {
    if (images.isEmpty) return;
    await _transaction('addPages', () async {
      if ((await _select('SELECT id FROM entries WHERE id=?', [entry])).isEmpty) {
        throw StateError('Mitschrift nicht mehr vorhanden');
      }
      for (final bytes in images) {
        await _db.customStatement(
          'INSERT INTO pages SELECT ?,?,?,COALESCE(MAX(position),-1)+1 FROM pages WHERE entry_id=?',
          [_uuid.v4(), entry, bytes, entry],
        );
      }
      await _db.customStatement('DELETE FROM no_notes WHERE EXISTS (SELECT 1 FROM entries e WHERE e.id=? AND e.notebook_id=no_notes.notebook_id AND e.date=no_notes.date)', [entry]);
    });
  }

  // All edited pages are new immutable images. The original and the undo
  // mapping stay in the account-scoped local database, never in the manifest.
  Future<Map<String, Object?>> _pageEditSource(String entry, String date) async {
    final rows = await _select('SELECT * FROM entries WHERE id=?', [entry]);
    if (rows.isEmpty || rows.first['date'] != date) {
      throw StateError('Die Mitschrift wurde inzwischen geändert. Bitte erneut öffnen.');
    }
    return rows.first;
  }

  Future<String> _editTarget(String entry, String sourceDate, String book, String date) async {
    final day = DateTime.tryParse(date);
    if (day == null || day.toIso8601String().substring(0, 10) != date) {
      throw StateError('Ungültiges Datum');
    }
    if (date == sourceDate) return entry;
    // Same deterministic daily identity and deletion rules as the day view.
    // Called inside the surrounding local transaction.
    final existing = await entries(book);
    for (final e in existing) {
      if (e.date == date) return e.id;
    }
    final base = _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'school-buddy/daily/$book/$date');
    final id = await nextLiveId(base, prefix: 'entry/');
    await saveEntry(book, id, 'Mitschrift', date);
    await _db.customStatement('INSERT OR IGNORE INTO sync_daily VALUES (?)', [id]);
    return id;
  }

  Future<String> _insertEditedPage(String entry, Uint8List bytes, {PageOrigin? origin, String? pageId}) async {
    if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
      throw StateError('Ungültige Bildgröße (max. 20 MB)');
    }
    final id = pageId ?? _uuid.v4();
    await _db.customStatement(
      'INSERT INTO pages SELECT ?,?,?,COALESCE(MAX(position),-1)+1 FROM pages WHERE entry_id=?',
      [id, entry, bytes, entry],
    );
    await _writeOrigin(id, origin);
    await _db.customStatement('DELETE FROM no_notes WHERE EXISTS (SELECT 1 FROM entries e WHERE e.id=? AND e.notebook_id=no_notes.notebook_id AND e.date=no_notes.date)', [entry]);
    return id;
  }

  Future<List<String>> _pageOrder(String entry) async =>
      (await _select('SELECT id FROM pages WHERE entry_id=? ORDER BY position,id', [entry]))
          .map((r) => r['id'] as String).toList();

  Future<void> _writePageOrder(List<String> ids) async {
    for (var i = 0; i < ids.length; i++) {
      await _db.customStatement('UPDATE pages SET position=? WHERE id=? AND position<>?', [i, ids[i], i]);
    }
  }

  Future<void> _recordEdit(String entry, Uint8List original, int position,
      List<String> parts, {String? priorPage}) async {
    final edit = _uuid.v4();
    await _db.customStatement('INSERT INTO page_edit_history VALUES (?,?,?,?,?)',
        [edit, entry, original, position, priorPage]);
    for (final id in parts) {
      await _db.customStatement('INSERT INTO page_edit_parts VALUES (?,?)', [edit, id]);
    }
  }

  Future<void> saveEditedScan(String entry, String sourceDate, List<PageDraft> drafts) async {
    if (drafts.isEmpty) return;
    await _transaction('saveEditedScan', () async {
      final source = await _pageEditSource(entry, sourceDate);
      final book = source['notebook_id'] as String;
      final groups = Map<Uint8List, List<String>>.identity();
      final groupPositions = Map<Uint8List, int>.identity();
      final changed = Set<Uint8List>.identity();
      var sourceCount = (await _pageOrder(entry)).length;
      for (final draft in drafts) {
        final target = await _editTarget(entry, sourceDate, book, draft.date);
        final id = await _insertEditedPage(target, draft.bytes);
        final original = draft.original;
        if (original != null) {
          groupPositions.putIfAbsent(original, () => sourceCount);
          (groups[original] ??= []).add(id);
          if (!identical(original, draft.bytes) || target != entry) changed.add(original);
        }
        if (target == entry) sourceCount++;
      }
      for (final original in changed) {
        await _recordEdit(entry, original, groupPositions[original]!, groups[original]!);
      }
    });
  }

  Future<void> replacePage(String entry, String sourceDate, String page,
      List<PageDraft> drafts) async {
    if (drafts.isEmpty) throw StateError('Keine Seiten ausgewählt');
    await _transaction('replacePage', () async {
      final source = await _pageEditSource(entry, sourceDate);
      final rows = await _select('SELECT bytes FROM pages WHERE id=? AND entry_id=?', [page, entry]);
      if (rows.isEmpty) throw StateError('Die Seite wurde inzwischen gelöscht.');
      final order = await _pageOrder(entry);
      final position = order.indexOf(page);
      final origin = await _originForPage(page);
      final inserted = <String>[];
      final inSource = <String>[];
      for (final draft in drafts) {
        final target = await _editTarget(entry, sourceDate, source['notebook_id'] as String, draft.date);
        final id = await _insertEditedPage(target, draft.bytes, origin: origin);
        inserted.add(id);
        if (target == entry) inSource.add(id);
      }
      await _recordEdit(entry, rows.first['bytes'] as Uint8List, position, inserted, priorPage: page);
      await _deferEditDeletion(page, inserted);
      await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', ['page/$page']);
      await _db.customStatement('DELETE FROM pages WHERE id=?', [page]);
      order.replaceRange(position, position + 1, inSource);
      await _writePageOrder(order);
    });
  }

  Future<void> undoPageEdit(String page) async {
    await _transaction('undoPageEdit', () async {
      final history = await _select('SELECT h.* FROM page_edit_history h JOIN page_edit_parts p ON p.edit_id=h.id WHERE p.page_id=?', [page]);
      if (history.isEmpty) throw StateError('Kein lokales Original vorhanden.');
      final h = history.first;
      final edit = h['id'] as String, entry = h['entry_id'] as String;
      if ((await _select('SELECT id FROM entries WHERE id=?', [entry])).isEmpty) {
        throw StateError('Die ursprüngliche Mitschrift wurde gelöscht.');
      }
      final parts = await _select('SELECT p.page_id,s.entry_id FROM page_edit_parts p LEFT JOIN pages s ON s.id=p.page_id WHERE p.edit_id=?', [edit]);
      if (parts.any((p) => p['entry_id'] == null)) {
        throw StateError('Ein Teil wurde bereits bearbeitet oder gelöscht. Bitte zuerst die spätere Bearbeitung rückgängig machen.');
      }
      final ids = parts.map((p) => p['page_id'] as String).toSet();
      final order = await _pageOrder(entry);
      final first = order.indexWhere(ids.contains);
      order.removeWhere(ids.contains);
      final position = (first < 0 ? h['position'] as int : first).clamp(0, order.length).toInt();
      final origin = await _originForPage(page);
      final restored = await _insertEditedPage(entry, h['original_bytes'] as Uint8List, origin: origin);
      for (final id in ids) {
        await _deferEditDeletion(id, [restored]);
        await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', ['page/$id']);
        await _db.customStatement('DELETE FROM pages WHERE id=?', [id]);
      }
      order.insert(position, restored);
      await _writePageOrder(order);
      await _db.customStatement('DELETE FROM page_edit_parts WHERE edit_id=?', [edit]);
      await _db.customStatement('DELETE FROM page_edit_history WHERE id=?', [edit]);
      // Reconnect an earlier edit so multiple consecutive edits can be undone.
      if (h['prior_page_id'] != null) {
        await _db.customStatement('UPDATE page_edit_parts SET page_id=? WHERE page_id=?', [restored, h['prior_page_id']]);
      }
    });
  }

  /// Resolve only a previously synchronized local entry. A local entry UUID
  /// is not necessarily the cloud entry UUID.
  Future<String?> cloudEntryId(String localEntry) async {
    final rows = await _select(
      'SELECT a.cloud_id FROM sync_entry_alias a JOIN entries e ON e.id=a.local_id WHERE a.local_id=?',
      [localEntry],
    );
    return rows.isEmpty ? null : rows.first['cloud_id'] as String;
  }

  Future<List<String>> pageIds(String entry) => _pageOrder(entry);

  Future<List<Map<String, Object?>>> pageManifest() => _select(
    'SELECT p.id,p.position,a.cloud_id,o.origin_json FROM pages p JOIN sync_entry_alias a ON a.local_id=p.entry_id LEFT JOIN page_origins o ON o.page_id=p.id', []);
  Future<Uint8List?> pageBytes(String id) async {
    final rows = await _select('SELECT bytes FROM pages WHERE id=?', [id]);
    return rows.isEmpty ? null : rows.first['bytes'] as Uint8List;
  }
  Future<bool> importCloudPage(String id, String cloudEntry, int position, Uint8List bytes, {PageOrigin? origin}) async {
    return _transaction('importCloudPage', () async {
      if ((await _select('SELECT id FROM pages WHERE id=? UNION SELECT id FROM sync_hidden WHERE id=?', [id,'page/$id'])).isNotEmpty) return false;
      final parents = await _select('SELECT e.id FROM entries e JOIN sync_entry_alias a ON a.local_id=e.id WHERE a.cloud_id=? ORDER BY e.id LIMIT 2', [cloudEntry]);
      if (parents.length != 1) return false;
      final entry = parents.first['id'] as String;
      await _db.customStatement('INSERT INTO pages(id,entry_id,bytes,position) VALUES (?,?,?,?)', [id,entry,bytes,position]);
      await _writeOrigin(id, origin);
      await _db.customStatement('DELETE FROM no_notes WHERE EXISTS (SELECT 1 FROM entries e WHERE e.id=? AND e.notebook_id=no_notes.notebook_id AND e.date=no_notes.date)', [entry]);
      return true;
    });
  }
  /// Older clients may already have downloaded a page without attribution.
  /// Recover the immutable cloud origin when a newer client syncs it again.
  Future<bool> applyRemoteOrigin(String id, PageOrigin origin) async {
    return _transaction('applyRemoteOrigin', () async {
      if ((await _select('SELECT id FROM pages WHERE id=?', [id])).isEmpty) return false;
      final previous = await _originForPage(id);
      if (previous != null && jsonEncode(previous.toJson()) == jsonEncode(origin.toJson())) return false;
      await _writeOrigin(id, origin);
      return true;
    });
  }

  Future<bool> canImportCloudPage(String id, String cloudEntry) async {
    if ((await _select('SELECT id FROM pages WHERE id=? UNION SELECT id FROM sync_hidden WHERE id=?', [id,'page/$id'])).isNotEmpty) return false;
    return (await _select('SELECT e.id FROM entries e JOIN sync_entry_alias a ON a.local_id=e.id WHERE a.cloud_id=? LIMIT 2', [cloudEntry])).length == 1;
  }

  Future<void> deletePage(String id) async {
    await _transaction('deletePage', () async {
      await _db.customStatement('INSERT OR IGNORE INTO sync_hidden VALUES (?)', ['page/$id']);
      await _db.customStatement('DELETE FROM pages WHERE id=?', [id]);
    });
  }

  Future<void> reorder(List<NotePage> pages) async {
    if (pages.isEmpty) return;
    final cases = List.filled(pages.length, 'WHEN ? THEN ?').join(' ');
    final placeholders = List.filled(pages.length, '?').join(',');
    await _db.customStatement(
      'UPDATE pages SET position=CASE id $cases END WHERE id IN ($placeholders)',
      [
        for (var i = 0; i < pages.length; i++) ...[pages[i].id, i],
        ...pages.map((p) => p.id),
      ],
    );
  }
}

class _SharedDatabase {
  _SharedDatabase(this.db);
  final _SchoolDatabase db;
  int users = 1;
}

class _SchoolDatabase extends GeneratedDatabase {
  _SchoolDatabase(QueryExecutor executor) : super(executor);

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  int get schemaVersion => 9;

  Future<void> ensureManagedSchema() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS managed_notebooks(id TEXT PRIMARY KEY REFERENCES notebooks(id) ON DELETE CASCADE,symbol TEXT NOT NULL)',
      [],
    );
    await customStatement('CREATE TABLE IF NOT EXISTS sync_entry_alias(local_id TEXT PRIMARY KEY,cloud_id TEXT NOT NULL)', []);
    await customStatement('CREATE TABLE IF NOT EXISTS sync_daily(id TEXT PRIMARY KEY)', []);
    await customStatement('CREATE TABLE IF NOT EXISTS sync_hidden(id TEXT PRIMARY KEY)', []);
    await customStatement('CREATE TABLE IF NOT EXISTS no_notes(notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,date TEXT NOT NULL,PRIMARY KEY(notebook_id,date))', []);
  }
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 7) await ensureManagedSchema();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys=ON', []);
      await customStatement('PRAGMA busy_timeout=5000', []);
      await customStatement(
        'CREATE TABLE IF NOT EXISTS notebooks(id TEXT PRIMARY KEY,name TEXT NOT NULL,color INTEGER NOT NULL)',
        [],
      );
      await ensureManagedSchema();
      await customStatement(
        'CREATE TABLE IF NOT EXISTS entries(id TEXT PRIMARY KEY,notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,title TEXT NOT NULL,date TEXT NOT NULL)',
        [],
      );
      await customStatement(
        'CREATE TABLE IF NOT EXISTS pages(id TEXT PRIMARY KEY,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,bytes BLOB NOT NULL,position INTEGER NOT NULL)',
        [],
      );
      await customStatement('CREATE TABLE IF NOT EXISTS page_origins(page_id TEXT PRIMARY KEY REFERENCES pages(id) ON DELETE CASCADE,source_page_id TEXT NOT NULL,origin_json TEXT NOT NULL)');
      await customStatement('CREATE INDEX IF NOT EXISTS page_origins_source_idx ON page_origins(source_page_id)');
      await customStatement('CREATE TABLE IF NOT EXISTS page_edit_history(id TEXT PRIMARY KEY,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,original_bytes BLOB NOT NULL,position INTEGER NOT NULL,prior_page_id TEXT)');
      await customStatement('CREATE TABLE IF NOT EXISTS sync_edit_wait(hidden_id TEXT NOT NULL,replacement_id TEXT NOT NULL,PRIMARY KEY(hidden_id,replacement_id))');
      await customStatement('CREATE TABLE IF NOT EXISTS page_edit_parts(edit_id TEXT NOT NULL REFERENCES page_edit_history(id) ON DELETE CASCADE,page_id TEXT PRIMARY KEY)');
      await customStatement('CREATE TABLE IF NOT EXISTS sync_no_notes(notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,date TEXT NOT NULL,value INTEGER NOT NULL,stamp TEXT NOT NULL,PRIMARY KEY(notebook_id,date))');
      await customStatement("INSERT OR IGNORE INTO sync_no_notes SELECT notebook_id,date,1,'2000-01-01T00:00:00.000Z' FROM no_notes");
      await customStatement("CREATE TRIGGER IF NOT EXISTS sync_no_notes_photo AFTER INSERT ON pages BEGIN INSERT INTO sync_no_notes SELECT e.notebook_id,e.date,0,strftime('%Y-%m-%dT%H:%M:%fZ','now') FROM entries e JOIN no_notes n ON n.notebook_id=e.notebook_id AND n.date=e.date WHERE e.id=NEW.entry_id ON CONFLICT(notebook_id,date) DO UPDATE SET value=0,stamp=excluded.stamp; END");
      await customStatement('CREATE TABLE IF NOT EXISTS sync_fields(kind TEXT NOT NULL,id TEXT NOT NULL,field TEXT NOT NULL,value TEXT NOT NULL,stamp TEXT NOT NULL,PRIMARY KEY(kind,id,field))');
      await customStatement('CREATE TABLE IF NOT EXISTS sync_field_guard(importing INTEGER NOT NULL)');
      await customStatement('INSERT INTO sync_field_guard SELECT 0 WHERE NOT EXISTS (SELECT 1 FROM sync_field_guard)');
      for (final spec in [('notebooks','book','name'),('notebooks','book','color'),('entries','entry','title'),('entries','entry','date'),('pages','page','position')]) {
        final (table,kind,field) = spec;
        await customStatement("CREATE TRIGGER IF NOT EXISTS sync_edit_${table}_$field AFTER UPDATE OF $field ON $table WHEN OLD.$field IS NOT NEW.$field AND (SELECT importing FROM sync_field_guard)=0 BEGIN INSERT INTO sync_fields VALUES ('$kind',NEW.id,'$field',CAST(NEW.$field AS TEXT),strftime('%Y-%m-%dT%H:%M:%fZ','now')) ON CONFLICT(kind,id,field) DO UPDATE SET value=excluded.value,stamp=excluded.stamp; END");
      }

    },
  );
}
