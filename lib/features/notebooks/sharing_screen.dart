import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/diagnostics.dart';
import '../../core/store.dart';
import '../../core/page_origin.dart';
import 'page_editor.dart' show pageDateLabel;
import '../storage/storage_screen.dart' show prepareCopiedPage;
import 'shared_image_download.dart';
import 'shared_image_request.dart';
import 'shared_copy_plan.dart';
import 'note_requests.dart';
import 'daily_share_target.dart';
import 'notebook_types.dart';
import '../safety/community_safety.dart';

typedef ShareRow = Map<String, dynamic>;

List<ShareRow> shareRows(dynamic raw) =>
    (raw as List).map((r) => ShareRow.from(r as Map)).toList();

/// Never substitute a local entry ID for the cloud ID. Never use a public or
/// signed Storage URL. Only the explicit consent-checked copy flow may write
/// received bytes into the personal database.
class NoteSharing {
  const NoteSharing(this.client, this.owner);
  final SupabaseClient client;
  final String owner;

  void checkAccount() {
    if (client.auth.currentUser?.id != owner) {
      throw StateError('Konto gewechselt.');
    }
  }

  Future<dynamic> _rpc(String name, [Map<String, dynamic>? params]) async {
    checkAccount();
    final result = await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 12));
    checkAccount();
    return result;
  }

  Future<List<ShareRow>> classes() async =>
      shareRows(await _rpc('sb_share_classes'));

  Future<List<ShareRow>> week(String date) async =>
      shareRows(await _rpc('sb_my_week', {'start_day': date}));

  Future<void> publish(
    String entry,
    ShareRow target,
    List<String> pages, {
    required bool allowCopy,
  }) async {
    await _rpc('sb_publish_note_with_copy', {
      'p_entry': entry,
      'p_class': target['id'],
      'p_year': target['year_id'],
      'p_pages': pages,
      'p_allow_copy': allowCopy,
    });
  }

  Future<List<ShareRow>> list(bool mine, int offset, int limit) async =>
      shareRows(
        await _rpc('sb_list_note_shares', {
          'p_mine': mine,
          'p_offset': offset,
          'p_limit': limit,
        }),
      );

  Future<List<ShareRow>> forDates(String from, String to) async => shareRows(
    await _rpc('sb_list_context_note_shares', {'p_from': from, 'p_to': to}),
  );

  Future<ShareRow> dailyStatus(String from, String to) async => ShareRow.from(
    await _rpc('sb_daily_share_status', {'p_from': from, 'p_to': to}) as Map,
  );

  Future<ShareRow> read(String id) async =>
      ShareRow.from(await _rpc('sb_read_shared_note', {'p_share': id}) as Map);

  Future<List<ShareRow>> reportPages(String id) async => shareRows(
    await _rpc('sb_admin_read_report_pages', {'p_report': id}),
  );

  Future<List<ShareRow>> ownShares({
    String? entry,
    String? book,
    String? date,
  }) async => shareRows(
    await _rpc('sb_own_note_shares', {
      'p_entry': entry,
      'p_book': book,
      'p_date': date,
    }),
  );

  Future<void> revoke(String id) async {
    await _rpc('sb_revoke_note_share', {'p_share': id});
  }

  Future<Uint8List> download(ShareRow page) async {
    checkAccount();
    final session = client.auth.currentSession;
    if (session == null || session.user.id != owner) {
      throw StateError('Konto gewechselt.');
    }
    // The transport uses the public configuration used at login. SDK header
    // getters do not necessarily contain the key injected at send time.
    final transport = http.Client();
    try {
      final bytes = await downloadSharedImage(
        httpClient: transport,
        accessToken: session.accessToken,
        path: page['storage_path'],
        pageId: page['page_id'],
        nonce: const Uuid().v4(),
      );
      checkAccount();
      return bytes;
    } finally {
      transport.close();
    }
  }
}

// Keep diagnostic codes useful without recording URLs, JWTs, image data,
// foreign note metadata or server exception messages.
String _shareFailureCode(Object error) {
  if (error is SharedImageHttpException) return 'HTTP ${error.statusCode}';
  if (error is SharedImageFormatException) {
    return 'IMG-${error.problem.name}';
  }
  if (error is PostgrestException) {
    final code = error.code;
    if (code != null && RegExp(r'^[A-Z0-9]{5,10}$').hasMatch(code)) {
      return 'RPC $code';
    }
  }
  if (error is TimeoutException) return 'Zeitüberschreitung';
  if (error is FormatException || error is TypeError) return 'Datenformat';
  if (error is http.ClientException) return 'Netzwerk';
  return 'Abruffehler';
}

String _classLabel(ShareRow row) =>
    '${row['name']} · ${row['year']} · ${row['school']}';

String _catalogClass(ShareRow row) =>
    '${row['class_name']} · ${row['year_name']} · ${row['school_name']}';

String _publishFailure(Object error) {
  if (error is PostgrestException) {
    if (error.details == 'SB_MODERATED' || error.details == 'SB_TERMS_REQUIRED') {
      return communityActionError(error);
    }
    if (error.code == '22023') {
      return 'Nicht alle ausgewählten Seiten sind in der Cloud verfügbar. '
          'Bitte zuerst synchronisieren und danach erneut versuchen.';
    }
    if (error.code == '42501') {
      return 'Die Mitschrift oder die gewählte Klasse ist nicht mehr verfügbar.';
    }
    if (error.code == 'PGRST202' || error.code == '42883') {
      return 'Die Freigabefunktion ist serverseitig noch nicht eingerichtet.';
    }
  }
  return 'Die Freigabe konnte nicht bestätigt werden. Bitte unter '
      '„Meine Freigaben“ prüfen und gegebenenfalls erneut versuchen.';
}

