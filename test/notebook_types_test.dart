import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/notebook_types.dart';
import 'package:school_buddy/features/notebooks/daily_share_context.dart';

const subject = {
  'subject_id': 'english',
  'year_id': '2026',
  'name': 'Englisch',
  'year_name': '2026/27',
  'color': '#315c9b',
  'symbol': 'book',
};
Map<String, dynamic> type(
  String id,
  String name, {
  String subject = 'english',
  String year = '2026',
  bool archived = false,
}) => {
  'id': id,
  'name': name,
  'subject_id': subject,
  'year_id': year,
  'color': '#338855',
  'symbol': 'book',
  'archived': archived,
};

void main() {
  test('existing subject retains exactly one implicit book', () {
    final books = NotebookTypeCatalog([]).typesFor(subject);
    expect(books.single.id, isNull);
    expect(books.single.name, 'Englisch · 2026/27');
    expect(books.single.label, 'Allgemein');
  });

  test(
    'types are scoped by exact year and subject; archived identity retained',
    () {
      final books = NotebookTypeCatalog([
        type('grammar', 'Grammar'),
        type('archived', 'Old exercises', archived: true),
        type('wrong-year', 'Grammar', year: '2025'),
        type('wrong-subject', 'Grammar', subject: 'math'),
      ]).typesFor(subject);
      expect(books.map((b) => b.id), [null, 'grammar', 'archived']);
      expect(books[1].name, 'Englisch – Grammar · 2026/27');
      expect(books[2].archived, true);
      expect(books[1].color, 0xff338855);
    },
  );

  test('copy selects stable identity, not title; archived/unknown needs explicit choice', () {
    final books = NotebookTypeCatalog([
      type('grammar', 'Renamed'),
      type('archived', 'Old', archived: true),
    ]).typesFor(subject).where((b) => !b.archived).toList();
    expect(suggestedNotebookType(books, 'grammar'), 'grammar');
    expect(suggestedNotebookType(books, null), '');
    expect(suggestedNotebookType(books, 'archived'), isNull);
    expect(suggestedNotebookType(books, 'unknown'), isNull);
  });

  test(
    'all pages count towards the single subject including archived books',
    () {
      final types = NotebookTypeCatalog([
        type('grammar', 'Grammar'),
        type('archived', 'Old', archived: true),
      ]).typesFor(subject);
      expect(
        subjectPageCount([
          SubjectBook(types[0], 'base', 2),
          SubjectBook(types[1], 'grammar', 3),
          SubjectBook(types[2], 'old', 1),
        ]),
        6,
      );
    },
  );

  test(
    'incoming share contains the type identity and changes signature on rename',
    () {
      Map<String, dynamic> row(String name) => {
        'id': 'share',
        'note_date': '2026-12-22',
        'year_id': '2026',
        'subject_id': 'english',
        'author_name': 'Anna',
        'class_name': '4A',
        'page_count': 2,
        'type_id': 'grammar',
        'type_name': name,
      };
      final first = DailyShareIndex.fromRows([row('Grammar')]);
      final second = DailyShareIndex.fromRows([row('Renamed')]);
      expect(
        first.forContext('2026-12-22', '2026', 'english').single.typeId,
        'grammar',
      );
      expect(second.signature, isNot(first.signature));
      expect(first.forContext('2026-12-22', '2025', 'english'), isEmpty);
    },
  );
}
