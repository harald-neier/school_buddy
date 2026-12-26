import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/daily_share_context.dart';

const day = '2026-12-22';
const earlier = '2026-12-21';
Map<String, dynamic> own(String book, [String date = day]) => {
  'book_id': book,
  'note_date': date,
};

const incomingShare = {
  'id': 'foreign-share',
  'note_date': day,
  'year_id': 'year',
  'subject_id': 'geo',
  'author_name': 'Anna',
  'class_name': '4A',
  'page_count': 2,
};

DailyShareStatus status(
  List<Map<String, dynamic>> ownRows, {
  List<Map<String, dynamic>> incoming = const [],
}) => DailyShareStatus.fromJson({'incoming': incoming, 'own': ownRows});

void main() {
  test('only exact own notebook and date show the flag', () {
    final state = status([own('book-a'), own('book-b', earlier)]);
    expect(state.hasOwnShare(day, 'book-a'), true);
    expect(state.hasOwnShare(earlier, 'book-a'), false);
    expect(state.hasOwnShare(day, 'book-b'), false);
    expect(state.hasOwnShare(earlier, 'book-b'), true);
    expect(state.hasOwnShare(day, 'replacement-book'), false);
    expect(state.hasOwnShare(day, 'unknown'), false);
  });

  test('own flags and incoming share catalog are independent', () {
    final ownOnly = status([own('book-a')]);
    expect(ownOnly.forContext(day, 'year', 'geo').isEmpty, true);
    final incomingOnly = status([], incoming: [incomingShare]);
    expect(incomingOnly.hasOwnShare(day, 'book-a'), false);
    expect(
      incomingOnly.forContext(day, 'year', 'geo').single.id,
      'foreign-share',
    );
    final both = status([own('book-a')], incoming: [incomingShare]);
    expect(both.hasOwnShare(day, 'book-a'), true);
    expect(both.forContext(day, 'year', 'geo').length, 1);
  });

  test('unchanged snapshots do not change signature, revocation does', () {
    final a = status([own('book-a'), own('book-b')]);
    final b = status([own('book-b'), own('book-a'), own('book-b')]);
    expect(a.signature == b.signature, true);
    final revoked = status([own('book-b')]);
    expect(a.signature == revoked.signature, false);
    expect(revoked.hasOwnShare(day, 'book-a'), false);
    expect(revoked.hasOwnShare(day, 'book-b'), true);
    expect(status([]).hasOwnShare(day, 'book-a'), false);
  });
}
