import 'dart:async';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/diagnostics.dart';
import '../../core/store.dart';
import 'page_editor.dart' show pageDateLabel;
import 'shared_image_download.dart';
import 'shared_image_request.dart';

typedef ShareRow = Map<String, dynamic>;

List<ShareRow> shareRows(dynamic raw) =>
    (raw as List).map((r) => ShareRow.from(r as Map)).toList();

/// Never substitute a local entry ID for the cloud ID. Never use a public or
/// signed Storage URL, or write a received page into the personal database.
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

  Future<void> publish(
    String entry,
    ShareRow target,
    List<String> pages,
  ) async {
    await _rpc('sb_publish_note', {
      'p_entry': entry,
      'p_class': target['id'],
      'p_year': target['year_id'],
      'p_pages': pages,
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

  Future<List<ShareRow>> forDates(String from, String to) async =>
      shareRows(await _rpc('sb_list_context_note_shares', {
        'p_from': from,
        'p_to': to,
      }));

  Future<ShareRow> read(String id) async =>
      ShareRow.from(await _rpc('sb_read_shared_note', {'p_share': id}) as Map);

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
  });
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
  bool loading = true, saving = false;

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
      final localPages = await widget.store.pages(widget.entry.id);
      final alias = await widget.store.cloudEntryId(widget.entry.id);
      sharing.checkAccount();
      if (!mounted) return;
      setState(() {
        classes = targets;
        pages = localPages;
        cloudId = alias;
        selectedPages
          ..clear()
          ..addAll(localPages.map((p) => p.id));
        classId = null; // Explicit choice, even for a single membership.
      });
    } catch (_) {
      if (mounted)
        setState(() {
          classes = [];
          pages = [];
          cloudId = null;
          classId = null;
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
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Mitschrift freigeben?'),
        content: Text(
          '${ids.length} Seite(n) für alle Mitglieder von '
          '${_classLabel(target)} freigeben?\n\n'
          'Eine bestehende Freigabe dieser Mitschrift für diese Klasse wird '
          'durch die ausgewählten Seiten ersetzt. Neue Seiten bleiben privat.',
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
      sharing.checkAccount();
      final live = await widget.store.pageIds(widget.entry.id);
      final alias = await widget.store.cloudEntryId(widget.entry.id);
      if (alias != entry || !live.toSet().containsAll(ids)) {
        throw StateError('Die Mitschrift wurde inzwischen geändert.');
      }
      await sharing.publish(entry, target, ids);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Mitschrift freigegeben. Unter „Klassenfreigaben“ kannst du sie widerrufen.',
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
                        : (value) => setState(() => classId = value),
                  ),
                if (cloudId == null && pages.isNotEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Diese Mitschrift ist noch nicht synchronisiert. Bitte unter Einstellungen „Jetzt synchronisieren“ wählen und danach hier aktualisieren.',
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
                  const Text('Diese Mitschrift enthält keine Seiten.'),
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
  });
  final SupabaseClient client;
  final String owner;

  @override
  State<SharedNotesScreen> createState() => _SharedNotesScreenState();
}

class _SharedNotesScreenState extends State<SharedNotesScreen>
    with WidgetsBindingObserver {
  late final sharing = NoteSharing(widget.client, widget.owner);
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
          'Die Klasse ${row['class_name']} kann diese Mitschrift danach nicht mehr abrufen. Deine eigene Mitschrift bleibt erhalten.',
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
    if (mounted) await load(silent: true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Klassenfreigaben'),
      actions: [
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
                  : const Icon(Icons.chevron_right),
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

/// Online only. Keep at most the currently displayed image in memory and
/// discard it on loss of the account, connection, or share authorization.
class SharedNoteViewer extends StatefulWidget {
  const SharedNoteViewer({
    super.key,
    required this.sharing,
    required this.shareId,
  });
  final NoteSharing sharing;
  final String shareId;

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
  bool foreground = true, checking = false, loading = true;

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
      final result = await widget.sharing.read(widget.shareId);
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
          IconButton(
            tooltip: 'Zugriff erneut prüfen',
            icon: const Icon(Icons.refresh),
            onPressed: loading ? null : () => load(),
          ),
        ],
      ),
      body: Column(
        children: [
          if (metadata != null)
            Padding(
              padding: const EdgeInsets.all(8),
              child: Text(
                '${metadata['note_title']} · ${pageDateLabel('${metadata['note_date']}')}\n'
                '${metadata['author_name']} · ${metadata['class_name']}',
                textAlign: TextAlign.center,
              ),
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
