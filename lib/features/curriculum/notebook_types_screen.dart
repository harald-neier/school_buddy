import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'curriculum.dart' show subjectColor, symbols, pickSubjectColor;

class NotebookTypesScreen extends StatefulWidget {
  const NotebookTypesScreen({
    super.key,
    required this.client,
    required this.group,
    required this.subject,
  });
  final SupabaseClient client;
  final Map group, subject;

  @override
  State<NotebookTypesScreen> createState() => _NotebookTypesScreenState();
}

class _NotebookTypesScreenState extends State<NotebookTypesScreen> {
  late Future<List<Map>> data = load();
  bool busy = false;

  Future<List<Map>> load() async => (await widget.client.rpc(
    'sb_admin_notebook_types',
    params: {'p_class': widget.group['id'], 'p_subject': widget.subject['id']},
  ) as List).cast<Map>();

  Future<void> save(
    Map? type,
    String name,
    String color,
    String icon,
    bool archived,
  ) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.client.rpc(
        'sb_admin_save_notebook_type',
        params: {
          'p_class': widget.group['id'],
          'p_subject': widget.subject['id'],
          'p_type': type?['id'],
          'p_name': name.trim(),
          'p_color': color,
          'p_symbol': icon,
          'p_archived': archived,
        },
      );
      if (mounted) setState(() => data = load());
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Speichern fehlgeschlagen: $e')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([Map? type]) async {
    var name = '${type?['name'] ?? ''}';
    var color = '${type?['color'] ?? widget.subject['color']}';
    var icon = '${type?['symbol'] ?? widget.subject['symbol'] ?? 'book'}';
    if (!symbols.containsKey(icon)) icon = 'book';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: Text(
            type == null ? 'Zusätzliches Heft' : 'Hefttyp bearbeiten',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  initialValue: name,
                  maxLength: 60,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: 'Heftname'),
                  onChanged: (v) => update(() => name = v),
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.circle,
                    color: subjectColor({'color': color}),
                  ),
                  title: const Text('Farbe'),
                  trailing: const Icon(Icons.edit),
                  onTap: () async {
                    final chosen = await pickSubjectColor(ctx, color);
                    if (chosen != null && ctx.mounted)
                      update(() => color = chosen);
                  },
                ),
                DropdownButton<String>(
                  isExpanded: true,
                  value: icon,
                  items: [
                    for (final entry in symbols.entries)
                      DropdownMenuItem(
                        value: entry.key,
                        child: Row(
                          children: [
                            Icon(
                              entry.value,
                              color: subjectColor({'color': color}),
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(entry.key)),
                          ],
                        ),
                      ),
                  ],
                  onChanged: (v) {
                    if (v != null) update(() => icon = v);
                  },
                ),
                if (name.trim().toLowerCase() == 'allgemein')
                  const Text(
                    'Allgemein ist für das bisherige Heft reserviert.',
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed:
                  name.trim().isEmpty ||
                      name.trim().toLowerCase() == 'allgemein'
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Speichern'),
            ),
          ],
        ),
      ),
    );
    if (ok == true && mounted)
      await save(type, name, color, icon, type?['archived'] == true);
  }

  Future<void> archive(Map type) async {
    final archived = type['archived'] == true;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          archived ? 'Hefttyp reaktivieren?' : 'Hefttyp archivieren?',
        ),
        content: Text(
          archived
              ? 'Das Heft steht wieder für neue Mitschriften zur Verfügung.'
              : 'Bestehende Mitschriften und Freigaben bleiben erhalten. Für neue Mitschriften wird dieses Heft nicht mehr angeboten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(archived ? 'Reaktivieren' : 'Archivieren'),
          ),
        ],
      ),
    );
    if (ok == true && mounted)
      await save(
        type,
        type['name'] as String,
        type['color'] as String,
        type['symbol'] as String,
        !archived,
      );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.subject['name']} – Hefttypen')),
    body: FutureBuilder<List<Map>>(
      future: data,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(
            child: TextButton(
              onPressed: () => setState(() => data = load()),
              child: const Text('Erneut versuchen'),
            ),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final items = snapshot.data!;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Die Hefttypen gelten für dieses Fach in allen Klassen dieses Schuljahres. Das bestehende Heft bleibt als „Allgemein“ erhalten.',
            ),
            const SizedBox(height: 12),
            if (busy) const LinearProgressIndicator(),
            Card(
              child: ListTile(
                leading: Icon(
                  symbols[widget.subject['symbol']] ?? Icons.book,
                  color: subjectColor(widget.subject),
                ),
                title: const Text('Allgemein'),
                subtitle: const Text('Bisheriges Schulheft'),
              ),
            ),
            for (final type in items)
              Card(
                child: ListTile(
                  leading: Icon(
                    symbols[type['symbol']] ?? Icons.book,
                    color: subjectColor(type),
                  ),
                  title: Text('${type['name']}'),
                  subtitle: type['archived'] == true
                      ? const Text('Archiviert')
                      : null,
                  onTap: busy ? null : () => edit(type),
                  trailing: IconButton(
                    tooltip: type['archived'] == true
                        ? 'Reaktivieren'
                        : 'Archivieren',
                    icon: Icon(
                      type['archived'] == true
                          ? Icons.restore
                          : Icons.archive_outlined,
                    ),
                    onPressed: busy ? null : () => archive(type),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: busy || items.length >= 20 ? null : () => edit(),
              icon: const Icon(Icons.add),
              label: const Text('Zusätzliches Heft'),
            ),
          ],
        );
      },
    ),
  );
}
