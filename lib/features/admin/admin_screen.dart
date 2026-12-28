import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform, TargetPlatform;
import '../../core/operator_ui.dart';
import '../account/diagnostics_screen.dart';
import '../notebooks/metadata_sync.dart';
import '../notebooks/sharing_screen.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'dart:convert';
import '../notebooks/daily_screen.dart';
import '../notebooks/notebook_context.dart';
import '../notebooks/notebook_types.dart';
import '../curriculum/curriculum.dart';
import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../storage/storage_screen.dart';
import 'organization_screen.dart';
import 'membership_screen.dart';
import 'moderation_screen.dart';
import '../safety/community_safety.dart';
import '../notebooks/notebook_access.dart';
import '../notebooks/screens.dart';
import '../../core/store.dart';

class AccessPanel extends StatefulWidget {
  const AccessPanel({super.key, required this.client, this.onSignOut});
  final VoidCallback? onSignOut;
  final SupabaseClient client;
  @override
  State<AccessPanel> createState() => _AccessPanelState();
}
class _AccessPanelState extends State<AccessPanel> with WidgetsBindingObserver {
  Timer? timer;
  late final SyncController syncController = SyncController(widget.client, widget.client.auth.currentUser!.id);
  bool foreground = true;
  void syncChanged() { if (mounted && !syncController.busy) unawaited(updateMissingCount()); }
  void autoSync() { if (mounted && foreground && allowed && !offline && data?['blocked'] != true) unawaited(syncController.sync()); }
  Widget syncIndicator() => ListenableBuilder(listenable: syncController, builder: (context, _) => IconButton(tooltip: offline ? 'Offline – lokal gespeichert' : syncController.busy ? syncController.progress : syncController.failed ? 'Synchronisierungsfehler' : syncController.lastSuccess == null ? 'Abgleich ausstehend' : 'Letzter Abgleich: ${syncController.lastSuccess}', onPressed: allowed ? () => select('account') : null, icon: Icon(offline ? Icons.cloud_off : syncController.busy ? Icons.sync : syncController.failed ? Icons.error_outline : syncController.lastSuccess == null ? Icons.cloud_upload : Icons.cloud_done)));
  StreamSubscription<List<ConnectivityResult>>? connectivity;
  Map? data;
  bool checking = false, loaded = false, offline = false, allowed = false;
  int revision = 0;
  String selected = 'daily';
  late final Future<String> appVersion = rootBundle.loadString('pubspec.yaml').then((value) => RegExp(r'^version:\s*(\S+)', multiLine: true).firstMatch(value)?.group(1) ?? '');
  int? missingCount;
  bool counting = false;
  Future<void> updateMissingCount() async {
    if (!mounted || !allowed || counting) return;
    final owner = widget.client.auth.currentUser?.id;
    if (owner == null) return;
    counting = true;
    final store = SchoolStore(owner: owner);
    try {
      final prefs = await SharedPreferences.getInstance();
      final today = dayOnly(DateTime.now());
      final key = 'missing_year_rows_${owner}_${isoDay(today)}';
      List rows;
      try {
        rows = (await widget.client.rpc('sb_my_missing_candidates', params: {'end_day': isoDay(today)}).timeout(const Duration(seconds: 8))) as List;
        await prefs.setString(key, jsonEncode(rows));
      } on PostgrestException { rethrow; } on AuthException { rethrow; } catch (_) {
        final saved = prefs.getString(key);
        if (saved == null) rethrow;
        rows = jsonDecode(saved) as List;
      }
      if (!mounted || !allowed || widget.client.auth.currentUser?.id != owner) return;
      await store.open();
      final catalog = await loadNotebookTypes(widget.client, owner);
      final index = await SubjectDayIndex.load(store, catalog);
      var count = 0;
      for (final raw in rows) {
        if (!mounted || !allowed || widget.client.auth.currentUser?.id != owner) return;
        final row = raw as Map;
        final date = '${row['date']}';
        final books = await index.booksFor(row, date);
        if (subjectPageCount(books) == 0 && !index.noNotes(books.first.bookId, date)) count++;
      }
      if (mounted && allowed && widget.client.auth.currentUser?.id == owner && missingCount != count) setState(() => missingCount = count);
    } catch (_) { if (mounted && missingCount != null) setState(() => missingCount = null); }
    finally { try { await store.close(); } finally { counting = false; } }
  }
  int? requestCount;
  bool countingRequests = false;
  int requestGeneration = 0;
  Future<void> updateRequestCount() async {
    if (!mounted || !foreground || countingRequests) return;
    if (!allowed || offline || data?['blocked'] == true) {
      if (requestCount != null) setState(() => requestCount = null);
      return;
    }
    final owner = widget.client.auth.currentUser?.id;
    if (owner == null || owner != syncController.owner) return;
    countingRequests = true;
    final token = requestGeneration;
    try {
      final result = await widget.client.rpc('sb_note_request_count').timeout(const Duration(seconds: 8)) as int;
      if (mounted && foreground && allowed && !offline && token == requestGeneration &&
          widget.client.auth.currentUser?.id == owner && requestCount != result) {
        setState(() => requestCount = result);
      }
    } catch (_) {
      if (mounted && requestCount != null) setState(() => requestCount = null);
    } finally { countingRequests = false; }
  }
  Widget menuIcon((String, IconData, String) e, {Color? color}) {
    final icon = Icon(e.$2, color: color);
    final count = e.$1 == 'missing' ? missingCount ?? 0 :
        e.$1 == 'sharing' && !offline && foreground ? requestCount ?? 0 : 0;
    if (count == 0) return icon;
    return Stack(clipBehavior: Clip.none, children: [icon, Positioned(right: -10, top: -8, child: Container(padding: const EdgeInsets.all(3), decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle), child: Text(count > 99 ? '99+' : '$count', style: const TextStyle(color: Colors.white, fontSize: 10))))]);
  }
  GlobalKey<NavigatorState> contentKey = GlobalKey<NavigatorState>();
  Future<void>? pendingCheck;
  bool navigating = false;
  bool get operatorUiAllowed => canOpenOperatorUi(
    android: !kIsWeb && defaultTargetPlatform == TargetPlatform.android,
    localAdminBuild: const bool.fromEnvironment('SB_LOCAL_ADMIN'),
    playStoreBuild: const bool.fromEnvironment('SB_PLAY_STORE'),
    administrator: data?['admin'] == true,
    blocked: data?['blocked'] == true,
    offline: offline,
  );
  Future<bool> verifyNavigation() async {
    await refresh();
    return mounted && allowed && data?['blocked'] != true;
  }
  Future<void> select(String value) async {
    if (navigating) return;
    navigating = true;
    try {
      await refresh(reloadClasses: value == 'classes');
      if (!mounted || data?['blocked'] == true) return;
      if ((value == 'notebooks' || value == 'daily' || value == 'missing') && !allowed) value = 'classes';
      if (value == 'admin' && !operatorUiAllowed) return;
      if (value == 'classes' && offline) return;
      if ((value == 'week' || value == 'sharing') && (offline || !allowed)) return;
      changeSelection(value);
    } finally { navigating = false; }
  }
  void changeSelection(String value) {
    if (selected == value) { contentKey.currentState?.popUntil((r) => r.isFirst); return; }
    setState(() { selected = value; contentKey = GlobalKey<NavigatorState>(); });
  }
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    syncController.addListener(syncChanged);
    refresh().then((_) => autoSync());
    connectivity = Connectivity().onConnectivityChanged.listen((results) { if (!mounted) return; if (results.any((r) => r != ConnectivityResult.none)) { refresh().then((_) => autoSync()); } else { requestGeneration++; if (requestCount != null) setState(() => requestCount = null); } }, onError: (Object _) {});
    timer = Timer.periodic(const Duration(seconds: 30), (_) { if (foreground) refresh().then((_) => autoSync()); });
  }
  Future<void> refresh({bool reloadClasses = false}) async {
    final existing = pendingCheck;
    if (existing != null) { await existing; if (!reloadClasses || !mounted) return; }
    if (pendingCheck != null) { await pendingCheck; return; }
    final work = _refresh(reloadClasses: reloadClasses);
    pendingCheck = work;
    try { await work; if (mounted && allowed) unawaited(updateMissingCount()); if (mounted) unawaited(updateRequestCount()); } finally { if (identical(pendingCheck, work)) pendingCheck = null; }
  }
  Future<void> _refresh({bool reloadClasses = false}) async {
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
      if (loaded && !reloadClasses && !offline && allowed == canOpen && data?['blocked'] == result['blocked'] && data?['admin'] == result['admin']) return;
      setState(() {
        if (reloadClasses || offline || allowed != canOpen || data?['blocked'] != result['blocked']) revision++;
        if ((allowed != canOpen && (selected == 'notebooks' || selected == 'daily' || selected == 'missing' || selected == 'week' || selected == 'sharing')) || (offline && selected != 'notebooks' && selected != 'daily' && selected != 'missing') || data?['blocked'] != result['blocked'] || data?['admin'] != result['admin'] || (reloadClasses && selected == 'classes' && !canOpen)) contentKey = GlobalKey<NavigatorState>();
        data = result; allowed = canOpen; loaded = true; offline = false;
      });
    } on PostgrestException {
      if (owner != null) await (await SharedPreferences.getInstance()).remove('notebook_lease_$owner');
      if (mounted) setState(() { allowed = false; loaded = true; offline = true; contentKey = GlobalKey<NavigatorState>(); });
    } on AuthException {
      if (owner != null) await (await SharedPreferences.getInstance()).remove('notebook_lease_$owner');
      if (mounted) setState(() { allowed = false; loaded = true; offline = true; contentKey = GlobalKey<NavigatorState>(); });
    } catch (_) {
      if (owner == null) return;
      final prefs = await SharedPreferences.getInstance();
      final canOpen = data?['blocked'] != true && await checkNotebookAccess(widget.client, owner, prefs);
      if (mounted && widget.client.auth.currentUser?.id == owner) setState(() { if (allowed != canOpen || (!offline && selected != 'notebooks' && selected != 'daily' && selected != 'missing')) contentKey = GlobalKey<NavigatorState>(); loaded = true; offline = true; allowed = canOpen; });
    } finally { checking = false; }
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) { foreground = state == AppLifecycleState.resumed; if (foreground) { refresh().then((_) => autoSync()); } else { requestGeneration++; } }
  @override
  void dispose() { timer?.cancel(); connectivity?.cancel(); syncController.removeListener(syncChanged); syncController.dispose(); WidgetsBinding.instance.removeObserver(this); super.dispose(); }
  @override
  Widget build(BuildContext context) {
    if (!loaded) return const Center(child: CircularProgressIndicator());
    final blocked = data?['blocked'] == true;
    final admin = operatorUiAllowed;
    final destination = blocked ? 'blocked' : ((selected == 'notebooks' || selected == 'daily' || selected == 'missing') && !allowed || (selected == 'week' || selected == 'sharing') && (!allowed || offline)) ? 'classes' : selected == 'admin' && !admin ? 'classes' : selected;
    final entries = <(String, IconData, String)>[
      if (!blocked && allowed) ('daily', Icons.today, 'Tagesübersicht'),
      if (!blocked && allowed) ('missing', Icons.assignment_late, 'Fehlende Mitschriften'),
      if (!blocked && allowed) ('notebooks', Icons.menu_book, 'Meine Schulhefte'),
      if (!blocked && !offline && allowed) ('sharing', Icons.share, 'Klassenfreigaben'),
      if (!blocked && !offline) ('classes', Icons.groups, 'Meine Klassen'),
      if (!blocked && !offline && allowed) ('week', Icons.calendar_today, 'Wochenplan'),
      if (admin) ('admin', Icons.admin_panel_settings, 'Administration'),
      ('account', Icons.settings_outlined, 'Einstellungen'),
    ];
    Widget page() {
      if (blocked) return const Scaffold(body: Center(child: _AccessNotice(icon: Icons.lock_outline, title: 'Dein Konto ist gesperrt', detail: 'Bitte wende dich an deine School-Buddy-Administration.')));
      if ((destination == 'daily' || destination == 'missing') && allowed) return _LocalNotebooks(client: widget.client, verify: verifyNavigation, daily: true, missingOnly: destination == 'missing', onChanged: () => unawaited(updateMissingCount()));
      if (destination == 'notebooks' && allowed) return _LocalNotebooks(client: widget.client, verify: verifyNavigation);
      if (destination == 'sharing' && allowed && !offline) return SharedNotesScreen(client: widget.client, owner: syncController.owner, verify: verifyNavigation, onChanged: () => unawaited(updateMissingCount()));
      if (destination == 'week' && allowed && !offline) return MyWeekScreen(client: widget.client);
      if (destination == 'admin' && admin) return AdminScreen(client: widget.client);
      if (destination == 'account') return Scaffold(appBar: AppBar(title: const Text('Einstellungen')), body: ListView(padding: const EdgeInsets.all(24), children: [_ProfileEditor(client: widget.client, onSaved: () => setState(() {})), if (allowed) MetadataSync(controller: syncController, online: !offline), if (!offline) OutlinedButton.icon(onPressed: () async { await contentKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => CommunitySafetyScreen(safety: CommunitySafety(widget.client, syncController.owner)))); if (mounted) unawaited(updateMissingCount()); }, icon: const Icon(Icons.shield_outlined), label: const Text('Sicherheit & Nutzungsregeln')), OutlinedButton(onPressed: () => contentKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => DiagnosticsScreen(owner: syncController.owner))), child: const Text('Diagnose und Fehlerprotokoll')), if (admin) OutlinedButton(onPressed: () => contentKey.currentState?.push(MaterialPageRoute<void>(builder: (_) => StorageScreen(client: widget.client))), child: const Text('Cloud-Bildspeicher testen'))]));
      return Scaffold(appBar: AppBar(title: const Text('Meine Klassen')), body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 650), child: ListView(padding: const EdgeInsets.all(24), children: [if (!offline) MyClasses(client: widget.client, key: ValueKey(revision), onJoined: () => refresh(reloadClasses: true)), if (!allowed) Text(offline ? 'Offline – bitte online prüfen.' : 'Für Schulhefte benötigst du eine aktive Klassenzugehörigkeit.'), if (!allowed || offline) TextButton(onPressed: () => refresh(reloadClasses: true), child: const Text('Berechtigung aktualisieren'))]))));
    }
    return LayoutBuilder(builder: (context, constraints) {
      final wide = constraints.maxWidth >= 800;
      final primary = entries.where((e) => e.$1 != 'admin' && e.$1 != 'account');
      return Flex(direction: wide ? Axis.horizontal : Axis.vertical, children: [
        if (!wide) SafeArea(bottom: false, child: ColoredBox(color: Theme.of(context).colorScheme.surfaceContainer, child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [const SizedBox(width: 12), Image.asset('assets/school_buddy.png', width: 32, height: 32), const SizedBox(width: 8), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [const Text('School Buddy', style: TextStyle(fontWeight: FontWeight.bold)), FutureBuilder<String>(future: appVersion, builder: (context, snapshot) => Text(snapshot.data ?? '', style: Theme.of(context).textTheme.labelSmall))])), if (allowed) syncIndicator(), PopupMenuButton<String>(icon: const Icon(Icons.menu), onSelected: (v) { if (v == 'logout') { widget.onSignOut?.call(); } else if (v == 'refresh') { refresh(reloadClasses: true); } else { select(v); } }, itemBuilder: (_) => [for (final e in entries.where((e) => e.$1 == 'admin' || e.$1 == 'account')) PopupMenuItem(value: e.$1, child: Text(e.$3)), const PopupMenuItem(value: 'refresh', child: Text('Berechtigung aktualisieren')), const PopupMenuItem(value: 'logout', child: Text('Abmelden'))])]),
          if (primary.isNotEmpty) SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [for (final e in primary) IconButton(tooltip: e.$3, isSelected: destination == e.$1, selectedIcon: menuIcon(e, color: Theme.of(context).colorScheme.primary), icon: menuIcon(e), onPressed: () => select(e.$1))])),
        ]))),
        if (wide) SizedBox(width: 232, child: ColoredBox(color: Theme.of(context).colorScheme.surfaceContainer, child: Column(children: [
          Padding(padding: const EdgeInsets.symmetric(vertical: 16), child: Image.asset('assets/school_buddy.png', width: 40, height: 40)),
          if (wide) const Text('School Buddy', style: TextStyle(fontWeight: FontWeight.bold)),
          FutureBuilder<String>(future: appVersion, builder: (context, snapshot) => Text(snapshot.data ?? '', style: Theme.of(context).textTheme.labelSmall, textAlign: TextAlign.center)),
          if (allowed) syncIndicator(),
          const SizedBox(height: 12),
          Expanded(child: ListView(children: [for (final e in entries) if (wide) ListTile(selected: destination == e.$1, leading: menuIcon(e), title: Text(e.$3), onTap: () => select(e.$1)) else Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: IconButton(tooltip: e.$3, isSelected: destination == e.$1, selectedIcon: menuIcon(e, color: Theme.of(context).colorScheme.primary), icon: menuIcon(e), onPressed: () => select(e.$1)))])),
          if (wide) Padding(padding: const EdgeInsets.all(12), child: Text(displayName(widget.client.auth.currentUser), overflow: TextOverflow.ellipsis)),
          IconButton(tooltip: 'Berechtigung aktualisieren', onPressed: () => refresh(reloadClasses: true), icon: const Icon(Icons.refresh)),
          IconButton(tooltip: 'Abmelden', onPressed: widget.onSignOut, icon: const Icon(Icons.logout)),
          const SizedBox(height: 8),
        ]))),
        Expanded(child: KeyedSubtree(key: ValueKey('$destination/$blocked'), child: Navigator(key: contentKey, onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => page())))),
      ]);
    });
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
  String query = '', filter = 'all';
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
    final all = (snapshot.data as List).cast<Map>();
    final list = all.where((u) => ('${u['display_name']} ${u['email']}').toLowerCase().contains(query.toLowerCase()) && (filter == 'all' || (filter == 'blocked' ? u['blocked'] == true : filter == 'admin' ? u['admin'] == true : u['blocked'] != true))).toList();
    list.sort((a,b) => '${a['display_name'] ?? a['email']}'.toLowerCase().compareTo('${b['display_name'] ?? b['email']}'.toLowerCase()));
    return ListView(padding: const EdgeInsets.all(16), children: [
      Card(child: ListTile(leading: const Icon(Icons.school), title: const Text('Schulen & Klassen'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => OrganizationScreen(client: widget.client))))),
      Card(child: ListTile(leading: const Icon(Icons.flag_outlined), title: const Text('Meldungen & Moderation'), trailing: const Icon(Icons.chevron_right), onTap: busy ? null : () => Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) => ModerationScreen(client: widget.client, owner: widget.client.auth.currentUser!.id))))),
      const SizedBox(height: 16), Text('Benutzerverwaltung', style: Theme.of(context).textTheme.headlineSmall),
      Wrap(spacing: 8, runSpacing: 8, children: [for (final item in [('Gesamt', all.length), ('Aktiv', all.where((u)=>u['blocked']!=true).length), ('Admins', all.where((u)=>u['admin']==true).length), ('Gesperrt', all.where((u)=>u['blocked']==true).length)]) Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(children: [Text('${item.$2}', style: Theme.of(context).textTheme.headlineSmall), Text(item.$1)])))]),
      const SizedBox(height: 12), TextField(onChanged: (v)=>setState(()=>query=v), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Benutzer suchen')),
      const SizedBox(height: 16),
      Wrap(spacing: 8, runSpacing: 8, children: [for(final f in [('all','Alle'),('active','Aktiv'),('blocked','Gesperrt'),('admin','Admins')]) ChoiceChip(label: Text(f.$2), selected: filter==f.$1, onSelected: (_)=>setState(()=>filter=f.$1))]),
      const SizedBox(height: 16),
      for(final u in list) Card(child: ListTile(leading: const CircleAvatar(child: Icon(Icons.person)), title: Text('${u['display_name'] ?? u['email']}'), subtitle: Text('${u['admin']==true?'Administrator':u['blocked']==true?'Gesperrt':'Aktiv'} · ${u['class_count'] ?? 0} Klassen'), trailing: const Icon(Icons.chevron_right), onTap: () async {
        final change = await showDialog<bool>(context: context, builder: (ctx) => _UserDetails(user: u, busy: busy));
        if (change != true || !mounted) return;
        final blocked = u['blocked'] == true;
        final confirmed = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
          title: Text(blocked ? 'Benutzer entsperren?' : 'Benutzer sperren?'),
          content: Text(blocked ? 'Der Benutzer erhält wieder Zugang entsprechend seiner Klassenzugehörigkeiten.' : 'Der Benutzer verliert seine Zugangsberechtigung. Offline-Berechtigungen können erst bei der nächsten Online-Prüfung widerrufen werden.'),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Abbrechen')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(blocked ? 'Entsperren' : 'Sperren'))],
        ));
        if (confirmed == true && mounted) await block(u);
      })),
      if(list.isEmpty) const Text('Keine passenden Benutzer.'),
    ]);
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

