import 'dart:async';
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
  const NotePage(this.id, this.bytes);
  final String id;
  final Uint8List bytes;
}

class SchoolStore {
  SchoolStore({this.owner}) : _shared = _acquire(owner);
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

  String managedId(String subject, String year) => _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'school-buddy/$year/$subject');
  Future<String> nextLiveId(String base, {String prefix = ''}) async {
    var id = base;
    while (await isHidden('$prefix$id')) {
      id = _uuid.v5('6ba7b811-9dad-11d1-80b4-00c04fd430c8', 'school-buddy/replacement/$id');
    }
    return id;
  }
  Future<Notebook> ensureManagedNotebook(String subject, String year, String name, int color, String symbol, {bool recreate = false}) async {
    return _transaction('ensureManagedNotebook', () async {
      final base = managedId(subject, year);
      final id = await nextLiveId(base);
      if (id != base && !recreate && (await _select('SELECT id FROM notebooks WHERE id=?', [id])).isEmpty) {
        return Notebook(id, name, color, symbol);
      }
      final existing = await _select('SELECT n.name,n.color,m.symbol FROM notebooks n LEFT JOIN managed_notebooks m ON m.id=n.id WHERE n.id=?', [id]);
      if (existing.isEmpty) await saveNotebook(id, name, color);
      if (existing.isEmpty || existing.first['symbol'] != symbol) await _db.customStatement('INSERT INTO managed_notebooks(id,symbol) VALUES (?,?) ON CONFLICT(id) DO UPDATE SET symbol=excluded.symbol', [id,symbol]);
      return Notebook(id, existing.isEmpty ? name : existing.first['name'] as String, existing.isEmpty ? color : existing.first['color'] as int, symbol);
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
      (await _select('SELECT id FROM sync_hidden', [])).map((r) => r['id'] as String).toList();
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

  Future<List<NotePage>> pages(String id) async => (await _select(
    'SELECT id,bytes FROM pages WHERE entry_id=? ORDER BY position,id',
    [id],
  )).map((r) => NotePage(r['id'] as String, r['bytes'] as Uint8List)).toList();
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

  Future<List<Map<String, Object?>>> pageManifest() => _select(
    'SELECT p.id,p.position,a.cloud_id FROM pages p JOIN sync_entry_alias a ON a.local_id=p.entry_id', []);
  Future<Uint8List?> pageBytes(String id) async {
    final rows = await _select('SELECT bytes FROM pages WHERE id=?', [id]);
    return rows.isEmpty ? null : rows.first['bytes'] as Uint8List;
  }
  Future<bool> importCloudPage(String id, String cloudEntry, int position, Uint8List bytes) async {
    return _transaction('importCloudPage', () async {
      if ((await _select('SELECT id FROM pages WHERE id=? UNION SELECT id FROM sync_hidden WHERE id=?', [id,'page/$id'])).isNotEmpty) return false;
      final parents = await _select('SELECT e.id FROM entries e JOIN sync_entry_alias a ON a.local_id=e.id WHERE a.cloud_id=? ORDER BY e.id LIMIT 2', [cloudEntry]);
      if (parents.length != 1) return false;
      final entry = parents.first['id'] as String;
      await _db.customStatement('INSERT INTO pages(id,entry_id,bytes,position) VALUES (?,?,?,?)', [id,entry,bytes,position]);
      await _db.customStatement('DELETE FROM no_notes WHERE EXISTS (SELECT 1 FROM entries e WHERE e.id=? AND e.notebook_id=no_notes.notebook_id AND e.date=no_notes.date)', [entry]);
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
  int get schemaVersion => 7;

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
