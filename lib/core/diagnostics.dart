import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/common.dart';

class Diagnostics {
  static Future<void> _tail = Future.value();
  static String _key(String owner) => 'sb_diagnostics_$owner';
  static Future<void> _queue(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return _tail;
  }
  static Future<void> record(String? owner, String operation, Object error,
      StackTrace stack, {int? elapsedMs}) async {
    if (owner == null) return;
    try {
      await _queue(() async {
        final prefs = await SharedPreferences.getInstance();
        final rows = prefs.getStringList(_key(owner)) ?? <String>[];
        final code = error is SqliteException ? ' SQLite ${error.extendedResultCode}' : '';
        // Never persist exception messages, SQL arguments, URLs or user content.
        final frames = RegExp(r'package:school_buddy/[\w/]+\.dart:\d+(?::\d+)?')
            .allMatches(stack.toString()).take(12).map((m) => m.group(0)).join('\n');
        rows.insert(0, '${DateTime.now().toIso8601String()} | $operation | ${error.runtimeType}$code${elapsedMs == null ? '' : ' | ${elapsedMs}ms'}\n$frames');
        await prefs.setStringList(_key(owner), rows.take(100).toList());
      });
    } catch (_) { /* Diagnostics must not interrupt normal operation. */ }
  }
  static Future<List<String>> read(String owner) async {
    await _tail;
    return (await SharedPreferences.getInstance()).getStringList(_key(owner)) ?? [];
  }
  static Future<void> clear(String owner) => _queue(() async {
    await (await SharedPreferences.getInstance()).remove(_key(owner));
  });
}