class _LocalNotebooks extends StatefulWidget {
  const _LocalNotebooks({required this.client, required this.verify, this.daily = false, this.missingOnly = false, this.onChanged});
  final bool daily, missingOnly;
  final VoidCallback? onChanged;
  final Future<bool> Function() verify;
  final SupabaseClient client;
  @override State<_LocalNotebooks> createState() => _LocalNotebooksState();
}
class _LocalNotebooksState extends State<_LocalNotebooks> {
  late final SchoolStore store = SchoolStore(owner: widget.client.auth.currentUser!.id);
  late final Future<void> ready = prepare();
  Future<void> prepare() async {
    await store.open();
    if (widget.daily) return;
    final owner = widget.client.auth.currentUser?.id;
    try {
      final result = await widget.client.rpc('sb_my_daily_notes', params: {'target_day': isoDay(DateTime.now())}).timeout(const Duration(seconds: 8));
      if (!mounted || widget.client.auth.currentUser?.id != owner) return;
      if (owner == null) return;
      final catalog = await loadNotebookTypes(widget.client, owner);
      final existing = (await store.notebooks()).map((n) => n.id).toSet();
      for (final row in (result as List).cast<Map>()) {
        if (!mounted || widget.client.auth.currentUser?.id != owner) return;
        final subject = '${row['subject_id']}', year = '${row['year_id']}';
        for (final type in catalog.typesFor(row)) {
          final id = await store.nextLiveId(store.managedId(subject, year, typeId: type.id));
          if (existing.contains(id) || (type.id != null && !type.archived)) {
            await ensureSubjectBook(store, row, type);
          }
        }
      }
    } catch (_) { /* Keep locally available notebooks when offline. */ }
  }
  @override void initState() { super.initState(); ready; }
  @override void dispose() { ready.then((_) => store.close()).catchError((Object _) {}); super.dispose(); }
  @override Widget build(BuildContext context) => FutureBuilder<void>(future: ready, builder: (context, snapshot) {
    if (snapshot.hasError) return const Center(child: Text('Schulhefte konnten nicht geöffnet werden.'));
    if (snapshot.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
    return widget.daily ? DailyScreen(client: widget.client, store: store, verify: widget.verify, missingOnly: widget.missingOnly, onChanged: widget.onChanged) : NotebookScreen(store: store, verify: widget.verify, client: widget.client);
  });
}

String displayName(User? user) {
  final name = user?.userMetadata?['display_name'];
  return name is String && name.trim().isNotEmpty ? name : 'Benutzer';
}
class _ProfileEditor extends StatefulWidget {
  const _ProfileEditor({required this.client, required this.onSaved});
  final SupabaseClient client;
  final VoidCallback onSaved;
  @override State<_ProfileEditor> createState() => _ProfileEditorState();
}
class _ProfileEditorState extends State<_ProfileEditor> {
  late final controller = TextEditingController(text: widget.client.auth.currentUser?.userMetadata?['display_name']?.toString() ?? '');
  bool saving = false;
  @override void dispose() { controller.dispose(); super.dispose(); }
  Future<void> save() async {
    final name = controller.text.trim();
    if (name.isEmpty || name.length > 80) return;
    setState(() => saving = true);
    try {
      await widget.client.auth.updateUser(UserAttributes(data: {'display_name': name}));
      if (mounted) { widget.onSaved(); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Anzeigename gespeichert.'))); }
    } catch (_) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Speichern fehlgeschlagen. Bitte online erneut versuchen.'))); }
    finally { if (mounted) setState(() => saving = false); }
  }
  @override Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(20), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Persönliches Profil', style: Theme.of(context).textTheme.titleLarge), const SizedBox(height: 16),
    TextField(controller: controller, maxLength: 80, decoration: const InputDecoration(labelText: 'Anzeigename')),
    Text(widget.client.auth.currentUser?.email ?? ''), const SizedBox(height: 12),
    FilledButton(onPressed: saving ? null : save, child: const Text('Speichern')),
  ])));
}