class ShareNoteScreen extends StatefulWidget {
  const ShareNoteScreen({
    super.key,
    required this.client,
    required this.store,
    required this.entry,
    this.preferredClass,
    this.preferredYear,
    this.dailySubject,
  });
  final String? preferredClass, preferredYear, dailySubject;
  final SupabaseClient client;
  final SchoolStore store;
  final NoteEntry entry;

  @override
  State<ShareNoteScreen> createState() => _ShareNoteScreenState();
}

class _ShareNoteScreenState extends State<ShareNoteScreen> {
  late final sharing = NoteSharing(widget.client, widget.store.owner!);
  String? cloudId, classId, message;
  List<ShareRow> classes = [];
  List<NotePage> pages = [];
  final selectedPages = <String>{};
  bool loading = true, saving = false, allowCopy = true;
  bool classChosenManually = false;
  int importedPages = 0;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  Future<void> load() async {
    if (saving) return;
    setState(() {
      loading = true;
      message = null;
    });
    try {
      final targets = await sharing.classes();
      String? defaultClass;
      if (widget.preferredClass == null &&
          widget.preferredYear != null &&
          widget.dailySubject != null) {
        final year = widget.preferredYear!;
        var weekRows = <ShareRow>[];
        // No extra RPC for the ordinary single-class case. If the year has
        // several classes, resolve the exact subject/date in their week plans.
        if (targets.where((r) => r['year_id'] == year).length > 1) {
          try {
            weekRows = await sharing.week(widget.entry.date);
          } catch (_) {
            // A plan lookup failure must never guess between several classes.
            // Existing explicit class selection remains available.
          }
        }
        defaultClass = dailyShareClass(
          activeClasses: targets,
          year: year,
          subject: widget.dailySubject!,
          date: widget.entry.date,
          weekRows: weekRows,
        );
      }
      final localPages = await widget.store.pages(widget.entry.id);
      final alias = await widget.store.cloudEntryId(widget.entry.id);
      sharing.checkAccount();
      if (!mounted) return;
      setState(() {
        classes = widget.preferredClass == null
            ? targets
            : targets
                  .where(
                    (r) =>
                        r['id'] == widget.preferredClass &&
                        r['year_id'] == widget.preferredYear,
                  )
                  .toList();
        pages = localPages.where((p) => p.origin == null).toList();
        importedPages = localPages.length - pages.length;
        cloudId = alias;
        selectedPages
          ..clear()
          ..addAll(pages.map((p) => p.id));
        // Preserve a deliberate selection if it is still authorized. The
        // request entry point remains strictly scoped to its exact class.
        if (!classes.any((r) => r['id'] == classId)) {
          classChosenManually = false;
        }
        if (!classChosenManually) {
          classId = widget.preferredClass != null && classes.length == 1
              ? widget.preferredClass
              : defaultClass;
        }
      });
    } catch (_) {
      if (mounted)
        setState(() {
          classes = [];
          pages = [];
          importedPages = 0;
          cloudId = null;
          classId = null;
          classChosenManually = false;
          selectedPages.clear();
          message = 'Klassen konnten nicht geladen werden. Freigaben benötigen eine Online-Verbindung.';
        });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  bool get canPublish =>
      !loading &&
      !saving &&
      cloudId != null &&
      classId != null &&
      selectedPages.isNotEmpty &&
      selectedPages.length <= 200;

  Future<void> publish() async {
    if (!canPublish) return;
    final target = classes.firstWhere((r) => r['id'] == classId);
    final ids = [
      for (final p in pages)
        if (selectedPages.contains(p.id)) p.id,
    ];
    final entry = cloudId!;
    final confirmedAllowCopy = allowCopy;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mitschrift freigeben?'),
        content: Text(
          '${ids.length} Seite(n) für alle Mitglieder von '
          '${_classLabel(target)} freigeben?\n\n'
          'Eine bestehende Freigabe dieser Mitschrift für diese Klasse wird '
          'durch die ausgewählten Seiten ersetzt. Neue Seiten bleiben privat.\n\n'
          '${confirmedAllowCopy ? 'Übernahme erlaubt: Klassenmitglieder dürfen die freigegebenen Seiten in ihre eigenen Hefte kopieren. Gespeicherte Kopien bleiben auch nach einem Widerruf erhalten.' : 'Die Mitschrift ist in School Buddy nur online lesbar; die Übernahme ist nicht erlaubt.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Freigeben'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || saving) return;
    setState(() {
      saving = true;
      message = null;
    });
    try {
      if (!await ensureCommunityTerms(
        context, CommunitySafety(sharing.client, sharing.owner),
      ) || !mounted) return;
      sharing.checkAccount();
      final live = await widget.store.pageIds(widget.entry.id);
      final alias = await widget.store.cloudEntryId(widget.entry.id);
      if (alias != entry || !live.toSet().containsAll(ids)) {
        throw StateError('Die Mitschrift wurde inzwischen geändert.');
      }
      await sharing.publish(entry, target, ids, allowCopy: confirmedAllowCopy);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mitschrift freigegeben. Du kannst die Freigabe am Tag, in der Mitschrift oder unter „Klassenfreigaben“ widerrufen.',
          ),
        ),
      );
      Navigator.pop(context);
    } catch (e) {
      if (mounted)
        setState(() {
          message = e is StateError
              ? 'Die Mitschrift oder das Konto wurde inzwischen geändert. Bitte neu öffnen.'
              : _publishFailure(e);
        });
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !saving,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Mitschrift freigeben'),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: loading || saving ? null : load,
          ),
        ],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  '${widget.entry.title} · ${pageDateLabel(widget.entry.date)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 12),
                const Text('Klasse auswählen'),
                const SizedBox(height: 4),
                if (classes.isEmpty)
                  const Text('Keine aktive Klasse für eine Freigabe verfügbar.')
                else
                  DropdownButton<String>(
                    isExpanded: true,
                    value: classId,
                    hint: const Text('Bitte auswählen'),
                    items: [
                      for (final c in classes)
                        DropdownMenuItem<String>(
                          value: c['id'] as String,
                          child: Text(
                            _classLabel(c),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: saving
                        ? null
                        : (value) => setState(() {
                            classId = value;
                            classChosenManually = true;
                          }),
                  ),
                if (cloudId == null && pages.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Diese Mitschrift ist noch nicht synchronisiert. Bitte unter Einstellungen „Jetzt synchronisieren“ wählen und danach hier aktualisieren.',
                    ),
                  ),
                const SizedBox(height: 12),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Übernahme in eigene Hefte erlauben'),
                  subtitle: const Text(
                    'Gespeicherte Kopien bleiben auch nach einem Widerruf erhalten.',
                  ),
                  value: allowCopy,
                  onChanged: saving
                      ? null
                      : (value) => setState(() => allowCopy = value == true),
                ),
                if (importedPages > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text(
                      'Übernommene Seiten werden nicht erneut freigegeben.',
                    ),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${selectedPages.length} von ${pages.length} Seiten',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    TextButton(
                      onPressed: saving || pages.isEmpty
                          ? null
                          : () => setState(() {
                              if (selectedPages.length == pages.length) {
                                selectedPages.clear();
                              } else {
                                selectedPages.addAll(pages.map((p) => p.id));
                              }
                            }),
                      child: Text(
                        selectedPages.length == pages.length ? 'Keine' : 'Alle',
                      ),
                    ),
                  ],
                ),
                if (pages.isEmpty)
                  Text(
                    importedPages > 0
                        ? 'Keine eigenen Seiten zur Freigabe vorhanden.'
                        : 'Diese Mitschrift enthält keine Seiten.',
                  ),
                if (selectedPages.length > 200)
                  const Text('Maximal 200 Seiten pro Freigabe auswählen.'),
                for (var i = 0; i < pages.length; i++)
                  Card(
                    child: ListTile(
                      onTap: saving
                          ? null
                          : () => setState(() {
                              if (!selectedPages.remove(pages[i].id))
                                selectedPages.add(pages[i].id);
                            }),
                      leading: SizedBox(
                        width: 56,
                        height: 56,
                        child: Image.memory(
                          pages[i].bytes,
                          fit: BoxFit.contain,
                          cacheWidth: 180,
                        ),
                      ),
                      title: Text('Seite ${i + 1}'),
                      trailing: Checkbox(
                        value: selectedPages.contains(pages[i].id),
                        onChanged: saving
                            ? null
                            : (value) => setState(() {
                                if (value == true) {
                                  selectedPages.add(pages[i].id);
                                } else {
                                  selectedPages.remove(pages[i].id);
                                }
                              }),
                      ),
                    ),
                  ),
                if (message != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(message!),
                  ),
                if (saving) const LinearProgressIndicator(),
              ],
            ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: FilledButton.icon(
            onPressed: canPublish ? publish : null,
            icon: const Icon(Icons.share),
            label: const Text('Ausgewählte Seiten freigeben'),
          ),
        ),
      ),
    ),
  );
}

