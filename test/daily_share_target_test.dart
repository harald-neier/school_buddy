import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/daily_share_target.dart';

const date = '2026-12-22';
const year = 'this-year';
const subject = 'math';
Map<String, dynamic> target(String id, [String y = year]) => {
  'id': id,
  'year_id': y,
};
Map<String, dynamic> lesson(
  String id, {
  String day = date,
  String? holiday,
  String s = subject,
}) => {
  'class_id': id,
  'date': day,
  'holiday': holiday,
  'subjects': [
    {'id': s},
  ],
};
String? choose(
  List<Map<String, dynamic>> classes, [
  List<Map<String, dynamic>> week = const [],
]) => dailyShareClass(
  activeClasses: classes,
  year: year,
  subject: subject,
  date: date,
  weekRows: week,
);

void main() {
  test('one current class is selected even across several school years', () {
    expect(choose([target('A')]), 'A');
    expect(choose([target('A'), target('B', 'old-year')]), 'A');
    expect(choose([target('B', 'old-year')]), isNull);
    expect(choose([]), isNull);
  });
  test('multiple current classes match the exact subject and date', () {
    final active = [target('A'), target('B'), target('C', 'old-year')];
    expect(choose(active, [lesson('A'), lesson('B', s: 'english')]), 'A');
    expect(choose(active, [lesson('A', day: '2026-12-23'), lesson('B')]), 'B');
    expect(choose(active, [lesson('A'), lesson('A')]), 'A');
    expect(choose(active, [lesson('C'), lesson('B')]), 'B');
    expect(choose(active, [lesson('A', holiday: 'Holiday'), lesson('B')]), 'B');
    expect(choose(active, [lesson('X'), lesson('B')]), 'B');
  });
  test('ambiguous and unavailable plans never guess', () {
    final active = [target('A'), target('B')];
    expect(choose(active, [lesson('A'), lesson('B')]), isNull);
    expect(choose(active), isNull);
    expect(choose(active, [lesson('A', s: 'english')]), isNull);
    expect(choose(active, [lesson('A', day: '2026-12-23')]), isNull);
    expect(choose(active, [lesson('A', holiday: 'Holiday')]), isNull);
    expect(
      choose(active, [
        {'class_id': 'A', 'date': date, 'subjects': null},
      ]),
      isNull,
    );
  });
}
