import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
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
class _AccessPanelState extends State<AccessPanel> with WidgetsBindingObserver {
  Timer? timer;
  Map? data;
  bool checking = false, loaded = false, offline = false, allowed = false;
  int revision = 0;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
    timer = Timer.periodic(const Duration(seconds: 30), (_) => refresh());
  }
  Future<void> refresh({bool reloadClasses = false}) async {
    if (checking) return;
    checking = true;
    final owner = widget.client.auth.currentUser?.id;
    try {
      if (owner == null) return;
      final prefs = await SharedPreferences.getInstance();
      final result = await widget.client.rpc('sb_access_status').timeout(const Duration(seconds: 8));
      if (!mounted || widget.client.auth.currentUser?.id != owner) return;
      if (result is! Map) throw StateError('Invalid access status');
      final blocked = result['blocked'] == true;
      final canOpen = !blocked && await checkNotebookAccess(widget.client, owner, prefs);
      if (blocked) await prefs.remove('notebook_lease_$owner');
      if (!mounted || widget.client.auth.currentUser?.id != owner) return;
      setState(() {
        if (reloadClasses || offline || allowed != canOpen || data?['blocked'] != result['blocked']) revision++;
        data = result; allowed = canOpen; loaded = true; offline = false;
      });
    } catch (_) {
      if (owner == null) return;
      final prefs = await SharedPreferences.getInstance();
      final canOpen = data?['blocked'] != true && await checkNotebookAccess(widget.client, owner, prefs);
      if (mounted && widget.client.auth.currentUser?.id == owner) setState(() { loaded = true; offline = true; allowed = canOpen; });
    } finally { checking = false; }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) { if (state == AppLifecycleState.resumed) refresh(reloadClasses: true); }
  @override
  void dispose() { timer?.cancel(); WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (!loaded) return const LinearProgressIndicator();
    final blocked = data?['blocked'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (blocked) const _AccessNotice(icon: Icons.lock_outline, title: 'Dein Konto ist gesperrt', detail: 'Bitte wende dich an deine School-Buddy-Administration.')
      else if (offline) const Text('Offline – Berechtigung wird bei bestehender Verbindung erneut geprüft.', textAlign: TextAlign.center)
      else ...[
        if (data?['admin'] == true) ...[
          const _AccessNotice(icon: Icons.admin_panel_settings, title: 'Administration', detail: 'Verwalte deine Schulorganisation und Benutzer.'),
          FilledButton(onPressed: () async {
            await Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => AdminScreen(client: widget.client)));
            if (mounted) refresh(reloadClasses: true);
          }, child: const Text('Administration')),
          OutlinedButton(onPressed: () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => StorageScreen(client: widget.client))), child: const Text('Cloud-Bildspeicher testen')),
          const Divider(),
        ],
        MyClasses(client: widget.client, key: ValueKey(revision), onJoined: () => refresh()),
      ],
      if (!blocked && allowed) NotebookAccess(client: widget.client, onClosed: () => refresh(reloadClasses: true)),
      TextButton(onPressed: () => refresh(reloadClasses: true), child: const Text('Berechtigung aktualisieren')),
    ]);
  }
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
