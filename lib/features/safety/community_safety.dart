import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const communityTermsVersion = 1;
const communityRules = '''
School Buddy ist für den gemeinsamen Schulalltag da.

• Teile nur eigene, für den Unterricht bestimmte Mitschriften, die du weitergeben darfst.
• Beleidigungen, Mobbing, Drohungen, Hass und Diskriminierung sind verboten.
• Sexuelle, gewaltverherrlichende oder andere für Kinder ungeeignete Inhalte sind verboten.
• Veröffentliche keine privaten Daten, Fotos anderer Personen oder fremde Inhalte ohne die nötige Erlaubnis.
• Kein Spam und keine missbräuchlichen Mitschrift-Anfragen.
• Melde Verstöße über das Menü an der Freigabe. Die Administration prüft Meldungen vertraulich.
• Die Administration kann Freigaben und Anfragen entfernen und Benutzerkonten bei Verstößen sperren. Du kannst andere Benutzer selbst blockieren.

Bereits gespeicherte persönliche Kopien können nicht aus fremden Heften zurückgerufen werden. Bei akuten Bedrohungen wende dich zusätzlich an eine erwachsene Vertrauensperson.
''';

const reportReasons = <String, String>{
  'bullying': 'Mobbing, Beleidigung oder Drohung',
  'sexual': 'Sexuelle oder ungeeignete Inhalte',
  'violence': 'Gewalt oder gefährliche Inhalte',
  'privacy': 'Private Daten oder fehlende Erlaubnis',
  'spam': 'Spam oder Missbrauch',
  'other': 'Sonstiger Verstoß',
};

String reportStatusLabel(Object? status) => switch (status) {
  'open' => 'In Prüfung',
  'dismissed' => 'Abgeschlossen',
  'removed' => 'Inhalt entfernt',
  _ => 'Unbekannt',
};

String communityActionError(Object error) {
  if (error is PostgrestException) {
    if (error.details == 'SB_MODERATED') {
      return 'Dieser Inhalt wurde von der Administration entfernt und darf nicht erneut geteilt werden.';
    }
    if (error.details == 'SB_TERMS_REQUIRED') {
      return 'Bitte akzeptiere zuerst die Nutzungsregeln für den Klassenaustausch.';
    }
    if (error.code == '22023') {
      return 'Die Eingabe oder das Tageslimit ist nicht gültig. Bitte später nochmals versuchen.';
    }
    if (error.code == '42501') {
      return 'Der Inhalt ist nicht mehr verfügbar oder wurde geändert. Bitte aktualisieren.';
    }
  }
  return 'Aktion konnte nicht bestätigt werden. Bitte online erneut prüfen.';
}

typedef SafetyRow = Map<String, dynamic>;

class CommunitySafety {
  const CommunitySafety(this.client, this.owner);
  final SupabaseClient client;
  final String owner;

  Future<dynamic> rpc(String name, [Map<String, dynamic>? params]) async {
    if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt.');
    final result = await client.rpc(name, params: params)
        .timeout(const Duration(seconds: 12));
    if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt.');
    return result;
  }

  Future<bool> accepted() async => await rpc('sb_community_terms_status') == true;
  Future<void> accept() async {
    await rpc('sb_accept_community_terms', {'p_version': communityTermsVersion});
  }

  Future<void> report({
    required String kind,
    required String id,
    required bool user,
    required String reason,
    required String detail,
    String? revision,
  }) async {
    await rpc('sb_report_community_content', {
      'p_kind': kind,
      'p_source': id,
      'p_subject': user ? 'user' : 'content',
      'p_reason': reason,
      'p_detail': detail.trim(),
      'p_revision': revision,
    });
  }

  Future<void> block(String kind, String id) async {
    await rpc('sb_block_community_member', {'p_kind': kind, 'p_source': id});
  }

  Future<void> unblock(String id) async {
    await rpc('sb_unblock_community_member', {'p_member': id});
  }

  Future<List<SafetyRow>> rows(String name, [Map<String, dynamic>? params]) async =>
      (await rpc(name, params) as List)
          .map((r) => SafetyRow.from(r as Map)).toList();
}