class _UserDetails extends StatelessWidget {
  const _UserDetails({required this.user, required this.busy});
  final Map user;
  final bool busy;
  String formatDate(dynamic value) {
    final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
    if (date == null) return '–';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}.${two(date.month)}.${date.year}, ${two(date.hour)}:${two(date.minute)} Uhr';
  }
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = (user['display_name'] ?? user['email'] ?? 'Benutzer').toString();
    final blocked = user['blocked'] == true;
    final classes = user['classes'] as List? ?? [];
    return AlertDialog(
      title: Row(children: [CircleAvatar(radius: 26, child: Text(name.trim().isEmpty ? '?' : name.trim().substring(0, 1).toUpperCase())), const SizedBox(width: 12), Expanded(child: Text(name))]),
      content: SizedBox(width: 420, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('${user['email'] ?? '–'}'), const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [Chip(avatar: Icon(blocked ? Icons.block : Icons.check_circle_outline, size: 18), label: Text(blocked ? 'Gesperrt' : 'Aktiv')), if (user['admin'] == true) const Chip(label: Text('Administrator'))]),
        const Divider(height: 32), Text('Kontoinformationen', style: theme.textTheme.titleMedium), const SizedBox(height: 8),
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.calendar_today), title: const Text('Registriert seit'), subtitle: Text(formatDate(user['created_at']))),
        ListTile(contentPadding: EdgeInsets.zero, leading: const Icon(Icons.access_time), title: const Text('Letzte Anmeldung'), subtitle: Text(formatDate(user['last_sign_in_at']))),
        const Divider(height: 32), Text('Klassenzugehörigkeiten (${classes.length})', style: theme.textTheme.titleMedium), const SizedBox(height: 8),
        if (classes.isEmpty) const Text('Keine Klasse zugeordnet.'),
        for (final c in classes) Card(child: ListTile(leading: const Icon(Icons.school), title: Text('${c['name']}'), subtitle: Text('${c['school']}'))),
      ]))),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Schließen')), if (user['admin'] != true) OutlinedButton(onPressed: busy ? null : () => Navigator.pop(context, true), style: blocked ? null : OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error), child: Text(blocked ? 'Entsperren' : 'Benutzer sperren'))],
    );
  }
}
