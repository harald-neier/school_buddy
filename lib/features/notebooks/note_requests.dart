import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/store.dart';
import '../curriculum/curriculum.dart' show subjectColor, symbols;
import 'daily_screen.dart';
import 'page_editor.dart' show pageDateLabel;
import 'screens.dart';
import 'notebook_context.dart';
import '../safety/community_safety.dart';

typedef RequestRow = Map<String, dynamic>;

class NoteRequests {
  const NoteRequests(this.client, this.owner);
  final SupabaseClient client;
  final String owner;
  void checkAccount() {
    if (client.auth.currentUser?.id != owner)
      throw StateError('Konto gewechselt.');
  }

  Future<dynamic> _rpc(String name, Map<String, dynamic> params) async {
    checkAccount();
    final result = await client
        .rpc(name, params: params)
        .timeout(const Duration(seconds: 12));
    checkAccount();
    return result;
  }

  List<RequestRow> _rows(dynamic value) =>
      (value as List).map((r) => RequestRow.from(r as Map)).toList();
  Future<List<RequestRow>> targets(
    String subject,
    String year,
    String date,
  ) async => _rows(
    await _rpc('sb_note_request_targets', {
      'p_subject': subject,
      'p_year': year,
      'p_date': date,
    }),
  );
  Future<String> create(
    String classId,
    String subject,
    String year,
    String date,
  ) async => (await _rpc('sb_open_note_request', {
    'p_class': classId,
    'p_subject': subject,
    'p_year': year,
    'p_date': date,
  })) as String;
  Future<List<RequestRow>> list(bool mine, int offset, int limit) async =>
      _rows(
        await _rpc('sb_list_note_requests', {
          'p_mine': mine,
          'p_offset': offset,
          'p_limit': limit,
        }),
      );
  Future<RequestRow> read(String id) async => RequestRow.from(
    await _rpc('sb_read_note_request', {'p_request': id}) as Map,
  );
  Future<bool> close(String id) async =>
      (await _rpc('sb_close_note_request', {'p_request': id})) as bool;
}

String _classLabel(RequestRow row) =>
    [row['class_name'], row['year_name'], row['school_name']].join(' · ');
String _requestError(Object error) =>
    error is PostgrestException && (error.details == 'SB_MODERATED' || error.details == 'SB_TERMS_REQUIRED')
    ? communityActionError(error)
    : error is PostgrestException && error.code == '22023'
    ? 'Maximal 100 offene Anfragen. Bitte nicht mehr benötigte Anfragen schließen.'
    : 'Anfrage konnte nicht bestätigt werden. Bitte online aktualisieren und erneut prüfen.';

/// One online-only screen serves both creation and the class/own request list.
/// User switches and app suspension invalidate outstanding results.
class NoteRequestsScreen extends StatefulWidget {
  const NoteRequestsScreen({
    super.key,
    required this.requests,
    required this.verify,
    this.onChanged,
    this.subject,
    this.year,
    this.date,
    this.subjectName,
  });
  final NoteRequests requests;
  final Future<bool> Function() verify;
  final VoidCallback? onChanged;
  final String? subject, year, date, subjectName;
  bool get creating => subject != null;

  @override
  State<NoteRequestsScreen> createState() => _NoteRequestsScreenState();
}

