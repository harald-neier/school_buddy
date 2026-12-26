import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/note_request_context.dart';

void main() {
  final today = DateTime(2026, 12, 22, 16);
  final requiredLesson = <String, dynamic>{'expected': true, 'page_count': 0};
  final optionalLesson = <String, dynamic>{
    'expected': false,
    'scheduled': true,
    'page_count': 0,
  };

  test('required and optional lessons can be requested today or earlier', () {
    for (final row in [requiredLesson, optionalLesson]) {
      expect(canRequestNote(row, today, today), true);
      expect(canRequestNote(row, DateTime(2026, 12, 21), today), true);
    }
  });

  test('completed and explicitly skipped lessons remain excluded', () {
    for (final row in [requiredLesson, optionalLesson]) {
      expect(canRequestNote({...row, 'page_count': 1}, today, today), false);
      expect(canRequestNote({...row, 'no_notes': true}, today, today), false);
    }
  });

  test('additional or unknown unscheduled lessons remain excluded', () {
    expect(
      canRequestNote(
        {'expected': false, 'scheduled': false, 'page_count': 0},
        today,
        today,
      ),
      false,
    );
    expect(
      canRequestNote({'expected': false, 'page_count': 0}, today, today),
      false,
    );
    expect(canRequestNote({'page_count': 0}, today, today), false);
  });

  test('future, weekend and expired requests remain excluded', () {
    for (final row in [requiredLesson, optionalLesson]) {
      expect(canRequestNote(row, DateTime(2026, 12, 23), today), false);
      expect(canRequestNote(row, DateTime(2026, 12, 19), today), false);
      expect(canRequestNote(row, DateTime(2025, 12, 19), today), false);
    }
  });
}
