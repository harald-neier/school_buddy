import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/store.dart';
import '../../core/diagnostics.dart';
import '../curriculum/curriculum.dart';
import 'screens.dart';
import 'daily_share_context.dart';
import 'daily_share_disclosure.dart';
import 'note_requests.dart';
import 'note_request_context.dart';
import 'sharing_screen.dart'
    show NoteSharing, SharedNoteViewer, DailyCopyTarget, showOwnShareManager;
import 'notebook_types.dart';
import 'notebook_context.dart';
import '../safety/community_safety.dart';

class DailyScreen extends StatefulWidget {
  const DailyScreen({
    super.key,
    required this.client,
    required this.store,
    required this.verify,
    this.missingOnly = false,
    this.onChanged,
    this.initialDay,
  });
  final DateTime? initialDay;
  final bool missingOnly;
  final VoidCallback? onChanged;
  final SupabaseClient client;
  final SchoolStore store;
  final Future<bool> Function() verify;
  @override
  State<DailyScreen> createState() => _DailyScreenState();
}

class _DailyScreenState extends State<DailyScreen> with WidgetsBindingObserver {
  StreamSubscription<String>? cloudSubscription;
  StreamSubscription<AuthState>? shareAuth;
  StreamSubscription<List<ConnectivityResult>>? shareConnectivity;
  Timer? shareTimer;
  final dayScroll = ScrollController();
  late final sharing = NoteSharing(widget.client, widget.store.owner!);
  DailyShareStatus? shareIndex;
  int shareRequest = 0;
  bool shareChecking = false, shareUnavailable = false, foreground = true;
  bool shareOffline = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cloudSubscription = widget.store.cloudUpdates.listen((_) {
      if (mounted)
        setState(() => data = missingOnly ? loadMissing() : load(day));
    });
    shareAuth = widget.client.auth.onAuthStateChange.listen((_) {
      if (mounted && widget.client.auth.currentUser?.id != sharing.owner) {
        clearShares(unavailable: true);
      }
    });
    shareConnectivity = Connectivity().onConnectivityChanged.listen((results) {
      if (!mounted) return;
      final wasOffline = shareOffline;
      shareOffline = results.every((r) => r == ConnectivityResult.none);
      if (shareOffline) {
        clearShares(unavailable: true);
      } else if (wasOffline && foreground) {
        unawaited(loadShares());
      }
    }, onError: (Object _) {});
    // A classmate can publish/revoke independently of our own data sync.
    // Recheck only while visible, and do not rebuild unchanged lists.
    shareTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (foreground && !opening && ModalRoute.of(context)?.isCurrent == true) {
        unawaited(loadShares(silent: true));
      }
    });
    unawaited(loadShares());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      unawaited(loadShares());
    } else {
      clearShares();
    }
  }

  @override
  void dispose() {
    shareRequest++;
    cloudSubscription?.cancel();
    shareAuth?.cancel();
    shareConnectivity?.cancel();
    shareTimer?.cancel();
    dayScroll.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void clearShares({bool unavailable = false}) {
    shareRequest++;
    shareChecking = false;
    if (!mounted) return;
    if (shareIndex != null || shareUnavailable != unavailable) {
      setState(() {
        shareIndex = null;
        shareUnavailable = unavailable;
      });
    }
  }

  Future<void> loadShares({bool silent = false}) async {
    if (!mounted || !foreground) return;
    if (shareOffline || widget.client.auth.currentUser?.id != sharing.owner) {
      clearShares(unavailable: true);
      return;
    }
    if (silent && shareChecking) return;
    final token = ++shareRequest;
    shareChecking = true;
    if (!silent && (shareIndex != null || shareUnavailable)) {
      setState(() {
        shareIndex = null;
        shareUnavailable = false;
      });
    }
    final anchor = missingOnly ? dayOnly(DateTime.now()) : day;
    final first = missingOnly
        ? DateTime(anchor.year, anchor.month, anchor.day - 366)
        : anchor;
    final last = missingOnly
        ? DateTime(anchor.year, anchor.month, anchor.day - 1)
        : anchor;
    bool valid() =>
        mounted &&
        foreground &&
        !shareOffline &&
        token == shareRequest &&
        widget.client.auth.currentUser?.id == sharing.owner;
    try {
      final rows = await sharing.dailyStatus(isoDay(first), isoDay(last));
      if (!valid()) return;
      final result = DailyShareStatus.fromJson(rows);
      if (shareIndex?.signature != result.signature || shareUnavailable) {
        setState(() {
          shareIndex = result;
          shareUnavailable = false;
        });
      }
    } catch (_) {
      if (valid()) clearShares(unavailable: true);
    } finally {
      if (token == shareRequest) shareChecking = false;
    }
  }

  List<DailyShare> sharesFor(Map row) {
    if (!foreground ||
        shareOffline ||
        widget.client.auth.currentUser?.id != sharing.owner)
      return [];
    return shareIndex?.forContext(
          '${row['date'] ?? isoDay(day)}',
          '${row['year_id']}',
          '${row['subject_id']}',
        ) ??
        [];
  }

  List<SubjectBook> booksFor(Map row) => row['books'] as List<SubjectBook>;

  bool ownBookShare(Map row, SubjectBook book) {
    if (!foreground ||
        shareOffline ||
        widget.client.auth.currentUser?.id != sharing.owner)
      return false;
    return shareIndex?.hasOwnShare(
          '${row['date'] ?? isoDay(day)}',
          book.bookId,
        ) ==
        true;
  }

  bool ownShareFor(Map row) => booksFor(row).any((b) => ownBookShare(row, b));

  Future<void> manageShares(Map row, {SubjectBook? only}) async {
    if (opening || shareOffline) return;
    final books = (only == null ? booksFor(row) : [only])
        .where((b) => ownBookShare(row, b))
        .toList();
    if (books.isEmpty) return;
    final date = '${row['date'] ?? isoDay(day)}';
    setState(() => opening = true);
    try {
      await showOwnShareManager(
        context,
        sharing,
        title: '${row['name']}',
        load: () async {
          final result = await Future.wait([
            for (final b in books)
              sharing.ownShares(book: b.bookId, date: date),
          ]);
          return result.expand((r) => r).toList();
        },
      );
      if (mounted) await loadShares();
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> moderateShare(DailyShare share, CommunityAction action) async {
    if (opening || shareOffline || widget.client.auth.currentUser?.id != sharing.owner) return;
    setState(() => opening = true);
    try {
      final current = await sharing.read(share.id);
      if (!mounted || current['is_mine'] != false) return;
      final result = await performCommunityAction(
        context, CommunitySafety(widget.client, sharing.owner), action,
        kind: 'share', id: share.id,
        name: current['author_name'] as String? ?? share.author,
        revision: current['shared_at'] as String?,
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
        setState(() => opening = false);
        await loadShares();
      }
    }
  }

  Future<void> openShare(Map row, DailyShare share) async {
    if (opening ||
        shareOffline ||
        widget.client.auth.currentUser?.id != sharing.owner)
      return;
    setState(() => opening = true);
    try {
      // The existing viewer reauthorizes the manifest and the exact image.
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => SharedNoteViewer(
            sharing: sharing,
            shareId: share.id,
            copyTarget: DailyCopyTarget(
              subjectId: share.key.$3,
              yearId: share.key.$2,
              date: share.key.$1,
              name: '${row['name']} · ${row['year_name']}',
              color: subjectColor(row).value,
              symbol: '${row['symbol'] ?? 'book'}',
              types: [
                for (final b in booksFor(row))
                  if (!b.type.archived) b.type,
              ],
              incomingType: share.typeId,
            ),
          ),
        ),
      );
      if (mounted) {
        refresh();
        widget.onChanged?.call();
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> requestNote(Map row, DateTime date) async {
    if (opening ||
        shareOffline ||
        cached ||
        !canRequestNote(row, date, DateTime.now()))
      return;
    setState(() => opening = true);
    try {
      final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute<bool>(
          builder: (_) => NoteRequestsScreen(
            requests: NoteRequests(widget.client, sharing.owner),
            verify: widget.verify,
            subject: row['subject_id'] as String,
            year: row['year_id'] as String,
            date: isoDay(date),
            subjectName: row['name'] as String,
          ),
        ),
      );
      if (mounted && result == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Mitschrift angefragt. Du findest sie unter Klassenfreigaben → Anfragen.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Widget shareStatus() {
    if (shareUnavailable) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(Icons.cloud_off, size: 18),
            SizedBox(width: 8),
            Expanded(child: Text('Klassenfreigaben derzeit nicht verfügbar.')),
          ],
        ),
      );
    }
    if (shareIndex == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 8),
        child: Text('Klassenfreigaben werden geladen …'),
      );
    }
    return const SizedBox.shrink();
  }

  late DateTime day = dayOnly(widget.initialDay ?? DateTime.now());
  late Future<List<Map>> data = missingOnly ? loadMissing() : load(day);
  String? holiday;
  bool cached = false, opening = false;
  bool get missingOnly => widget.missingOnly;
  int lookback = 0;
  String subject = '';
  bool filtersLoaded = false;
  Future<void> saveFilters() async {
    final prefs = await SharedPreferences.getInstance();
    final owner = widget.client.auth.currentUser!.id;
    await prefs.setInt('missing_period_$owner', lookback);
    await prefs.setString('missing_subject_$owner', subject);
  }

  Future<List<Map>> loadMissing() async {
    final owner = widget.client.auth.currentUser!.id;
    final prefs = await SharedPreferences.getInstance();
    if (!filtersLoaded) {
      lookback = prefs.getInt('missing_period_$owner') ?? 0;
      subject = prefs.getString('missing_subject_$owner') ?? '';
      filtersLoaded = true;
    }
    final today = dayOnly(DateTime.now());
    final key = 'missing_year_rows_${owner}_${isoDay(today)}';
    List rows;
    try {
      rows =
          await widget.client
                  .rpc(
                    'sb_my_missing_candidates',
                    params: {'end_day': isoDay(today)},
                  )
                  .timeout(const Duration(seconds: 15))
              as List;
      if (widget.client.auth.currentUser?.id != owner) return [];
      await prefs.setString(key, jsonEncode(rows));
      cached = false;
    } on PostgrestException {
      rethrow;
    } on AuthException {
      rethrow;
    } catch (_) {
      final saved = prefs.getString(key);
      if (saved == null) rethrow;
      rows = jsonDecode(saved) as List;
      cached = true;
    }
    final catalog = await loadNotebookTypes(widget.client, owner);
    final index = await SubjectDayIndex.load(widget.store, catalog);
    final result = <Map>[];
    for (final raw in rows) {
      if (!mounted || widget.client.auth.currentUser?.id != owner) return [];
      final row = Map.of(raw as Map);
      final date = '${row['date']}';
      final books = await index.booksFor(row, date);
      row['books'] = books;
      row['book_id'] = books.first.bookId;
      row['page_count'] = subjectPageCount(books);
      row['no_notes'] =
          row['page_count'] == 0 && index.noNotes(books.first.bookId, date);
      if (row['page_count'] == 0 && row['no_notes'] != true) result.add(row);
    }
    return result;
  }

  Future<void> populateBooks(
    Map row,
    NotebookTypeCatalog catalog,
    String date,
  ) async {
    // Preserve the implicit default notebook and its whole-subject skip flag.
    final defaultType = catalog.typesFor(row).first;
    await ensureSubjectBook(widget.store, row, defaultType);
    final books = await subjectBooks(widget.store, catalog, row, date);
    row['books'] = books;
    row['book_id'] = books.first.bookId;
    row['page_count'] = subjectPageCount(books);
    row['no_notes'] =
        row['page_count'] == 0 &&
        await widget.store.noNotes(books.first.bookId, date);
  }

  Future<Notebook> bookForCapture(Map row, SubjectBook book) =>
      ensureSubjectBook(widget.store, row, book.type, recreate: true);

  Future<void> mark(Map row, bool value) async {
    if (opening) return;
    setState(() => opening = true);
    try {
      if (!await widget.verify() || !mounted) return;
      final book = await bookForCapture(row, booksFor(row).first);
      if (value) {
        for (final b in booksFor(row)) {
          if (await widget.store.dailyPageCount(
                b.bookId,
                '${row['date'] ?? isoDay(day)}',
              ) >
              0) {
            throw StateError(
              'Es sind bereits Seiten in diesem Fach vorhanden.',
            );
          }
        }
      }
      await widget.store.setNoNotes(
        book.id,
        '${row['date'] ?? isoDay(day)}',
        value,
      );
      if (mounted) {
        refresh();
        widget.onChanged?.call();
      }
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('$e')));
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  Future<void> chooseExtra(List<Map> extras) async {
    if (opening) return;
    final available = extras
        .where((r) => (r['page_count'] as int) == 0)
        .toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Keine weiteren Fächer im gültigen Wochenplan verfügbar.',
          ),
        ),
      );
      return;
    }
    final selected = await showDialog<Map>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Zusätzliche Mitschrift'),
        children: [
          for (final row in available)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, row),
              child: ListTile(
                leading: Icon(
                  symbols[row['symbol']] ?? Icons.book,
                  color: subjectColor(row),
                ),
                title: Text('${row['name']}'),
                subtitle: Text('${row['year_name']}'),
              ),
            ),
        ],
      ),
    );
    if (selected != null && mounted) await open(selected);
  }

  void refresh() {
    setState(() {
      data = missingOnly ? loadMissing() : load(day);
    });
    unawaited(loadShares());
  }

  Future<List<Map>> load(DateTime date) async {
    final owner = widget.client.auth.currentUser!.id;
    final prefs = await SharedPreferences.getInstance();
    final key = 'daily_${owner}_${isoDay(date)}';
    List<Map> rows;
    try {
      final result = await widget.client
          .rpc('sb_my_daily_notes', params: {'target_day': isoDay(date)})
          .timeout(const Duration(seconds: 8));
      rows = (result as List).cast<Map>();
      if (!missingOnly) {
        final reason = await widget.client
            .rpc('sb_my_day_off', params: {'target_day': isoDay(date)})
            .timeout(const Duration(seconds: 8));
        if (widget.client.auth.currentUser?.id != owner)
          throw StateError('Account changed');
        await prefs.setString('holiday_$key', reason as String? ?? '');
      }
      if (widget.client.auth.currentUser?.id != owner)
        throw StateError('Account changed');
      await prefs.setString(key, jsonEncode(rows));
      cached = false;
    } on PostgrestException {
      rethrow;
    } on AuthException {
      rethrow;
    } catch (_) {
      final value = prefs.getString(key);
      if (value == null || widget.client.auth.currentUser?.id != owner) rethrow;
      rows = (jsonDecode(value) as List).cast<Map>();
      cached = true;
    }
    final catalog = await loadNotebookTypes(widget.client, owner);
    if (!missingOnly && date == day) holiday = prefs.getString('holiday_$key');
    for (final row in rows) {
      if (!mounted || widget.client.auth.currentUser?.id != owner) return [];
      await populateBooks(row, catalog, isoDay(date));
    }
    return rows;
  }

  void change(DateTime date) {
    if (dayScroll.hasClients) dayScroll.jumpTo(0);
    setState(() {
      day = dayOnly(date);
      holiday = null;
      data = load(day);
    });
    unawaited(loadShares());
  }

  List<SubjectBook> visibleBooks(Map row) => booksFor(row)
      .where((b) => !b.type.archived || b.pageCount > 0 || ownBookShare(row, b))
      .toList();

  Future<void> open(Map row, {SubjectBook? selectedBook}) async {
    if (opening) return;
    setState(() => opening = true);
    try {
      if (!await widget.verify() || !mounted) return;
      final selected =
          selectedBook ?? await chooseSubjectBook(context, visibleBooks(row));
      if (selected == null || !mounted) return;
      final book = await bookForCapture(row, selected);
      final entry = await widget.store.ensureDailyEntry(
        book.id,
        '${row['date'] ?? isoDay(day)}',
      );
      if (!mounted) return;
      await Navigator.push<void>(
        context,
        MaterialPageRoute<void>(
          builder: (_) => PageScreen(
            store: widget.store,
            entry: entry,
            verify: widget.verify,
            client: widget.client,
            preferredShareYear: row['year_id'] as String,
            dailyShareSubject: row['subject_id'] as String,
            notebookLabel: booksFor(row).length > 1
                ? selected.type.label
                : null,
          ),
        ),
      );
      if (mounted) {
        refresh();
        widget.onChanged?.call();
      }
    } catch (e, stack) {
      await Diagnostics.record(
        widget.store.owner,
        'Tagesmitschrift öffnen',
        e,
        stack,
      );
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Mitschrift konnte nicht geöffnet werden: $e'),
          ),
        );
    } finally {
      if (mounted) setState(() => opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(missingOnly ? 'Fehlende Mitschriften' : 'Tagesübersicht'),
      actions: [
        IconButton(
          tooltip: 'Aktualisieren',
          onPressed: opening ? null : refresh,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<Map>>(
      future: data,
      builder: (context, snapshot) {
        final rows = snapshot.data ?? [];
        final subjects = <String, String>{
          for (final row in rows) '${row['subject_id']}': '${row['name']}',
        };
        final filtered = missingOnly
            ? rows
                  .where(
                    (r) =>
                        (subject.isEmpty ||
                            !subjects.containsKey(subject) ||
                            r['subject_id'] == subject) &&
                        (lookback == 0 ||
                            !DateTime.parse('${r['date']}').isBefore(
                              DateTime(day.year, day.month, day.day - lookback),
                            )),
                  )
                  .toList()
            : <Map>[];
        final expected = rows.where((r) => r['expected'] == true).toList();
        bool scheduled(Map r) =>
            r['scheduled'] == true || r['expected'] == true;
        bool completed(Map r) =>
            (r['page_count'] as int) > 0 ||
            (r['expected'] == true && r['no_notes'] == true);
        final pending = expected.where((r) => !completed(r)).toList();
        final optional = rows
            .where(
              (r) => scheduled(r) && r['expected'] != true && !completed(r),
            )
            .toList();
        final finished = rows
            .where((r) => scheduled(r) && completed(r))
            .toList();
        final extras = rows.where((r) => !scheduled(r)).toList();
        final done = expected.where((r) => (r['page_count'] as int) > 0).length;
        final skipped = expected.where((r) => r['no_notes'] == true).length;
        return Column(
          children: [
            if (!missingOnly) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: opening
                          ? null
                          : () => change(
                              DateTime(day.year, day.month, day.day - 1),
                            ),
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            '${weekdayName(day)}, ${displayDay(day)}',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.titleLarge
                                ?.copyWith(
                                  color:
                                      day.weekday >= DateTime.saturday ||
                                          (holiday?.isNotEmpty ?? false)
                                      ? Colors.red
                                      : null,
                                ),
                          ),
                          Text('Kalenderwoche ${isoWeek(day)}'),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: opening
                          ? null
                          : () => change(
                              DateTime(day.year, day.month, day.day + 1),
                            ),
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: opening ? null : () => change(DateTime.now()),
                child: const Text('Heute'),
              ),
              const Divider(height: 1),
            ],
            Expanded(
              child: ListView(
                controller: missingOnly ? null : dayScroll,
                padding: const EdgeInsets.all(16),
                children: [
                  if (missingOnly) ...[
                    const Text(
                      'Offene Mitschriften der vergangenen Unterrichtstage',
                    ),
                    DropdownButton<int>(
                      value: lookback,
                      items: [
                        const DropdownMenuItem(
                          value: 0,
                          child: Text('Gesamtes Schuljahr'),
                        ),
                        for (final n in [7, 14, 30])
                          DropdownMenuItem(
                            value: n,
                            child: Text('Letzte $n Tage'),
                          ),
                      ],
                      onChanged: opening
                          ? null
                          : (v) {
                              if (v != null) {
                                setState(() => lookback = v);
                                saveFilters();
                              }
                            },
                    ),
                    DropdownButton<String>(
                      isExpanded: true,
                      value: subjects.containsKey(subject) ? subject : '',
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Alle Fächer'),
                        ),
                        for (final e in subjects.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: opening
                          ? null
                          : (v) {
                              setState(() => subject = v ?? '');
                              saveFilters();
                            },
                    ),
                  ],
                  if (snapshot.connectionState != ConnectionState.done)
                    const Center(child: CircularProgressIndicator())
                  else if (snapshot.hasError)
                    Column(
                      children: [
                        const Text('Tagesplan konnte nicht geladen werden.'),
                        TextButton(
                          onPressed: refresh,
                          child: const Text('Erneut versuchen'),
                        ),
                      ],
                    )
                  else if (missingOnly) ...[
                    if (cached)
                      const Text('Offline – zuletzt gespeicherte Übersicht'),
                    shareStatus(),
                    Text('${filtered.length} fehlende Mitschriften'),
                    if (filtered.isEmpty)
                      const Text(
                        'Keine offenen Mitschriften im gewählten Zeitraum.',
                      ),
                    for (final row in filtered) tile(row),
                  ] else ...[
                    if (cached)
                      const Text('Offline – zuletzt gespeicherter Tagesplan'),
                    shareStatus(),
                    Text(
                      '${done + skipped} von ${expected.length} erledigt · $done erfasst · $skipped ohne Mitschrift',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: expected.isEmpty
                          ? 0
                          : (done + skipped) / expected.length,
                    ),
                    const SizedBox(height: 16),
                    if (day.weekday >= DateTime.saturday ||
                        (holiday?.isNotEmpty ?? false))
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Column(
                          children: [
                            Icon(
                              day.weekday >= DateTime.saturday
                                  ? Icons.weekend
                                  : Icons.event_busy,
                              color: Colors.red,
                              size: 40,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              day.weekday >= DateTime.saturday
                                  ? 'Wochenende'
                                  : holiday!,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.headlineSmall
                                  ?.copyWith(color: Colors.red),
                            ),
                            if (day.weekday >= DateTime.saturday &&
                                (holiday?.isNotEmpty ?? false))
                              Text(holiday!, textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                    if (expected.isEmpty)
                      const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.assignment_outlined, size: 18),
                          SizedBox(width: 8),
                          Flexible(child: Text('Keine Mitschrift erwartet')),
                        ],
                      ),
                    if (pending.isNotEmpty)
                      ...section('Offene Mitschriften', pending),
                    if (optional.isNotEmpty)
                      ...section('Optionale Mitschriften', optional),
                    if (finished.isNotEmpty)
                      ...section('Erledigte Mitschriften', finished),
                    ...section(
                      'Zusätzliche Mitschriften',
                      extras
                          .where(
                            (r) =>
                                (r['page_count'] as int) > 0 ||
                                sharesFor(r).isNotEmpty ||
                                ownShareFor(r),
                          )
                          .toList(),
                    ),
                    OutlinedButton.icon(
                      onPressed: opening ? null : () => chooseExtra(extras),
                      icon: const Icon(Icons.add),
                      label: const Text('Zusätzliche Mitschrift hinzufügen'),
                    ),
                    if (extras.isEmpty)
                      const Text(
                        'Keine weiteren Fächer im Wochenplan verfügbar.',
                      ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    ),
  );
  List<Widget> section(String title, List<Map> rows) => [
    const SizedBox(height: 16),
    Text(
      '$title (${rows.length})',
      style: Theme.of(context).textTheme.titleMedium,
    ),
    const SizedBox(height: 6),
    for (final row in rows) tile(row),
  ];
  Widget tile(Map row) {
    final count = row['page_count'] as int;
    final skipped = row['expected'] == true && row['no_notes'] == true;
    final date = DateTime.parse('${row['date'] ?? isoDay(day)}');
    final shared = sharesFor(row);
    final localBooks = visibleBooks(row);
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            enabled: !opening,
            leading: CircleAvatar(
              backgroundColor: subjectColor(row),
              child: Icon(
                symbols[row['symbol']] ?? Icons.book,
                color: Colors.white,
              ),
            ),
            title: Text('${row['name']}'),
            subtitle: Text(
              '${missingOnly ? '${weekdayName(date)}, ${displayDay(date)} · ' : ''}${row['year_name']} · ${count > 0
                  ? '$count Seiten'
                  : skipped
                  ? 'Keine Mitschrift'
                  : row['expected'] == true
                  ? 'Noch offen'
                  : row['scheduled'] == true
                  ? 'Mitschrift optional'
                  : 'Zusätzliche Mitschrift'}',
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ownShareFor(row))
                  IconButton(
                    tooltip: 'Eigene Freigaben verwalten / widerrufen',
                    icon: Icon(
                      Icons.share,
                      size: 20,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    onPressed: opening ? null : () => manageShares(row),
                  ),
                Icon(
                  count > 0
                      ? Icons.check_circle_outline
                      : skipped
                      ? Icons.remove_circle_outline
                      : Icons.camera_alt_outlined,
                ),
                if (count == 0 &&
                    row['expected'] == true &&
                    !date.isAfter(dayOnly(DateTime.now())))
                  PopupMenuButton<bool>(
                    enabled: !opening,
                    onSelected: (v) => mark(row, v),
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: !skipped,
                        child: Text(
                          skipped ? 'Wieder öffnen' : 'Keine Mitschrift',
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            onTap: () => open(row),
          ),
          if (localBooks.length > 1) ...[
            const Divider(height: 1),
            ExpansionTile(
              key: PageStorageKey(
                'own-books/${isoDay(date)}/${row['year_id']}/${row['subject_id']}',
              ),
              dense: true,
              enabled: !opening,
              leading: const Icon(Icons.menu_book, size: 20),
              title: Text('${localBooks.length} eigene Hefte'),
              shape: const Border(),
              collapsedShape: const Border(),
              children: [
                for (final b in localBooks)
                  ListTile(
                    dense: true,
                    leading: Icon(
                      symbols[b.type.symbol] ?? Icons.book,
                      color: Color(b.type.color),
                    ),
                    title: Text(b.type.label),
                    subtitle: Text(
                      '${b.pageCount} Seiten${b.type.archived ? ' · Archiviert' : ''}',
                    ),
                    trailing: ownBookShare(row, b)
                        ? IconButton(
                            icon: const Icon(Icons.link_off),
                            tooltip: 'Freigaben widerrufen',
                            onPressed: opening
                                ? null
                                : () => manageShares(row, only: b),
                          )
                        : const Icon(Icons.chevron_right),
                    onTap: opening ? null : () => open(row, selectedBook: b),
                  ),
              ],
            ),
          ],
          if (canRequestNote(row, date, DateTime.now()) &&
              !cached &&
              !shareOffline)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: opening ? null : () => requestNote(row, date),
                icon: const Icon(Icons.send, size: 18),
                label: const Text('Mitschrift anfragen'),
              ),
            ),
          if (shared.isNotEmpty) ...[
            const Divider(height: 1),
            DailyShareDisclosure(
              contextKey: shared.first.key,
              showTypes:
                  booksFor(row).length > 1 ||
                  shared.any((s) => s.typeId != null),
              shares: shared,
              onOpen: opening ? null : (share) => openShare(row, share),
              onModerate: opening ? null : moderateShare,
            ),
          ],
        ],
      ),
    );
  }
}
