import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:uuid/uuid.dart';

class Notebook {
  const Notebook(this.id, this.name, this.color);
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
      (await _select('SELECT * FROM notebooks ORDER BY name', []))
          .map(
            (r) => Notebook(
              r['id'] as String,
              r['name'] as String,
              r['color'] as int,
            ),
          )
          .toList();
  Future<void> saveNotebook(String? id, String name, int color) async {
    await _db.customStatement(
      'INSERT INTO notebooks VALUES (?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name,color=excluded.color',
      [id ?? _uuid.v4(), name, color],
    );
  }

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
    await _db.customStatement(
      'INSERT INTO pages SELECT ?,?,?,COALESCE(MAX(position),-1)+1 FROM pages WHERE entry_id=?',
      [_uuid.v4(), entry, bytes, entry],
    );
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
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (details) async {
      await customStatement('PRAGMA foreign_keys=ON', []);
      await customStatement(
        'CREATE TABLE IF NOT EXISTS notebooks(id TEXT PRIMARY KEY,name TEXT NOT NULL,color INTEGER NOT NULL)',
        [],
      );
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
