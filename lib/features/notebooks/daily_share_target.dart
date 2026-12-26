/// Select a class only when the daily note's school year and subject/date
/// allow an unambiguous default. Never match by a display name.
String? dailyShareClass({
  required List<Map<String, dynamic>> activeClasses,
  required String year,
  required String subject,
  required String date,
  required List<Map<String, dynamic>> weekRows,
}) {
  final sameYear = activeClasses
      .where((row) => row['year_id'] == year && row['id'] is String)
      .map((row) => row['id'] as String)
      .toSet();
  if (sameYear.length == 1) return sameYear.single;
  if (sameYear.isEmpty) return null;

  final matches = <String>{};
  for (final row in weekRows) {
    final classId = row['class_id'];
    final subjects = row['subjects'];
    if (row['date'] != date ||
        row['holiday'] != null ||
        classId is! String ||
        !sameYear.contains(classId) ||
        subjects is! List) {
      continue;
    }
    if (subjects.any((item) => item is Map && item['id'] == subject)) {
      matches.add(classId);
    }
  }
  return matches.length == 1 ? matches.single : null;
}