// Returns true only after explicit, server-recorded acceptance.
Future<bool> ensureCommunityTerms(
  BuildContext context,
  CommunitySafety safety, {
  bool showAlways = false,
}) async {
  final accepted = await safety.accepted();
  if (!context.mounted) return false;
  if (accepted && !showAlways) return true;
  final result = await showDialog<bool>(
    context: context,
    builder: (_) => _TermsDialog(accepted: accepted),
  );
  if (accepted) return true;
  if (result != true || !context.mounted) return false;
  await safety.accept();
  return true;
}

class _TermsDialog extends StatefulWidget {
  const _TermsDialog({required this.accepted});
  final bool accepted;
  @override
  State<_TermsDialog> createState() => _TermsDialogState();
}
class _TermsDialogState extends State<_TermsDialog> {
  bool checked = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Regeln für den Klassenaustausch'),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(communityRules),
          const SizedBox(height: 8),
          if (widget.accepted)
            const Text('Du hast diese Regeln bereits akzeptiert.')
          else
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Ich habe die Regeln gelesen und akzeptiere sie.'),
              value: checked,
              onChanged: (v) => setState(() => checked = v == true),
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text(widget.accepted ? 'Schließen' : 'Abbrechen'),
      ),
      if (!widget.accepted)
        FilledButton(
          onPressed: checked ? () => Navigator.pop(context, true) : null,
          child: const Text('Akzeptieren'),
        ),
    ],
  );
}

enum CommunityAction { reportContent, reportUser, blockUser }
enum CommunityResult { cancelled, reported, blocked }

class CommunityMenu extends StatelessWidget {
  const CommunityMenu({
    super.key,
    required this.onSelected,
    this.enabled = true,
    this.request = false,
  });
  final ValueChanged<CommunityAction> onSelected;
  final bool enabled, request;

  @override
  Widget build(BuildContext context) => PopupMenuButton<CommunityAction>(
    tooltip: 'Melden oder blockieren',
    icon: const Icon(Icons.more_vert),
    enabled: enabled,
    onSelected: onSelected,
    itemBuilder: (_) => [
      PopupMenuItem(
        value: CommunityAction.reportContent,
        child: Text(request ? 'Anfrage melden' : 'Mitschrift melden'),
      ),
      const PopupMenuItem(
        value: CommunityAction.reportUser,
        child: Text('Benutzer melden'),
      ),
      const PopupMenuItem(
        value: CommunityAction.blockUser,
        child: Text('Benutzer blockieren'),
      ),
    ],
  );
}

Future<CommunityResult> performCommunityAction(
  BuildContext context,
  CommunitySafety safety,
  CommunityAction action, {
  required String kind,
  required String id,
  required String name,
  String? revision,
}) async {
  if (action == CommunityAction.blockUser) {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Benutzer blockieren?'),
        content: Text(
          'Geteilte Mitschriften und Anfragen von $name erscheinen nicht mehr bei dir. '
          'Auch deine Freigaben und Anfragen sind für diese Person nicht mehr sichtbar. '
          'Eigene Hefte und bereits gespeicherte Kopien ändern sich nicht. '
          'Du kannst die Blockierung jederzeit unter „Sicherheit“ aufheben. '
          'Wenn du einen Verstoß melden möchtest, tue das bitte vor dem Blockieren.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Blockieren')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return CommunityResult.cancelled;
    await safety.block(kind, id);
    return CommunityResult.blocked;
  }
  final report = await showDialog<({String reason, String detail})>(
    context: context,
    builder: (_) => _ReportDialog(
      title: action == CommunityAction.reportUser
          ? 'Benutzer melden'
          : kind == 'request' ? 'Anfrage melden' : 'Mitschrift melden',
      name: name,
    ),
  );
  if (report == null || !context.mounted) return CommunityResult.cancelled;
  await safety.report(
    kind: kind, id: id, user: action == CommunityAction.reportUser,
    reason: report.reason, detail: report.detail, revision: revision,
  );
  return CommunityResult.reported;
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.title, required this.name});
  final String title, name;
  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}
