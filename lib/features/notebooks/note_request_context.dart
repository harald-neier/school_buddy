/// The server independently checks the exact class, subject and lesson date.
bool canRequestNote(Map row, DateTime date, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  final lesson = DateTime(date.year, date.month, date.day);
  final oldest = DateTime(today.year, today.month, today.day - 366);
  // Missing-list rows may only have expected; the daily plan also supplies scheduled.
  final scheduled = row['expected'] == true || row['scheduled'] == true;
  return scheduled &&
      row['page_count'] == 0 &&
      row['no_notes'] != true &&
      !lesson.isAfter(today) &&
      !lesson.isBefore(oldest) &&
      lesson.weekday <= DateTime.friday;
}
