import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/store.dart';
import '../curriculum/curriculum.dart';
import 'screens.dart';

class DailyScreen extends StatefulWidget {
  const DailyScreen({super.key, required this.client, required this.store, required this.verify});
  final SupabaseClient client;
  final SchoolStore store;
  final Future<bool> Function() verify;
  @override State<DailyScreen> createState() => _DailyScreenState();
}
class _DailyScreenState extends State<DailyScreen> {
  DateTime day = dayOnly(DateTime.now());
  late Future<List<Map>> data = load(day);
  bool cached = false, opening = false;
  Future<List<Map>> load(DateTime date) async {
    final owner = widget.client.auth.currentUser!.id;
    final prefs = await SharedPreferences.getInstance();
    final key = 'daily_${owner}_${isoDay(date)}';
    List<Map> rows;
    try {
      final result = await widget.client.rpc('sb_my_daily_notes', params: {'target_day': isoDay(date)}).timeout(const Duration(seconds: 8));
      rows = (result as List).cast<Map>();
      if (widget.client.auth.currentUser?.id != owner) throw StateError('Account changed');
      await prefs.setString(key, jsonEncode(rows));
      cached = false;
    } on PostgrestException { rethrow; }
    on AuthException { rethrow; }
    catch (_) {
      final value = prefs.getString(key);
      if (value == null || widget.client.auth.currentUser?.id != owner) rethrow;
      rows = (jsonDecode(value) as List).cast<Map>();
      cached = true;
    }
    for (final row in rows) {
      if (!mounted || widget.client.auth.currentUser?.id != owner) return [];
      final book = await widget.store.ensureManagedNotebook('${row['subject_id']}', '${row['year_id']}', '${row['name']} · ${row['year_name']}', subjectColor(row).value, '${row['symbol'] ?? 'book'}');
      final entries = await widget.store.entries(book.id);
      final matching = entries.where((e) => e.date == isoDay(date));
      var count = 0;
      for (final entry in matching) { count += (await widget.store.pages(entry.id)).length; }
      row['book_id'] = book.id;
      row['page_count'] = count;
    }
    return rows;
  }
  void change(DateTime date) => setState(() { day = dayOnly(date); data = load(day); });
  Future<void> open(Map row) async {
    if (opening) return;
    setState(() => opening = true);
    try {
      if (!await widget.verify() || !mounted) return;
      final entry = await widget.store.ensureDailyEntry('${row['book_id']}', isoDay(day));
      if (!mounted) return;
      await Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => PageScreen(store: widget.store, entry: entry, verify: widget.verify)));
      if (mounted) change(day);
    } catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Mitschrift konnte nicht geöffnet werden: $e'))); }
    finally { if (mounted) setState(() => opening = false); }
  }
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tagesübersicht'), actions: [IconButton(tooltip: 'Aktualisieren', onPressed: opening ? null : () => change(day), icon: const Icon(Icons.refresh))]),
    body: FutureBuilder<List<Map>>(future: data, builder: (context, snapshot) {
      final rows = snapshot.data ?? [];
      final expected = rows.where((r) => r['expected'] == true).toList();
      final done = expected.where((r) => (r['page_count'] as int) > 0).length;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Row(children: [IconButton(onPressed: opening ? null : () => change(DateTime(day.year,day.month,day.day-1)), icon: const Icon(Icons.chevron_left)), Expanded(child: Column(children: [Text('${weekdayName(day)}, ${displayDay(day)}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge), Text('Kalenderwoche ${isoWeek(day)}')])), IconButton(onPressed: opening ? null : () => change(DateTime(day.year,day.month,day.day+1)), icon: const Icon(Icons.chevron_right))]),
        TextButton(onPressed: opening ? null : () => change(DateTime.now()), child: const Text('Heute')),
        if (snapshot.connectionState != ConnectionState.done) const Center(child: CircularProgressIndicator())
        else if (snapshot.hasError) Text('Fehler beim Tagesplan: ${snapshot.error}')
        else ...[
          if (cached) const Text('Offline – zuletzt gespeicherter Tagesplan'),
          Text('$done von ${expected.length} Mitschriften erfasst', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8), LinearProgressIndicator(value: expected.isEmpty ? 0 : done / expected.length),
          const SizedBox(height: 16),
          if (expected.isEmpty) Text(day.weekday >= DateTime.saturday ? 'An diesem Tag ist kein Unterricht.' : 'Keine Mitschriften erwartet.'),
          for (final row in expected) tile(row),
          if (rows.any((r) => r['expected'] != true)) ...[const SizedBox(height: 16), const Text('Zusätzliche Mitschrift'), for (final row in rows.where((r) => r['expected'] != true)) tile(row)],
        ],
      ]);
    }),
  );
  Widget tile(Map row) => Card(child: ListTile(enabled: !opening, leading: CircleAvatar(backgroundColor: subjectColor(row), child: Icon(symbols[row['symbol']] ?? Icons.book, color: Colors.white)), title: Text('${row['name']}'), subtitle: Text('${row['year_name']} · ${row['page_count']} Seiten'), trailing: Icon((row['page_count'] as int)>0 ? Icons.check_circle_outline : Icons.camera_alt_outlined), onTap: () => open(row)));
}
