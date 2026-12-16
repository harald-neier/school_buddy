import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../storage/storage_screen.dart';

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
    if (snapshot.hasError) return TextButton(onPressed: refresh, child: const Text('Berechtigung konnte nicht geprüft werden – erneut versuchen'));
    if (!snapshot.hasData) return const LinearProgressIndicator();
    final data = snapshot.data;
    if (data is! Map) return const Text('Berechtigung unbekannt.');
    return Column(children: [
      if (data['blocked'] == true) const Text('Dein Konto ist gesperrt.')
      else if (data['admin'] == true) ...[
        const Text('Administrator'),
        FilledButton(onPressed: () async {
          await Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => AdminScreen(client: widget.client)));
          if (mounted) refresh();
        }, child: const Text('Administration')),
        OutlinedButton(onPressed: () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => StorageScreen(client: widget.client))), child: const Text('Cloud-Bildspeicher testen')),
      ] else const Text('Du bist noch keiner Klasse zugeordnet.'),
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
    return ListView.builder(itemCount: list.length, itemBuilder: (context, index) {
      final user = list[index] as Map;
      final admin = user['admin'] == true;
      final blocked = user['blocked'] == true;
      return ListTile(title: Text('${user['email'] ?? user['id']}'), subtitle: Text('${admin ? 'Administrator' : blocked ? 'Gesperrt' : 'Ohne Klasse'}\nRegistriert: ${user['created_at']}'), trailing: admin ? null : TextButton(onPressed: busy ? null : () => block(user), child: Text(blocked ? 'Entsperren' : 'Sperren')));
    });
  }));
}
