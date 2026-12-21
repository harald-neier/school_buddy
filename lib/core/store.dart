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
  SchoolStore({String? owner}) : _db = _SchoolDatabase(driftDatabase(
    name: owner == null ? 'school_buddy' : 'school_buddy_$owner',
    web: DriftWebOptions(
      sqlite3Wasm: Uri.base.resolve('sqlite3.wasm'),
      driftWorker: Uri.base.resolve('drift_worker.js'),
    ),
  ));
  final _SchoolDatabase _db;
  Future<void> close() => _db.close();
  final _uuid = const Uuid();
  Future<void> open() async {
    await _db.customSelect('SELECT 1').get();
    await _db.ensureManagedSchema();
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
  Future<Notebook> ensureManagedNotebook(String subject, String year, String name, int color, String symbol) async {
    final id = managedId(subject, year);
    await _db.transaction(() async {
      await saveNotebook(id, name, color);
      await _db.customStatement('INSERT INTO managed_notebooks(id,symbol) VALUES (?,?) ON CONFLICT(id) DO UPDATE SET symbol=excluded.symbol', [id,symbol]);
    });
    return Notebook(id, name, color, symbol);
  }
  Future<NoteEntry> ensureDailyEntry(String notebook, String date) async {
    return _db.transaction(() async {
      final existing = await entries(notebook);
      for (final entry in existing) {
        if (entry.date == date) return entry;
      }
      final id = _uuid.v4();
      await saveEntry(notebook, id, 'Mitschrift', date);
      return NoteEntry(id, 'Mitschrift', date);
    });
  }

  Future<bool> noNotes(String book, String date) async =>
      (await _select('SELECT notebook_id FROM no_notes WHERE notebook_id=? AND date=?', [book,date])).isNotEmpty;
  Future<void> setNoNotes(String book, String date, bool value) async {
    await _db.transaction(() async {
      if (value) {
        final existing = await _select('SELECT p.id FROM pages p JOIN entries e ON e.id=p.entry_id WHERE e.notebook_id=? AND e.date=? LIMIT 1', [book,date]);
        if (existing.isNotEmpty) throw StateError('Es sind bereits Seiten vorhanden.');
        await _db.customStatement('INSERT OR IGNORE INTO no_notes(notebook_id,date) VALUES (?,?)', [book,date]);
      } else {
        await _db.customStatement('DELETE FROM no_notes WHERE notebook_id=? AND date=?', [book,date]);
      }
    });
  }
  Future<int> dailyPageCount(String book, String date) async =>
      (await _select('SELECT COUNT(*) AS n FROM pages p JOIN entries e ON e.id=p.entry_id WHERE e.notebook_id=? AND e.date=?', [book,date])).first['n'] as int;

  Future<void> deleteNotebook(String id) async {
    await _db.customStatement('DELETE FROM notebooks WHERE id=?', [id]);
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
    final duplicates = (await entries(notebook)).where((e) => e.date == date && e.id != id);
    if (duplicates.isNotEmpty) throw StateError('Für dieses Datum existiert bereits eine Mitschrift.');
    await _db.customStatement(
      'INSERT INTO entries VALUES (?,?,?,?) ON CONFLICT(id) DO UPDATE SET title=excluded.title,date=excluded.date',
      [id ?? _uuid.v4(), notebook, title, date],
    );
  }

  Future<void> deleteEntry(String id) async {
    await _db.customStatement('DELETE FROM entries WHERE id=?', [id]);
  }

  Future<List<NotePage>> pages(String id) async => (await _select(
    'SELECT id,bytes FROM pages WHERE entry_id=? ORDER BY position',
    [id],
  )).map((r) => NotePage(r['id'] as String, r['bytes'] as Uint8List)).toList();
  Future<void> addPage(String entry, Uint8List bytes) async {
    await _db.transaction(() async {
    await _db.customStatement(
      'INSERT INTO pages SELECT ?,?,?,COALESCE(MAX(position),-1)+1 FROM pages WHERE entry_id=?',
      [_uuid.v4(), entry, bytes, entry],
    );
    await _db.customStatement('DELETE FROM no_notes WHERE EXISTS (SELECT 1 FROM entries e WHERE e.id=? AND e.notebook_id=no_notes.notebook_id AND e.date=no_notes.date)', [entry]);
    });
  }

  Future<void> deletePage(String id) async {
    await _db.customStatement('DELETE FROM pages WHERE id=?', [id]);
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

class _SchoolDatabase extends GeneratedDatabase {
  _SchoolDatabase(QueryExecutor executor) : super(executor);

  @override
  Iterable<TableInfo<Table, Object?>> get allTables => const [];

  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => const [];

  @override
  int get schemaVersion => 3;

  Future<void> ensureManagedSchema() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS managed_notebooks(id TEXT PRIMARY KEY REFERENCES notebooks(id) ON DELETE CASCADE,symbol TEXT NOT NULL)',
      [],
    );
    await customStatement('CREATE TABLE IF NOT EXISTS no_notes(notebook_id TEXT NOT NULL REFERENCES notebooks(id) ON DELETE CASCADE,date TEXT NOT NULL,PRIMARY KEY(notebook_id,date))', []);
  }
  @override
  MigrationStrategy get migration => MigrationStrategy(
    onUpgrade: (m, from, to) async {
      if (from < 3) await ensureManagedSchema();
    },
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys=ON', []);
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
    },
  );
}
