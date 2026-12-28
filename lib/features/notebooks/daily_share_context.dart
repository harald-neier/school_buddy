import 'dart:convert';

typedef DailyShareKey = (String, String, String);

/// Only a share's public classroom catalog metadata, never its image paths.
class DailyShare {
  const DailyShare({
    required this.id,
    required this.key,
    required this.author,
    required this.className,
    required this.pageCount,
    this.typeId,
    this.typeName,
  });

  factory DailyShare.fromRow(Map row) {
    final count = row['page_count'] as int;
    if (count < 1) throw const FormatException('Empty share');
    return DailyShare(
      id: row['id'] as String,
      key: (
        row['note_date'] as String,
        row['year_id'] as String,
        row['subject_id'] as String,
      ),
      author: row['author_name'] as String,
      className: row['class_name'] as String,
      pageCount: count,
      typeId: row['type_id'] as String?,
      typeName: row['type_name'] as String?,
    );
  }

  final String id;
  final DailyShareKey key;
  final String author;
  final String className;
  final int pageCount;
  final String? typeId, typeName;
}

/// Exact date/year/subject matching; labels are never used as identity.
class DailyShareIndex {
  DailyShareIndex.fromRows(List rows) {
    final shares = rows.map((row) => DailyShare.fromRow(row as Map)).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    signature = jsonEncode([
      for (final s in shares)
        [
          s.id,
          s.key.$1,
          s.key.$2,
          s.key.$3,
          s.author,
          s.className,
          s.pageCount,
          s.typeId,
          s.typeName,
        ],
    ]);
    for (final s in shares) {
      final list = _byKey.putIfAbsent(s.key, () => []);
      if (!list.any((other) => other.id == s.id)) list.add(s);
    }
    for (final list in _byKey.values) {
      list.sort((a, b) {
        final author = a.author.toLowerCase().compareTo(b.author.toLowerCase());
        return author != 0 ? author : a.id.compareTo(b.id);
      });
    }
  }

  final _byKey = <DailyShareKey, List<DailyShare>>{};
  late final String signature;

  List<DailyShare> forContext(String date, String yearId, String subjectId) =>
      List.unmodifiable(
        _byKey[(date, yearId, subjectId)] ?? const <DailyShare>[],
      );
}

typedef OwnDailyShareKey = (String, String);

/// The authenticated daily RPC returns two explicitly separate collections.
/// Own shares are display flags only, never incoming copy/view candidates.
class DailyShareStatus {
  DailyShareStatus.fromJson(Map raw)
    : incoming = DailyShareIndex.fromRows(raw['incoming'] as List) {
    for (final item in raw['own'] as List) {
      final row = item as Map;
      final date = row['note_date'] as String;
      final book = row['book_id'] as String;
      if (date.isEmpty || book.isEmpty) {
        throw const FormatException('Invalid own share context');
      }
      _own.add((date, book));
    }
    final keys = _own.toList()
      ..sort((a, b) {
        final date = a.$1.compareTo(b.$1);
        return date != 0 ? date : a.$2.compareTo(b.$2);
      });
    signature = jsonEncode([
      incoming.signature,
      for (final key in keys) [key.$1, key.$2],
    ]);
  }

  final DailyShareIndex incoming;
  final _own = <OwnDailyShareKey>{};
  late final String signature;

  bool hasOwnShare(String date, String bookId) => _own.contains((date, bookId));

  List<DailyShare> forContext(String date, String yearId, String subjectId) =>
      incoming.forContext(date, yearId, subjectId);
}
