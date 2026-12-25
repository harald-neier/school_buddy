import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/store.dart';
import 'screens.dart';

// Local lease is a convenience gate, not tamper-proof DRM.
class NotebookAccess extends StatefulWidget {
  const NotebookAccess({super.key, required this.client, this.denied = false, this.onClosed});
  final VoidCallback? onClosed;
  final SupabaseClient client;
  final bool denied;
  @override
  State<NotebookAccess> createState() => _NotebookAccessState();
}
class _NotebookAccessState extends State<NotebookAccess> {
  bool busy = false;
  String? message;
  Future<void> open() async {
    final user = widget.client.auth.currentUser;
    if (user == null || busy) return;
    setState(() { busy = true; message = null; });
    final key = 'notebook_lease_${user.id}';
    try {
      final prefs = await SharedPreferences.getInstance();
      if (widget.denied) { await prefs.remove(key); return; }
      if (!await checkNotebookAccess(widget.client, user.id, prefs)) {
        if (mounted) setState(() => message = 'Keine gültige Schulheftberechtigung. Bitte online prüfen.');
        return;
      }
      if (!mounted || widget.client.auth.currentUser?.id != user.id) return;
      final store = SchoolStore(owner: user.id);
      try {
        await store.open();
        if (!mounted) return;
        await Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => _NotebookSession(client: widget.client, owner: user.id, prefs: prefs, store: store)));
      } finally { await store.close(); if (mounted) widget.onClosed?.call(); }
    } catch (_) {
      if (mounted) setState(() => message = 'Schulhefte konnten nicht geöffnet werden.');
    } finally { if (mounted) setState(() => busy = false); }
  }
  @override
  void initState() { super.initState(); if (widget.denied) clearLease(); }
  @override
  void didUpdateWidget(covariant NotebookAccess oldWidget) { super.didUpdateWidget(oldWidget); if (widget.denied) clearLease(); }
  Future<void> clearLease() async {
    final id = widget.client.auth.currentUser?.id;
    if (id != null) await (await SharedPreferences.getInstance()).remove('notebook_lease_$id');
  }
  @override
  Widget build(BuildContext context) => widget.denied ? const SizedBox.shrink() : Column(children: [FilledButton.icon(onPressed: busy ? null : open, icon: const Icon(Icons.menu_book), label: const Text('Meine Schulhefte öffnen')), if (message != null) Text(message!)]);
}
Future<bool> checkNotebookAccess(SupabaseClient client, String owner, SharedPreferences prefs) async {
  final key = 'notebook_lease_$owner';
  if (client.auth.currentUser?.id != owner) return false;
  try {
    final allowed = await client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 8));
    if (client.auth.currentUser?.id != owner) return false;
    if (allowed == true) {
      await prefs.setInt(key, DateTime.now().millisecondsSinceEpoch);
      return true;
    }
    await prefs.remove(key);
    return false;
  } on PostgrestException {
    await prefs.remove(key);
    return false;
  } on AuthException {
    await prefs.remove(key);
    return false;
  } catch (_) {
    final last = prefs.getInt(key);
    final now = DateTime.now().millisecondsSinceEpoch;
    return client.auth.currentUser?.id == owner && last != null && now >= last && now - last < const Duration(hours: 24).inMilliseconds;
  }
}
class _NotebookSession extends StatefulWidget {
  const _NotebookSession({required this.client, required this.owner, required this.prefs, required this.store});
  final SupabaseClient client;
  final String owner;
  final SharedPreferences prefs;
  final SchoolStore store;
  @override
  State<_NotebookSession> createState() => _NotebookSessionState();
}
class _NotebookSessionState extends State<_NotebookSession> with WidgetsBindingObserver {
  Timer? timer;
  StreamSubscription<AuthState>? auth;
  bool checking = false, allowed = true;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 30), (_) => verify());
    auth = widget.client.auth.onAuthStateChange.listen((_) => verify(), onError: (Object _) => verify());
  }
  Future<void> verify() async {
    if (checking || !allowed) return;
    checking = true;
    try {
      final ok = await checkNotebookAccess(widget.client, widget.owner, widget.prefs);
      if (!ok && mounted) {
        setState(() => allowed = false);
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } finally { checking = false; }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) { if (state == AppLifecycleState.resumed) verify(); }
  @override
  void dispose() { timer?.cancel(); auth?.cancel(); WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override
  Widget build(BuildContext context) => allowed ? NotebookScreen(store: widget.store, client: widget.client) : const Scaffold(body: Center(child: Text('Berechtigung abgelaufen.')));
}
