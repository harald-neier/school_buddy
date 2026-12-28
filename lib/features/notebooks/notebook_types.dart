/// The default book has no type ID, preserving all existing managed book IDs.
/// Extra type IDs belong to a particular school year and subject, not a label.
class NotebookType {
  const NotebookType({
    this.id,
    required this.label,
    required this.name,
    required this.color,
    required this.symbol,
    this.archived = false,
  });

  final String? id;
  final String label, name, symbol;
  final int color;
  final bool archived;

  String get key => id ?? '';
}

class NotebookTypeCatalog {
  NotebookTypeCatalog(List rows)
    : _rows = rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();

  final List<Map<String, dynamic>> _rows;

  static int _color(dynamic value) =>
      0xff000000 |
      (int.tryParse('$value'.replaceFirst('#', ''), radix: 16) ?? 0x2563eb);

  List<NotebookType> typesFor(Map row) {
    final subject = row['subject_id'], year = row['year_id'];
    final name = '${row['name']}';
    final yearName = '${row['year_name']}';
    final matches = _rows.where(
      (t) => t['subject_id'] == subject && t['year_id'] == year,
    );
    return [
      NotebookType(
        label: 'Allgemein',
        name: '$name · $yearName',
        color: _color(row['color']),
        symbol: '${row['symbol'] ?? 'book'}',
      ),
      for (final t in matches)
        NotebookType(
          id: t['id'] as String,
          label: t['name'] as String,
          name: '$name – ${t['name']} · $yearName',
          color: _color(t['color']),
          symbol: t['symbol'] as String,
          archived: t['archived'] == true,
        ),
    ];
  }
}

/// If an incoming type is available, choose it by identity. If it is archived
/// or unknown, require an explicit choice (never guess from its display name).
String? suggestedNotebookType(List<NotebookType> available, String? incoming) =>
    available.any((t) => t.key == (incoming ?? '')) ? incoming ?? '' : null;

class SubjectBook {
  const SubjectBook(this.type, this.bookId, this.pageCount);
  final NotebookType type;
  final String bookId;
  final int pageCount;
}

int subjectPageCount(Iterable<SubjectBook> books) =>
    books.fold(0, (total, book) => total + book.pageCount);