class SharedNotesScreen extends StatefulWidget {
  const SharedNotesScreen({
    super.key,
    required this.client,
    required this.owner,
    required this.verify,
    this.onChanged,
  });
  final Future<bool> Function() verify;
  final SupabaseClient client;
  final String owner;
  final VoidCallback? onChanged;

  @override
  State<SharedNotesScreen> createState() => _SharedNotesScreenState();
}

class _SharedNotesScreenState extends State<SharedNotesScreen>
    with WidgetsBindingObserver {
  late final sharing = NoteSharing(widget.client, widget.owner);
  late final safety = CommunitySafety(widget.client, widget.owner);
  static const pageSize = 40;
  List<ShareRow> rows = [];
  bool mine = false, loading = true, revoking = false, foreground = true;
  int offset = 0, request = 0;
  String? message;
  Timer? timer;
  StreamSubscription<AuthState>? auth;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auth = widget.client.auth.onAuthStateChange.listen((_) {
      if (widget.client.auth.currentUser?.id != widget.owner && mounted) {
        request++;
        setState(() {
          rows = [];
          loading = false;
          message = 'Konto gewechselt.';
        });
      }
    });
    timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (foreground && !loading && !revoking) unawaited(load(silent: true));
    });
    unawaited(load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground && !revoking) unawaited(load(silent: true));
  }

  @override
  void dispose() {
    timer?.cancel();
    auth?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> load({bool silent = false}) async {
    final token = ++request;
    final currentMine = mine;
    final currentOffset = offset;
    if (!silent)
      setState(() {
        loading = true;
        rows = [];
        message = null;
      });
    try {
      final result = await sharing.list(currentMine, currentOffset, pageSize);
      if (!mounted || token != request) return;
      if (result.isEmpty && currentOffset > 0) {
        setState(() => offset = currentOffset - pageSize);
        await load();
        return;
      }
      setState(() {
        rows = result;
        message = null;
        loading = false;
      });
    } catch (_) {
      if (mounted && token == request)
        setState(() {
          rows = [];
          loading = false;
          message = 'Freigaben sind derzeit nicht verfügbar. Bitte online erneut versuchen.';
        });
    }
  }

  void select(bool value) {
    if (mine == value || revoking) return;
    setState(() {
      mine = value;
      offset = 0;
    });
    unawaited(load());
  }

  Future<void> revoke(ShareRow row) async {
    if (revoking) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Freigabe widerrufen?'),
        content: Text(
          'Die Klasse ${row['class_name']} kann diese Mitschrift danach nicht mehr abrufen. Deine eigene Mitschrift bleibt erhalten. Bereits erlaubte und gespeicherte Kopien bei anderen bleiben ebenfalls erhalten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Widerrufen'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true || revoking) return;
    setState(() => revoking = true);
    try {
      await sharing.revoke(row['id'] as String);
      if (mounted) await load();
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Widerruf konnte nicht bestätigt werden. Bitte aktualisieren und erneut prüfen.',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => revoking = false);
    }
  }

  Future<void> open(ShareRow row) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            SharedNoteViewer(sharing: sharing, shareId: row['id'] as String),
      ),
    );
    if (mounted) {
      widget.onChanged?.call();
      await load(silent: true);
    }
  }

  Future<void> safetyCenter() async {
    await Navigator.push<void>(context, MaterialPageRoute<void>(
      builder: (_) => CommunitySafetyScreen(safety: safety),
    ));
    if (mounted) {
      widget.onChanged?.call();
      await load();
    }
  }

  Future<void> moderate(ShareRow row, CommunityAction action) async {
    if (revoking) return;
    setState(() => revoking = true);
    try {
      final result = await performCommunityAction(
        context, safety, action,
        kind: 'share', id: row['id'] as String,
        name: row['author_name'] as String? ?? 'Klassenmitglied',
        revision: row['shared_at'] as String?,
      );
      if (!mounted) return;
      if (result != CommunityResult.cancelled) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(result == CommunityResult.blocked
            ? 'Benutzer blockiert.' : 'Meldung wurde an die Administration gesendet.'),
        ));
        widget.onChanged?.call();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(communityActionError(e))),
      );
    } finally {
      if (mounted) {
        setState(() => revoking = false);
        await load();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Klassenfreigaben'),
      actions: [
        IconButton(
          tooltip: 'Sicherheit',
          onPressed: revoking ? null : safetyCenter,
          icon: const Icon(Icons.shield_outlined),
        ),
        IconButton(
          tooltip: 'Aktualisieren',
          onPressed: revoking ? null : () => load(),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ChoiceChip(
              label: const Text('Aus der Klasse'),
              selected: !mine,
              onSelected: revoking ? null : (_) => select(false),
            ),
            ChoiceChip(
              label: const Text('Meine Freigaben'),
              selected: mine,
              onSelected: revoking ? null : (_) => select(true),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: revoking
              ? null
              : () async {
                  await Navigator.push<void>(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => NoteRequestsScreen(
                        requests: NoteRequests(widget.client, widget.owner),
                        verify: widget.verify,
                        onChanged: widget.onChanged,
                      ),
                    ),
                  );
                  if (mounted) unawaited(load(silent: true));
                },
          icon: const Icon(Icons.inbox),
          label: const Text('Anfragen'),
        ),
        const SizedBox(height: 12),
        if (loading || revoking) const LinearProgressIndicator(),
        if (message != null) ...[
          Text(message!),
          TextButton(
            onPressed: loading ? null : () => load(),
            child: const Text('Erneut versuchen'),
          ),
        ] else if (!loading && rows.isEmpty)
          Text(
            mine ? 'Du hast noch keine Mitschrift freigegeben.' : 'In deinen Klassen sind noch keine Mitschriften für dich freigegeben.',
          ),
        for (final row in rows)
          Card(
            child: ListTile(
              leading: Icon(mine ? Icons.share : Icons.description_outlined),
              title: Text(
                '${row['notebook_name']} · ${pageDateLabel('${row['note_date']}')}',
              ),
              subtitle: Text(
                [
                  '${row['note_title']}',
                  _catalogClass(row),
                  if (!mine) '${row['author_name']}',
                  '${row['page_count']} Seite(n)${row['active'] != true ? ' · nicht verfügbar' : ''}',
                  if (row['allow_copy'] == true) 'Übernahme erlaubt',
                ].join('\n'),
              ),
              onTap:
                  !revoking &&
                      row['active'] == true &&
                      (row['page_count'] as num) > 0
                  ? () => open(row)
                  : null,
              trailing: mine
                  ? IconButton(
                      tooltip: 'Freigabe widerrufen',
                      icon: const Icon(Icons.link_off),
                      onPressed: revoking ? null : () => revoke(row),
                    )
                  : CommunityMenu(
                      enabled: !revoking && row['active'] == true,
                      onSelected: (action) => moderate(row, action),
                    ),
            ),
          ),
        if (offset > 0 || rows.length == pageSize)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                tooltip: 'Vorige Liste',
                icon: const Icon(Icons.chevron_left),
                onPressed: offset == 0 || loading || revoking
                    ? null
                    : () {
                        setState(() => offset -= pageSize);
                        unawaited(load());
                      },
              ),
              Text('Liste ${offset ~/ pageSize + 1}'),
              IconButton(
                tooltip: 'Nächste Liste',
                icon: const Icon(Icons.chevron_right),
                onPressed: rows.length < pageSize || loading || revoking
                    ? null
                    : () {
                        setState(() => offset += pageSize);
                        unawaited(load());
                      },
              ),
            ],
          ),
      ],
    ),
  );
}

