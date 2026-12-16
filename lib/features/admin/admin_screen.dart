import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../storage/storage_screen.dart';
import 'organization_screen.dart';
import 'membership_screen.dart';
import '../notebooks/notebook_access.dart';

class AccessPanel extends StatefulWidget {
  const AccessPanel({super.key, required this.client});
  final SupabaseClient client;
  @override
  State<AccessPanel> createState() => _AccessPanelState();
}
class _AccessPanelState extends State<AccessPanel> {
  late Future<dynamic> status = widget.client.rpc('sb_access_status');
  void refresh() => setState(() => status = widget.client.rpc('sb_access_status'));
  @override
  Widget build(BuildContext context) => FutureBuilder<dynamic>(future: status, builder: (context, snapshot) {
    if (snapshot.hasError) return Column(children: [NotebookAccess(client: widget.client), TextButton(onPressed: refresh, child: const Text('Berechtigung erneut prüfen'))]);
    if (!snapshot.hasData) return const LinearProgressIndicator();
    final data = snapshot.data;
    if (data is! Map) return const Text('Berechtigung unbekannt.');
    return Column(children: [
      if (data['blocked'] == true) const _AccessNotice(icon: Icons.lock_outline, title: 'Dein Konto ist gesperrt', detail: 'Bitte wende dich an deine School-Buddy-Administration, wenn du Fragen zur Freischaltung hast.')
      else if (data['admin'] == true) ...[
        const _AccessNotice(icon: Icons.admin_panel_settings, title: 'Administration', detail: 'Verwalte deine Schulorganisation und Benutzer.'),
        FilledButton(onPressed: () async {
          await Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => AdminScreen(client: widget.client)));
          if (mounted) refresh();
        }, child: const Text('Administration')),
        OutlinedButton(onPressed: () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => StorageScreen(client: widget.client))), child: const Text('Cloud-Bildspeicher testen')),
      ] else MyClasses(client: widget.client, key: ValueKey(status)),
      if (data['blocked'] != true) NotebookAccess(client: widget.client),
      if (data['blocked'] == true) NotebookAccess(client: widget.client, denied: true),
      TextButton(onPressed: refresh, child: const Text('Berechtigung aktualisieren')),
    ]);
  });
}
class AdminScreen extends StatefulWidget {
  const AdminScreen({super.key, required this.client});
  final SupabaseClient client;
  @override
  State<AdminScreen> createState() => _AdminScreenState();
}
class _AdminScreenState extends State<AdminScreen> {
  late Future<dynamic> users = widget.client.rpc('sb_admin_users');
  bool busy = false;
  void refresh() => setState(() => users = widget.client.rpc('sb_admin_users'));
  Future<void> block(Map user) async {
    final value = user['blocked'] != true;
    setState(() => busy = true);
    try {
      await widget.client.rpc('sb_admin_block', params: {'target': user['id'], 'value': value});
      if (mounted) refresh();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Änderung fehlgeschlagen: $e')));
    } finally { if (mounted) setState(() => busy = false); }
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Administration'), actions: [IconButton(onPressed: busy ? null : refresh, icon: const Icon(Icons.refresh))]), body: FutureBuilder<dynamic>(future: users, builder: (context, snapshot) {
    if (snapshot.hasError) return const Center(child: Text('Benutzerliste nicht verfügbar.'));
    if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
    final list = snapshot.data as List;
    return ListView.builder(padding: const EdgeInsets.all(16), itemCount: list.length + 1, itemBuilder: (context, index) {
      if (index == 0) return Card(child: ListTile(leading: const Icon(Icons.school), title: const Text("Schulen & Klassen"), subtitle: const Text("Schuljahre und Unterrichtsgruppen verwalten"), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => OrganizationScreen(client: widget.client)))));
      index--;
      final user = list[index] as Map;
      final admin = user['admin'] == true;
      final blocked = user['blocked'] == true;
      return ListTile(title: Text('${user['email'] ?? user['id']}'), subtitle: Text('${admin ? 'Administrator' : blocked ? 'Gesperrt' : (user['class_count'] ?? 0) == 0 ? 'Ohne Klasse' : '${user['class_count']} Klasse(n)'}\nRegistriert: ${user['created_at']}'), trailing: admin ? null : TextButton(onPressed: busy ? null : () => block(user), child: Text(blocked ? 'Entsperren' : 'Sperren')));
    });
  }));
}

class _AccessNotice extends StatelessWidget {
  const _AccessNotice({required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title, detail;
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.symmetric(vertical: 20), child: Column(children: [
    CircleAvatar(radius: 34, backgroundColor: Theme.of(context).colorScheme.primaryContainer, child: Icon(icon, size: 34, color: Theme.of(context).colorScheme.onPrimaryContainer)),
    const SizedBox(height: 16), Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 8), Text(detail, textAlign: TextAlign.center),
  ]));
}
