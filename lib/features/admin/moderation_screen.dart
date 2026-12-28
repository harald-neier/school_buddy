import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../notebooks/sharing_screen.dart';
import '../safety/community_safety.dart';

/// Operator UI only. All authorisation is independently checked in the RPCs.
class ModerationScreen extends StatefulWidget {
  const ModerationScreen({super.key, required this.client, required this.owner});
  final SupabaseClient client;
  final String owner;

  @override
  State<ModerationScreen> createState() => _ModerationScreenState();
}

class _ModerationScreenState extends State<ModerationScreen> {
  late final safety = CommunitySafety(widget.client, widget.owner);
  static const pageSize = 40;
  String status = 'open';
  int offset = 0;
  bool busy = false;
  late Future<List<SafetyRow>> data = fetch();

  Future<List<SafetyRow>> fetch() => safety.rows(
    'sb_admin_community_reports',
    {'p_status': status, 'p_offset': offset, 'p_limit': pageSize},
  );

  void refresh() => setState(() => data = fetch());

  void select(String value) {
    if (busy || value == status) return;
    setState(() {
      status = value;
      offset = 0;
      data = fetch();
    });
  }

  Future<void> preview(SafetyRow row) async {
    if (busy) return;
    await Navigator.push<void>(context, MaterialPageRoute<void>(
      builder: (_) => SharedNoteViewer(
        sharing: NoteSharing(widget.client, widget.owner),
        shareId: row['id'] as String,
        moderation: true,
      ),
    ));
    if (mounted) refresh();
  }

  Future<void> decide(SafetyRow row, String action) async {
    if (busy || row['status'] != 'open') return;
    final remove = action == 'removed', suspend = action == 'suspend';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(suspend ? 'Benutzerkonto sperren?' : remove ? 'Inhalt entfernen?' : 'Meldung abschließen?'),
        content: Text(
          suspend
            ? 'Das Konto von ${row['target_name']} verliert den App-Zugang. '
              'Offline gespeicherte Daten können nicht gelöscht werden. '
              'Die Meldung bleibt offen; das Konto kann in der Benutzerverwaltung entsperrt werden.'
            : remove
              ? 'Die Freigabe bzw. Anfrage wird aus der Klasse entfernt. Auch eine erneut erstellte Freigabe im selben Kontext wird verhindert. '
                'Private Originale und bereits übernommene Kopien bleiben erhalten. '
                'Dies betrifft auch eine inzwischen geänderte Version im selben Kontext.'
              : 'Die Meldung wird ohne Entfernung des Inhalts abgeschlossen.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(suspend ? 'Sperren' : remove ? 'Entfernen' : 'Abschließen'),
          ),
        ],
      ),
    );
    if (!mounted || ok != true || busy) return;
    setState(() => busy = true);
    try {
      if (suspend) {
        await safety.rpc('sb_admin_block', {'target': row['target_id'], 'value': true});
      } else {
        await safety.rpc('sb_admin_review_community_report', {
          'p_report': row['id'], 'p_action': action,
        });
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(suspend ? 'Konto gesperrt.' : remove ? 'Inhalt entfernt.' : 'Meldung abgeschlossen.'),
      ));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(communityActionError(e))));
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
          offset = 0;
          data = fetch();
        });
      }
    }
  }

  String date(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (parsed == null) return '–';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(parsed.day)}.${two(parsed.month)}.${parsed.year} ${two(parsed.hour)}:${two(parsed.minute)}';
  }

  Widget reportCard(SafetyRow row) => Card(
    child: Padding(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('${row['subject_kind'] == 'user' ? 'Benutzermeldung' : row['source_kind'] == 'share' ? 'Mitschrift' : 'Anfrage'} · ${reportStatusLabel(row['status'])}',
            style: Theme.of(context).textTheme.labelLarge),
          const SizedBox(height: 4),
          Text('${row['title']}', style: Theme.of(context).textTheme.titleMedium),
          Text('${row['context_label']} · ${row['note_date']}'),
          const SizedBox(height: 6),
          Text('Gemeldet: ${row['target_name']}\nVon: ${row['reporter_name']} · ${date(row['created_at'])}'),
          Text('Grund: ${reportReasons[row['reason']] ?? row['reason']}'),
          if ((row['detail'] as String? ?? '').isNotEmpty)
            Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('${row['detail']}')),
          if (row['status'] == 'open')
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                if (row['source_kind'] == 'share')
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => preview(row),
                    icon: const Icon(Icons.visibility_outlined),
                    label: const Text('Gemeldete Version ansehen'),
                  ),
                OutlinedButton(
                  onPressed: busy ? null : () => decide(row, 'dismissed'),
                  child: const Text('Ohne Entfernung abschließen'),
                ),
                FilledButton.tonal(
                  onPressed: busy ? null : () => decide(row, 'removed'),
                  child: const Text('Inhalt entfernen'),
                ),
                TextButton(
                  onPressed: busy ? null : () => decide(row, 'suspend'),
                  child: const Text('Konto sperren'),
                ),
              ],
            )
          else
            Text('Bearbeitet: ${date(row['reviewed_at'])}'),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Meldungen & Moderation'),
        actions: [
          IconButton(tooltip: 'Aktualisieren', icon: const Icon(Icons.refresh), onPressed: busy ? null : refresh),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(label: const Text('Offen'), selected: status == 'open', onSelected: busy ? null : (_) => select('open')),
              ChoiceChip(label: const Text('Abgeschlossen'), selected: status == 'closed', onSelected: busy ? null : (_) => select('closed')),
            ],
          ),
          if (busy) const LinearProgressIndicator(),
          FutureBuilder<List<SafetyRow>>(
            future: data,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError) return const Text('Meldungen sind derzeit nicht verfügbar.');
              final rows = snapshot.data ?? [];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (rows.isEmpty) const Text('Keine Meldungen in dieser Liste.'),
                  for (final row in rows) reportCard(row),
                  if (offset > 0 || rows.length == pageSize)
                    Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      IconButton(
                        tooltip: 'Vorige Liste',
                        onPressed: busy || offset == 0 ? null : () => setState(() { offset -= pageSize; data = fetch(); }),
                        icon: const Icon(Icons.chevron_left),
                      ),
                      Text('Liste ${offset ~/ pageSize + 1}'),
                      IconButton(
                        tooltip: 'Nächste Liste',
                        onPressed: busy || rows.length < pageSize ? null : () => setState(() { offset += pageSize; data = fetch(); }),
                        icon: const Icon(Icons.chevron_right),
                      ),
                    ]),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}