class _NoteRequestsScreenState extends State<NoteRequestsScreen>
    with WidgetsBindingObserver {
  static const pageSize = 40;
  List<RequestRow> rows = [];
  int offset = 0, generation = 0;
  bool mine = false,
      loading = true,
      checking = false,
      busy = false,
      foreground = true,
      offline = false;
  String? message, selected;
  Timer? timer;
  StreamSubscription<AuthState>? auth;
  StreamSubscription<List<ConnectivityResult>>? connectivity;
  bool valid(int token) =>
      mounted &&
      foreground &&
      !offline &&
      generation == token &&
      widget.requests.client.auth.currentUser?.id == widget.requests.owner;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    auth = widget.requests.client.auth.onAuthStateChange.listen((_) {
      if (widget.requests.client.auth.currentUser?.id !=
          widget.requests.owner) {
        clear('Konto gewechselt.');
      }
    });
    connectivity = Connectivity().onConnectivityChanged.listen((r) {
      if (!mounted) return;
      final was = offline;
      offline = r.every((v) => v == ConnectivityResult.none);
      if (offline) {
        clear('Anfragen sind nur online verfügbar.');
      } else if (was && foreground) {
        unawaited(load());
      }
    }, onError: (Object _) {});
    if (!widget.creating) {
      timer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (!busy &&
            !checking &&
            foreground &&
            !offline &&
            mounted &&
            ModalRoute.of(context)?.isCurrent == true) {
          unawaited(load(silent: true));
        }
      });
    }
    unawaited(load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground) {
      clear(null);
    } else {
      unawaited(load());
    }
  }

  void clear(String? reason) {
    generation++;
    checking = false;
    if (!mounted) return;
    setState(() {
      rows = [];
      selected = null;
      loading = false;
      message = reason;
    });
  }

  @override
  void dispose() {
    generation++;
    timer?.cancel();
    auth?.cancel();
    connectivity?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> load({bool silent = false}) async {
    if (!mounted || !foreground || offline || busy || (silent && checking))
      return;
    final token = ++generation, page = offset;
    final own = mine;
    checking = true;
    if (!silent)
      setState(() {
        loading = true;
        rows = [];
        selected = null;
        message = null;
      });
    try {
      final result = widget.creating
          ? await widget.requests.targets(
              widget.subject!,
              widget.year!,
              widget.date!,
            )
          : await widget.requests.list(own, page, pageSize);
      if (!valid(token)) return;
      if (!widget.creating && result.isEmpty && page > 0) {
        setState(() => offset = page - pageSize);
        await load();
        return;
      }
      if (loading ||
          message != null ||
          jsonEncode(rows) != jsonEncode(result)) {
        setState(() {
          loading = false;
          rows = result;
          message = null;
          if (widget.creating) {
            final available = rows
                .where((r) => r['request_id'] == null)
                .toList();
            selected = available.length == 1
                ? available.single['class_id'] as String
                : null;
          }
        });
      }
    } catch (e) {
      if (valid(token))
        clear(
          widget.creating ? _requestError(e) : 'Anfragen derzeit nicht verfügbar. Bitte online erneut versuchen.',
        );
    } finally {
      if (generation == token) checking = false;
    }
  }

  void select(bool own) {
    if (busy || mine == own) return;
    setState(() {
      mine = own;
      offset = 0;
    });
    unawaited(load());
  }

  Future<void> send() async {
    final classId = selected;
    final token = generation;
    if (busy ||
        loading ||
        classId == null ||
        !valid(token) ||
        !rows.any((r) => r['class_id'] == classId && r['request_id'] == null))
      return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      if (!await ensureCommunityTerms(
        context, CommunitySafety(widget.requests.client, widget.requests.owner),
      ) || !valid(token)) return;
      await widget.requests.create(
        classId,
        widget.subject!,
        widget.year!,
        widget.date!,
      );
      if (valid(token)) {
        Navigator.pop(context, true);
        return;
      }
    } catch (e) {
      if (valid(token)) setState(() => message = _requestError(e));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        if (token != generation && foreground && !offline) unawaited(load());
      }
    }
  }

  Future<void> close(RequestRow row) async {
    if (busy || row['is_mine'] != true) return;
    setState(() => busy = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Anfrage schließen?'),
          content: const Text(
            'Die Anfrage verschwindet aus der Klassenliste. Bereits freigegebene und übernommene Mitschriften bleiben unverändert.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Abbrechen'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Schließen'),
            ),
          ],
        ),
      );
      if (!mounted || confirmed != true || !foreground || offline) return;
      await widget.requests.close(row['id'] as String);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(_requestError(e))));
    } finally {
      if (mounted) {
        setState(() => busy = false);
        await load();
      }
    }
  }

  Future<void> open(RequestRow row) async {
    if (busy || offline || !foreground) return;
    setState(() => busy = true);
    final token = generation;
    SchoolStore? store;
    try {
      if (!await widget.verify() || !valid(token)) return;
      final current = await widget.requests.read(row['id'] as String);
      if (!valid(token)) return;
      final local = SchoolStore(owner: widget.requests.owner);
      store = local;
      await local.open();
      if (!valid(token)) return;
      final date = current['note_date'] as String;
      if (current['is_mine'] == true) {
        await Navigator.push<void>(
          context,
          MaterialPageRoute<void>(
            builder: (_) => DailyScreen(
              client: widget.requests.client,
              store: local,
              verify: widget.verify,
              initialDay: DateTime.parse(date),
              onChanged: widget.onChanged,
            ),
          ),
        );
      } else {
        final subject = current['subject_id'] as String,
            year = current['year_id'] as String;
        final catalog = await loadNotebookTypes(
          widget.requests.client,
          widget.requests.owner,
        );
        final contextRow = {...current, 'name': current['subject_name']};
        final books = (await subjectBooks(
          local,
          catalog,
          contextRow,
          date,
        )).where((b) => b.pageCount > 0).toList();
        if (!valid(token)) return;
        if (books.isEmpty) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Du hast für dieses Fach und Datum noch keine eigene Mitschrift.',
              ),
            ),
          );
          return;
        }
        final booked = await chooseSubjectBook(
          context,
          books,
          title: 'Mitschrift zum Teilen auswählen',
        );
        if (booked == null || !valid(token)) return;
        final entry = await local.ensureDailyEntry(booked.bookId, date);
        if (!valid(token)) return;
        await Navigator.push<void>(
          context,
          MaterialPageRoute<void>(
            builder: (_) => PageScreen(
              client: widget.requests.client,
              store: local,
              entry: entry,
              verify: widget.verify,
              preferredShareClass: current['class_id'] as String,
              preferredShareYear: year,
              dailyShareSubject: subject,
              notebookLabel: booked.type.id == null ? null : booked.type.label,
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted && valid(token))
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Anfrage nicht mehr verfügbar oder Mitschrift konnte nicht geöffnet werden.',
            ),
          ),
        );
    } finally {
      try {
        await store?.close();
      } finally {
        if (mounted) {
          setState(() => busy = false);
          widget.onChanged?.call();
          await load();
        }
      }
    }
  }

  Future<void> moderate(RequestRow row, CommunityAction action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final result = await performCommunityAction(
        context, CommunitySafety(widget.requests.client, widget.requests.owner), action,
        kind: 'request', id: row['id'] as String,
        name: row['requester_name'] as String? ?? 'Klassenmitglied',
        revision: row['requested_at'] as String?,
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
        setState(() => busy = false);
        await load();
      }
    }
  }

  List<Widget> creation() => [
    Text(widget.subjectName!, style: Theme.of(context).textTheme.titleLarge),
    Text(pageDateLabel(widget.date!)),
    const SizedBox(height: 16),
    const Text(
      'Die Mitglieder der ausgewählten Klasse sehen deinen Namen, das Fach und das Datum. Sie entscheiden selbst, ob sie eine Mitschrift freigeben.',
    ),
    const SizedBox(height: 12),
    if (!loading && message == null && rows.isEmpty && foreground)
      const Text(
        'Für diesen Unterrichtstag ist keine passende aktive Klasse verfügbar.',
      ),
    for (final row in rows)
      Card(
        child: ListTile(
          enabled: !busy && row['request_id'] == null,
          selected: selected == row['class_id'],
          leading: Icon(
            row['request_id'] != null
                ? Icons.check_circle_outline
                : selected == row['class_id']
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
          ),
          title: Text(_classLabel(row)),
          subtitle: Text(
            row['request_id'] == null
                ? 'Anfrage an diese Klasse'
                : 'Bereits angefragt',
          ),
          onTap: busy || row['request_id'] != null
              ? null
              : () => setState(() => selected = row['class_id'] as String),
        ),
      ),
    if (rows.any((r) => r['request_id'] != null))
      const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text(
          'Offene Anfragen findest du bei Klassenfreigaben → Anfragen → Meine Anfragen.',
        ),
      ),
    const SizedBox(height: 12),
    FilledButton.icon(
      onPressed: loading || busy || selected == null || !valid(generation)
          ? null
          : send,
      icon: const Icon(Icons.send),
      label: const Text('Anfrage senden'),
    ),
  ];

  List<Widget> catalog() => [
    Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        ChoiceChip(
          label: const Text('Aus der Klasse'),
          selected: !mine,
          onSelected: busy ? null : (_) => select(false),
        ),
        ChoiceChip(
          label: const Text('Meine Anfragen'),
          selected: mine,
          onSelected: busy ? null : (_) => select(true),
        ),
      ],
    ),
    const SizedBox(height: 12),
    if (!loading && message == null && rows.isEmpty)
      Text(
        mine
            ? 'Du hast keine offenen Anfragen.'
            : 'In deinen Klassen gibt es keine offenen Anfragen.',
      ),
    for (final row in rows)
      Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              leading: CircleAvatar(
                backgroundColor: subjectColor(row),
                child: Icon(
                  symbols[row['symbol']] ?? Icons.book,
                  color: Colors.white,
                ),
              ),
              title: Text(
                '${row['subject_name']} · ${pageDateLabel(row['note_date'] as String)}',
              ),
              subtitle: Text(
                [if (!mine) row['requester_name'], _classLabel(row)].join('\n'),
              ),
              trailing: mine ? const Icon(Icons.chevron_right) : CommunityMenu(
                request: true,
                enabled: !busy && !loading,
                onSelected: (action) => moderate(row, action),
              ),
              onTap: busy || loading ? null : () => open(row),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: busy || loading ? null : () => open(row),
                    icon: Icon(mine ? Icons.today : Icons.menu_book),
                    label: Text(
                      mine ? 'Zum Tagesplan' : 'Eigene Mitschrift öffnen',
                    ),
                  ),
                  if (mine)
                    TextButton.icon(
                      onPressed: busy || loading ? null : () => close(row),
                      icon: const Icon(Icons.check),
                      label: const Text('Anfrage schließen'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    if (offset > 0 || rows.length == pageSize)
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            tooltip: 'Vorige Liste',
            icon: const Icon(Icons.chevron_left),
            onPressed: offset == 0 || busy || loading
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
            onPressed: rows.length < pageSize || busy || loading
                ? null
                : () {
                    setState(() => offset += pageSize);
                    unawaited(load());
                  },
          ),
        ],
      ),
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(
          widget.creating ? 'Mitschrift anfragen' : 'Mitschrift-Anfragen',
        ),
        actions: [
          IconButton(
            tooltip: 'Aktualisieren',
            onPressed: busy || loading ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (loading || busy) const LinearProgressIndicator(),
          if (widget.creating) ...creation() else ...catalog(),
          if (message != null) ...[
            Text(
              message!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            TextButton(
              onPressed: busy || offline ? null : () => load(),
              child: const Text('Erneut versuchen'),
            ),
          ],
        ],
      ),
    ),
  );
}