/// The daily-plan context uses immutable IDs, never notebook labels.
class DailyCopyTarget {
  const DailyCopyTarget({
    required this.subjectId,
    required this.yearId,
    required this.date,
    required this.name,
    required this.color,
    required this.symbol,
    this.types = const [],
    this.incomingType,
  });
  final String subjectId, yearId, date, name, symbol;
  final int color;
  final List<NotebookType> types;
  final String? incomingType;

  List<NotebookType> get choices => types.isNotEmpty
      ? types
      : [
          NotebookType(
            label: 'Allgemein',
            name: name,
            color: color,
            symbol: symbol,
          ),
        ];
}

/// Online only. Keep at most the currently displayed image in memory and
/// discard it on loss of the account, connection, or share authorization.
class SharedNoteViewer extends StatefulWidget {
  const SharedNoteViewer({
    super.key,
    required this.sharing,
    required this.shareId,
    this.copyTarget,
    this.moderation = false,
  });
  final NoteSharing sharing;
  final String shareId;
  final DailyCopyTarget? copyTarget;
  final bool moderation;

  @override
  State<SharedNoteViewer> createState() => _SharedNoteViewerState();
}

class _SharedNoteViewerState extends State<SharedNoteViewer>
    with WidgetsBindingObserver {
  Timer? timer;
  StreamSubscription<AuthState>? auth;
  StreamSubscription<List<ConnectivityResult>>? connectivity;
  ShareRow? note;
  List<ShareRow> pages = [];
  MemoryImage? image;
  String? imagePath, message;
  int index = 0, generation = 0;
  bool foreground = true, checking = false, loading = true, safetyBusy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auth = widget.sharing.client.auth.onAuthStateChange.listen((_) {
      if (widget.sharing.client.auth.currentUser?.id != widget.sharing.owner &&
          mounted) {
        invalidate('Konto gewechselt.');
      }
    });
    connectivity = Connectivity().onConnectivityChanged.listen((results) {
      if (!mounted) return;
      if (results.every((r) => r == ConnectivityResult.none)) {
        invalidate(
          'Offline – freigegebene Mitschriften sind nur online verfügbar.',
        );
      } else if (foreground && !checking) {
        unawaited(load());
      }
    }, onError: (Object _) {});
    timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (foreground && !checking) unawaited(load(silent: true));
    });
    unawaited(load());
  }

  void releaseImage() {
    final old = image;
    image = null;
    imagePath = null;
    if (old != null) unawaited(old.evict());
  }

  void invalidate(String reason) {
    generation++;
    checking = false;
    if (!mounted) return;
    setState(() {
      releaseImage();
      note = null;
      pages = [];
      index = 0;
      loading = false;
      message = reason;
    });
  }

  bool valid(int token) =>
      mounted &&
      foreground &&
      token == generation &&
      widget.sharing.client.auth.currentUser?.id == widget.sharing.owner;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
      invalidate('Freigabe wird beim Fortsetzen erneut geprüft.');
    } else {
      unawaited(load());
    }
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    auth?.cancel();
    connectivity?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    releaseImage();
    super.dispose();
  }

  Future<void> load({int? target, bool silent = false}) async {
    if (!foreground || (checking && silent)) return;
    final token = ++generation;
    checking = true;
    final requested = target ?? index;
    if (!silent)
      setState(() {
        loading = true;
        message = null;
      });
    var stage = 'Freigabe';
    try {
      final result = widget.moderation
          ? <String, dynamic>{
              'notebook_name': 'Gemeldete Mitschrift',
              'is_mine': true,
              'pages': await widget.sharing.reportPages(widget.shareId),
            }
          : await widget.sharing.read(widget.shareId);
      if (!valid(token)) return;
      final available = shareRows(result['pages']);
      if (available.isEmpty) throw StateError('Freigabe nicht verfügbar.');
      var next = requested.clamp(0, available.length - 1).toInt();
      if (target == null && imagePath != null) {
        final stillThere = available.indexWhere(
          (p) => p['storage_path'] == imagePath,
        );
        if (stillThere >= 0) next = stillThere;
      }
      final row = available[next];
      final path = row['storage_path'] as String;
      if (imagePath == path && image != null) {
        setState(() {
          note = result;
          pages = available;
          index = next;
          loading = false;
          message = null;
        });
        return;
      }
      setState(() {
        releaseImage();
        note = result;
        pages = available;
        index = next;
        loading = true;
      });
      stage = 'Bild';
      final bytes = await widget.sharing.download(row);
      if (!valid(token)) return;
      setState(() {
        image = MemoryImage(bytes);
        imagePath = path;
        loading = false;
        message = null;
      });
    } catch (error, stack) {
      if (valid(token)) {
        final code = _shareFailureCode(error);
        invalidate(
          stage == 'Bild'
              ? 'Die Freigabe ist vorhanden, aber das Bild konnte nicht geladen werden ($code).'
              : widget.moderation
                ? 'Die gemeldete Version ist nicht mehr verfügbar.'
                : 'Die Freigabe konnte nicht geladen werden ($code).',
        );
        unawaited(
          Diagnostics.record(
            widget.sharing.owner,
            'sharedNote/$stage/$code',
            error,
            stack,
          ),
        );
      }
    } finally {
      if (mounted && token == generation) checking = false;
    }
  }

  Future<void> copyPages() async {
    final metadata = note;
    if (widget.moderation || safetyBusy || loading ||
        metadata?['allow_copy'] != true ||
        metadata?['is_mine'] != false ||
        pages.isEmpty)
      return;
    final pageId = pages[index]['page_id'] as String;
    final result = await Navigator.push<int>(
      context,
      MaterialPageRoute<int>(
        builder: (_) => _SharedPageCopyScreen(
          sharing: widget.sharing,
          shareId: widget.shareId,
          initialPageId: pageId,
          target: widget.copyTarget,
        ),
      ),
    );
    if (mounted && result != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result == 0
                ? 'Alle ausgewählten Seiten sind bereits in deinem Heft.'
                : '$result ${result == 1 ? 'Seite übernommen' : 'Seiten übernommen'}',
          ),
        ),
      );
      unawaited(load());
    }
  }

  Future<void> moderate(CommunityAction action) async {
    final metadata = note;
    if (widget.moderation || safetyBusy || metadata == null ||
        metadata['is_mine'] != false) return;
    setState(() => safetyBusy = true);
    try {
      final result = await performCommunityAction(
        context, CommunitySafety(widget.sharing.client, widget.sharing.owner), action,
        kind: 'share', id: widget.shareId,
        name: metadata['author_name'] as String? ?? 'Klassenmitglied',
        revision: metadata['shared_at'] as String?,
      );
      if (!mounted) return;
      if (result == CommunityResult.blocked) {
        invalidate('Benutzer blockiert.');
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Benutzer blockiert.')),
        );
        if (ModalRoute.of(context)?.isCurrent == true) Navigator.pop(context);
      } else if (result == CommunityResult.reported) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Meldung wurde an die Administration gesendet.')),
        );
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(communityActionError(e))),
      );
    } finally {
      if (mounted) setState(() => safetyBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final metadata = note;
    final loaded = image;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          metadata == null
              ? 'Geteilte Mitschrift'
              : '${metadata['notebook_name']}',
        ),
        actions: [
          if (!widget.moderation && metadata?['is_mine'] == false)
            CommunityMenu(
              enabled: !safetyBusy,
              onSelected: moderate,
            ),
          IconButton(
            tooltip: 'Zugriff erneut prüfen',
            icon: const Icon(Icons.refresh),
            onPressed: loading || safetyBusy ? null : () => load(),
          ),
        ],
      ),
      body: Column(
        children: [
          if (metadata != null && !widget.moderation)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '${metadata['note_title']} · ${pageDateLabel('${metadata['note_date']}')}\n'
                '${metadata['author_name']} · ${metadata['class_name']}',
                textAlign: TextAlign.center,
              ),
            ),
          if (metadata != null && metadata['is_mine'] == false)
            if (metadata['allow_copy'] == true)
              OutlinedButton.icon(
                onPressed: loading || safetyBusy || pages.isEmpty ? null : copyPages,
                icon: const Icon(Icons.content_copy),
                label: const Text('Seiten übernehmen'),
              )
            else
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Text('Nur ansehen · keine Übernahme freigegeben'),
              ),
          Expanded(
            child: loading
                ? const Center(child: CircularProgressIndicator())
                : loaded == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        message ?? 'Keine Seite verfügbar.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : InteractiveViewer(
                    key: ValueKey(imagePath),
                    minScale: 1,
                    maxScale: 5,
                    child: SizedBox.expand(
                      child: Image(
                        image: loaded,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Text('Bild konnte nicht angezeigt werden.'),
                        ),
                      ),
                    ),
                  ),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              tooltip: 'Vorige Seite',
              icon: const Icon(Icons.chevron_left),
              onPressed: loading || index == 0
                  ? null
                  : () => load(target: index - 1),
            ),
            Text(
              pages.isEmpty
                  ? 'Nur online'
                  : 'Seite ${index + 1} / ${pages.length}',
            ),
            IconButton(
              tooltip: 'Nächste Seite',
              icon: const Icon(Icons.chevron_right),
              onPressed: loading || index + 1 >= pages.length
                  ? null
                  : () => load(target: index + 1),
            ),
          ],
        ),
      ),
    );
  }
}