class _ReportDialogState extends State<_ReportDialog> {
  String? reason;
  final detail = TextEditingController();
  @override
  void dispose() {
    detail.dispose();
    super.dispose();
  }
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.name),
            const SizedBox(height: 8),
            const Text('Die Administration prüft deine Meldung. Die gemeldete Person erhält deinen Namen nicht über diese Funktion.'),
            const SizedBox(height: 12),
            DropdownButton<String>(
              isExpanded: true,
              hint: const Text('Grund auswählen'),
              value: reason,
              items: [
                for (final r in reportReasons.entries)
                  DropdownMenuItem(value: r.key, child: Text(r.value, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => reason = v),
            ),
            TextField(
              controller: detail,
              maxLength: 500,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Beschreibung / betroffene Seite (optional)'),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Abbrechen')),
      FilledButton(
        onPressed: reason == null ? null : () => Navigator.pop(context, (reason: reason!, detail: detail.text)),
        child: const Text('Meldung senden'),
      ),
    ],
  );
}

class CommunitySafetyScreen extends StatefulWidget {
  const CommunitySafetyScreen({super.key, required this.safety});
  final CommunitySafety safety;
  @override
  State<CommunitySafetyScreen> createState() => _CommunitySafetyScreenState();
}
class _CommunitySafetyScreenState extends State<CommunitySafetyScreen> {
  late Future<List<List<SafetyRow>>> data = load();
  bool busy = false;

  Future<List<List<SafetyRow>>> load() => Future.wait([
    widget.safety.rows('sb_list_blocked_members'),
    widget.safety.rows('sb_my_community_reports'),
  ]);

  void refresh() => setState(() => data = load());

  Future<void> unblock(SafetyRow row) async {
    if (busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Blockierung aufheben?'),
        content: Text('Freigaben und Anfragen von ${row['name']} können danach wieder erscheinen, wenn ihr weiterhin in derselben Klasse seid.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Aufheben')),
        ],
      ),
    );
    if (ok != true || !mounted || busy) return;
    setState(() => busy = true);
    try {
      await widget.safety.unblock(row['id'] as String);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(communityActionError(e))));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        refresh();
      }
    }
  }

  Future<void> terms() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await ensureCommunityTerms(context, widget.safety, showAlways: true);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(communityActionError(e))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Sicherheit'),
        actions: [IconButton(tooltip: 'Aktualisieren', icon: const Icon(Icons.refresh), onPressed: busy ? null : refresh)],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(child: ListTile(
            leading: const Icon(Icons.shield_outlined),
            title: const Text('Nutzungsregeln für den Klassenaustausch'),
            trailing: const Icon(Icons.chevron_right),
            onTap: busy ? null : terms,
          )),
          if (busy) const LinearProgressIndicator(),
          FutureBuilder<List<List<SafetyRow>>>(
            future: data,
            builder: (ctx, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
              if (snapshot.hasError) return const Text('Sicherheitsdaten sind derzeit nicht verfügbar.');
              final blocks = snapshot.data![0], reports = snapshot.data![1];
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 16),
                  Text('Blockierte Benutzer', style: Theme.of(context).textTheme.titleLarge),
                  if (blocks.isEmpty) const Text('Du hast niemanden blockiert.'),
                  for (final row in blocks)
                    Card(child: ListTile(
                      leading: const Icon(Icons.block),
                      title: Text('${row['name']}'),
                      trailing: TextButton(onPressed: busy ? null : () => unblock(row), child: const Text('Aufheben')),
                    )),
                  const SizedBox(height: 20),
                  Text('Meine Meldungen', style: Theme.of(context).textTheme.titleLarge),
                  if (reports.isEmpty) const Text('Du hast noch keine Meldungen gesendet.'),
                  for (final row in reports)
                    Card(child: ListTile(
                      leading: const Icon(Icons.flag_outlined),
                      title: Text('${row['title']}'),
                      subtitle: Text('${row['target_name']} · ${reportReasons[row['reason']] ?? 'Verstoß'}\n${reportStatusLabel(row['status'])}'),
                    )),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}
