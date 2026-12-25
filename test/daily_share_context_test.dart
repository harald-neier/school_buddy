import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/daily_share_context.dart';

Map<String, dynamic> share(
  String id, {
  String date = '2026-12-22',
  String year = '2026/27',
  String subject = 'geo',
  String author = 'Anna',
  int count = 2,
}) => {
  'id': id,
  'note_date': date,
  'year_id': year,
  'subject_id': subject,
  'author_name': author,
  'class_name': '4A',
  'page_count': count,
};

void main() {
  test('matches date, year and subject IDs, not labels', () {
    final index = DailyShareIndex.fromRows([
      share('a'),
      share('b', author: 'Ben'),
      share('c', date: '2026-12-21'),
      share('d', year: '2025/26'),
      share('e', subject: 'physics'),
    ]);
    final results = index.forContext('2026-12-22', '2026/27', 'geo');
    expect(results.map((s) => s.author), ['Anna', 'Ben']);
    expect(results.first.pageCount, 2);
    expect(index.forContext('2026-12-23', '2026/27', 'geo'), isEmpty);
  });

  test('stable refresh signature and revocation detection', () {
    final a = share('a'), b = share('b');
    expect(
      DailyShareIndex.fromRows([a, b]).signature,
      DailyShareIndex.fromRows([b, a]).signature,
    );
    expect(
      DailyShareIndex.fromRows([a, b]).signature,
      isNot(DailyShareIndex.fromRows([a]).signature),
    );
    expect(
      DailyShareIndex.fromRows([a]).signature,
      isNot(DailyShareIndex.fromRows([share('a', count: 3)]).signature),
    );
  });

  test('empty or invalid results never provide an openable share', () {
    expect(
      DailyShareIndex.fromRows([]).forContext('2026-12-22', '2026/27', 'geo'),
      isEmpty,
    );
    expect(
      () => DailyShareIndex.fromRows([share('a', count: 0)]),
      throwsFormatException,
    );
  });

  test('same share is not displayed twice', () {
    final index = DailyShareIndex.fromRows([share('a'), share('a')]);
    expect(index.forContext('2026-12-22', '2026/27', 'geo'), hasLength(1));
  });
}