/// The ordinary viewer never saves foreign images. This separate screen only
/// copies selected pages after explicit author consent and user confirmation.
class _SharedPageCopyScreen extends StatefulWidget {
  const _SharedPageCopyScreen({
    required this.sharing,
    required this.shareId,
    required this.initialPageId,
    required this.target,
  });
  final NoteSharing sharing;
  final String shareId, initialPageId;
  final DailyCopyTarget? target;

  @override
  State<_SharedPageCopyScreen> createState() => _SharedPageCopyScreenState();
}

class _SharedPageCopyScreenState extends State<_SharedPageCopyScreen>
    with WidgetsBindingObserver {
  ShareRow? note;
  List<ShareRow> pages = [];
  List<Notebook> notebooks = [];
  final selected = <String>{};
  String? bookId, message;
  bool loading = true, saving = false, foreground = true;
  int generation = 0, progress = 0;
  StreamSubscription<AuthState>? auth;

  bool valid(int token) =>
      mounted &&
      foreground &&
      token == generation &&
      widget.sharing.client.auth.currentUser?.id == widget.sharing.owner;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auth = widget.sharing.client.auth.onAuthStateChange.listen((_) {
      if (mounted &&
          widget.sharing.client.auth.currentUser?.id != widget.sharing.owner) {
        invalidate('Konto gewechselt.');
      }
    });
    unawaited(load());
  }

  void invalidate(String reason) {
    generation++;
    if (!mounted) return;
    setState(() {
      note = null;
      pages = [];
      notebooks = [];
      selected.clear();
      bookId = null;
      loading = false;
      message = reason;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
      invalidate('Übernahme unterbrochen. Bitte erneut prüfen.');
    } else if (!saving) {
      unawaited(load());
    }
  }

  @override
  void dispose() {
    generation++;
    auth?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> checkTarget(ShareRow manifest) async {
    final target = widget.target;
    if (target == null) return;
    if (manifest['note_date'] != target.date) {
      throw StateError('Das Datum der Freigabe wurde geändert.');
    }
    final contexts = await widget.sharing.forDates(target.date, target.date);
    if (!contexts.any(
      (row) =>
          row['id'] == widget.shareId &&
          row['subject_id'] == target.subjectId &&
          row['year_id'] == target.yearId &&
          row['note_date'] == target.date &&
          row['type_id'] == target.incomingType,
    )) {
      throw StateError('Freigabe passt nicht mehr zum Tagesplan.');
    }
  }

  void requirePermission(ShareRow manifest) {
    if (manifest['id'] != widget.shareId ||
        manifest['allow_copy'] != true ||
        manifest['is_mine'] != false) {
      throw StateError('Übernahme nicht freigegeben.');
    }
  }

  Future<void> load() async {
    if (!mounted || !foreground || saving) return;
    final token = ++generation;
    setState(() {
      loading = true;
      message = null;
      note = null;
      pages = [];
      selected.clear();
    });
    try {
      final result = await widget.sharing.read(widget.shareId);
      requirePermission(result);
      await checkTarget(result);
      final available = shareRows(result['pages']);
      if (available.isEmpty) throw StateError('Freigabe enthält keine Seiten.');
      var localBooks = <Notebook>[];
      if (widget.target == null) {
        widget.sharing.checkAccount();
        final store = SchoolStore(owner: widget.sharing.owner);
        try {
          await store.open();
          localBooks = await store.notebooks();
        } finally {
          await store.close();
        }
      }
      if (!valid(token)) return;
      setState(() {
        note = result;
        pages = available;
        notebooks = localBooks;
        final target = widget.target;
        if (target != null) {
          if (!target.choices.any((b) => b.key == bookId)) {
            bookId = suggestedNotebookType(target.choices, target.incomingType);
          }
        } else if (!notebooks.any((b) => b.id == bookId)) {
          bookId = null;
        }
        if (available.any((p) => p['page_id'] == widget.initialPageId)) {
          selected.add(widget.initialPageId);
        }
      });
    } catch (e) {
      if (valid(token))
        invalidate(
          'Übernahme derzeit nicht verfügbar (${_shareFailureCode(e)}).',
        );
    } finally {
      if (valid(token)) setState(() => loading = false);
    }
  }

  bool get canSave =>
      !saving &&
      !loading &&
      foreground &&
      note != null &&
      bookId != null &&
      selected.isNotEmpty &&
      selected.length <= SharedCopyPlan.maxPages;

  void toggle(String id, bool value) {
    if (saving || loading) return;
    setState(() {
      if (!value) {
        selected.remove(id);
      } else if (selected.length < SharedCopyPlan.maxPages) {
        selected.add(id);
      }
    });
  }

  Future<void> save() async {
    if (!canSave) return;
    final displayed = note!;
    final picked = Set<String>.of(selected);
    final destinationId = bookId;
    final token = generation;
    final target = widget.target;
    setState(() {
      saving = true;
      progress = 0;
      message = null;
    });
    final drafts = <SharedPageDraft>[];
    SchoolStore? store;
    int? imported;
    void check() {
      if (!valid(token)) throw StateError('Übernahme unterbrochen.');
      widget.sharing.checkAccount();
    }

    try {
      check();
      final initial = SharedCopyPlan.fromManifest(
        widget.shareId,
        displayed,
        picked,
      );
      final fresh = await widget.sharing.read(widget.shareId);
      initial.verifyUnchanged(fresh);
      await checkTarget(fresh);
      final plan = SharedCopyPlan.fromManifest(widget.shareId, fresh, picked);
      var size = 0;
      for (final page in plan.pages) {
        check();
        final bytes = await widget.sharing.download(page);
        check();
        size += bytes.length;
        if (size > SharedCopyPlan.maxBytes) {
          throw StateError('Auswahl zu groß. Bitte weniger Seiten übernehmen.');
        }
        // The existing image request validates the exact authenticated path.
        // Never save any received data until all chosen downloads succeeded.
        final prepared = await compute(prepareCopiedPage, bytes);
        check();
        drafts.add(SharedPageDraft(prepared.bytes, plan.originFor(page)));
        setState(() => progress = drafts.length);
      }
      check();
      final latest = await widget.sharing.read(widget.shareId);
      plan.verifyUnchanged(latest);
      await checkTarget(latest);
      check();
      final local = SchoolStore(owner: widget.sharing.owner);
      store = local;
      await local.open();
      check();
      final String book;
      if (target == null) {
        book = destinationId!;
      } else {
        final selectedType = target.choices.firstWhere(
          (b) => b.key == destinationId,
        );
        book = (await local.ensureManagedNotebook(
          target.subjectId,
          target.yearId,
          selectedType.name,
          selectedType.color,
          selectedType.symbol,
          typeId: selectedType.id,
          recreate: true,
        )).id;
      }
      check();
      imported = await local.copySharedPages(
        book,
        plan.date,
        drafts,
        stillAuthorized: () => valid(token),
      );
      if (imported > 0) SchoolStore.cloudChanges(widget.sharing.owner);
    } catch (e) {
      if (mounted && valid(token)) {
        setState(
          () => message = e is StateError
              ? '${e.message} Bitte aktualisieren und erneut versuchen.'
              : 'Übernahme fehlgeschlagen (${_shareFailureCode(e)}). Es wurde keine unvollständige Auswahl gespeichert.',
        );
      }
    } finally {
      drafts.clear();
      try {
        await store?.close();
      } catch (_) {
        // A completed transaction remains completed even if closing fails.
      }
      if (mounted) {
        setState(() => saving = false);
        if (imported != null && valid(token)) {
          Navigator.pop(context, imported);
        } else if (foreground && token != generation) {
          unawaited(load());
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = note;
    final target = widget.target;
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Seiten übernehmen'),
          actions: [
            IconButton(
              tooltip: 'Freigabe erneut prüfen',
              onPressed: saving || loading ? null : load,
              icon: const Icon(Icons.refresh),
            ),
          ],
        ),
        body: loading
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (info != null) ...[
                    Text(
                      '${info['author_name']} · ${pageDateLabel(info['note_date'] as String)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    const Text('Zielheft'),
                    if (target != null &&
                        target.choices.length == 1 &&
                        bookId != null)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.menu_book),
                        title: Text(target.choices.single.name),
                        subtitle: Text(pageDateLabel(target.date)),
                      )
                    else if (target != null)
                      DropdownButton<String>(
                        isExpanded: true,
                        value: bookId,
                        hint: const Text('Passendes Zielheft auswählen'),
                        items: [
                          for (final type in target.choices)
                            DropdownMenuItem(
                              value: type.key,
                              child: Text(
                                type.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (v) => setState(() => bookId = v),
                      )
                    else if (notebooks.isEmpty)
                      const Text(
                        'Noch kein eigenes Schulheft vorhanden. Öffne zuerst den passenden Tagesplan.',
                      )
                    else
                      DropdownButton<String>(
                        isExpanded: true,
                        value: bookId,
                        hint: const Text('Eigenes Heft auswählen'),
                        items: [
                          for (final book in notebooks)
                            DropdownMenuItem(
                              value: book.id,
                              child: Text(
                                book.name,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                        ],
                        onChanged: saving
                            ? null
                            : (v) => setState(() => bookId = v),
                      ),
                    const SizedBox(height: 8),
                    const Text(
                      'Die ausgewählten Seiten werden als persönliche Kopien am Datum der Freigabe gespeichert. Sie bleiben bei dir, auch wenn die Freigabe später widerrufen wird.',
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${selected.length} von ${pages.length} Seiten',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        if (pages.length <= SharedCopyPlan.maxPages)
                          TextButton(
                            onPressed: saving
                                ? null
                                : () => setState(() {
                                    if (selected.length == pages.length) {
                                      selected.clear();
                                    } else {
                                      selected
                                        ..clear()
                                        ..addAll(
                                          pages.map(
                                            (p) => p['page_id'] as String,
                                          ),
                                        );
                                    }
                                  }),
                            child: Text(
                              selected.length == pages.length
                                  ? 'Keine'
                                  : 'Alle',
                            ),
                          ),
                      ],
                    ),
                    if (pages.length > SharedCopyPlan.maxPages)
                      const Text('Maximal 20 Seiten pro Übernahme.'),
                    for (var i = 0; i < pages.length; i++)
                      CheckboxListTile(
                        key: ValueKey(pages[i]['page_id']),
                        title: Text('Seite ${i + 1}'),
                        value: selected.contains(pages[i]['page_id']),
                        onChanged:
                            saving ||
                                (!selected.contains(pages[i]['page_id']) &&
                                    selected.length >= SharedCopyPlan.maxPages)
                            ? null
                            : (v) => toggle(
                                pages[i]['page_id'] as String,
                                v == true,
                              ),
                      ),
                  ],
                  if (saving) ...[
                    LinearProgressIndicator(
                      value: selected.isEmpty
                          ? null
                          : progress / selected.length,
                    ),
                    Text('$progress von ${selected.length} Seiten geladen'),
                  ],
                  if (message != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        message!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
        bottomNavigationBar: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton.icon(
              onPressed: canSave ? save : null,
              icon: const Icon(Icons.content_copy),
              label: Text(
                '${selected.length} ${selected.length == 1 ? 'Seite übernehmen' : 'Seiten übernehmen'}',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fetch fresh owner-only management rows instead of using stale daily flags.
/// The same screen can manage a day across several books or one exact entry.
Future<void> showOwnShareManager(
  BuildContext context,
  NoteSharing sharing, {
  required String title,
  required Future<List<ShareRow>> Function() load,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute<void>(
    builder: (_) =>
        _OwnShareManager(sharing: sharing, title: title, load: load),
  ),
);

class _OwnShareManager extends StatefulWidget {
  const _OwnShareManager({
    required this.sharing,
    required this.title,
    required this.load,
  });
  final NoteSharing sharing;
  final String title;
  final Future<List<ShareRow>> Function() load;

  @override
  State<_OwnShareManager> createState() => _OwnShareManagerState();
}

class _OwnShareManagerState extends State<_OwnShareManager> {
  late Future<List<ShareRow>> data = widget.load();
  bool busy = false;

  Future<void> revoke(ShareRow row) async {
    if (busy) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Freigabe widerrufen?'),
        content: Text(
          'Die Klasse ${row['class_name']} kann diese Mitschrift danach nicht mehr abrufen. Deine eigene Mitschrift und bereits gespeicherte Kopien bleiben erhalten.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Widerrufen'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted || busy) return;
    setState(() => busy = true);
    try {
      await widget.sharing.revoke(row['id'] as String);
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Widerruf konnte nicht bestätigt werden. Bitte erneut prüfen.',
            ),
          ),
        );
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          data = widget.load();
        });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Eigene Freigaben'),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            icon: const Icon(Icons.refresh),
            onPressed: busy ? null : () => setState(() => data = widget.load()),
          ),
        ],
      ),
      body: FutureBuilder<List<ShareRow>>(
        future: data,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done)
            return const Center(child: CircularProgressIndicator());
          if (snapshot.hasError)
            return const Center(
              child: Text('Freigaben derzeit nicht verfügbar.'),
            );
          final rows = snapshot.data ?? [];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(widget.title, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              if (busy) const LinearProgressIndicator(),
              if (rows.isEmpty) const Text('Keine Freigaben vorhanden.'),
              for (final row in rows)
                Card(
                  child: ListTile(
                    title: Text('${row['class_name']} · ${row['year_name']}'),
                    subtitle: Text(
                      '${row['school_name']}\n${row['notebook_name']} · ${row['note_title']}\n${row['page_count']} Seiten · ${row['active'] == true ? 'Aktiv' : 'Nicht verfügbar'}',
                    ),
                    isThreeLine: true,
                    trailing: IconButton(
                      tooltip: 'Widerrufen',
                      icon: const Icon(Icons.link_off),
                      onPressed: busy ? null : () => revoke(row),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
