import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'sharing_screen.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:image_picker/image_picker.dart';
import 'package:flutter/services.dart';

import 'dart:typed_data';

import '../../core/store.dart';
import 'page_editor.dart';
import '../../core/diagnostics.dart';
import '../curriculum/curriculum.dart' show symbols;


const colors = [
  0xff315c9b,
  0xffa44242,
  0xff37805b,
  0xff8055a5,
  0xffbd762d,
  0xff287e86,
];
Future<bool> confirm(BuildContext context, String text) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Löschen?'),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Abbrechen'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Löschen'),
          ),
        ],
      ),
    ) ??
    false;
void error(BuildContext context, Object e) =>
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Fehler: $e')));

IconData subjectIcon(String name) {
  final n = name.toLowerCase();
  if (n.contains('mathe')) return Icons.calculate_outlined;
  if (n.contains('englisch') || n.contains('italienisch') || n.contains('französisch')) return Icons.translate;
  if (n.contains('bio')) return Icons.eco_outlined;
  if (n.contains('physik') || n.contains('chemie')) return Icons.science_outlined;
  if (n.contains('geo')) return Icons.public;
  if (n.contains('geschichte')) return Icons.history_edu;
  return Icons.menu_book_rounded;
}

class EmptyNotes extends StatelessWidget {
  const EmptyNotes({super.key, required this.icon, required this.title, required this.detail});
  final IconData icon;
  final String title, detail;
  @override
  Widget build(BuildContext context) => Center(child: Padding(
    padding: const EdgeInsets.all(28),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      CircleAvatar(radius: 42, backgroundColor: Theme.of(context).colorScheme.primaryContainer, child: Icon(icon, size: 40)),
      const SizedBox(height: 20), Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
      const SizedBox(height: 8), Text(detail, textAlign: TextAlign.center),
    ]),
  ));
}

class NotebookScreen extends StatefulWidget {
  final Future<bool> Function()? verify;
  const NotebookScreen({super.key, this.verify, this.client, required this.store});
  final SupabaseClient? client;
  final SchoolStore store;
  @override
  State<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends State<NotebookScreen> {
  StreamSubscription<String>? cloudSubscription;
  @override void initState() { super.initState(); cloudSubscription = widget.store.cloudUpdates.listen((_) { if (mounted) setState(() => data = widget.store.notebooks()); }); }
  @override void dispose() { cloudSubscription?.cancel(); super.dispose(); }

  late Future<List<Notebook>> data = widget.store.notebooks();
  void refresh() => setState(() => data = widget.store.notebooks());
  Future<void> edit([Notebook? n]) async {
    final result = await showDialog<(String, int)>(
      context: context,
      builder: (c) => NotebookDialog(notebook: n),
    );
    if (result == null || !mounted) return;
    try {
      await widget.store.saveNotebook(n?.id, result.$1, result.$2);
      if (mounted) refresh();
    } catch (e) {
      if (mounted) error(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Schulhefte'), automaticallyImplyLeading: false),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => edit(),
      icon: const Icon(Icons.add),
      label: const Text('Neues Heft'),
    ),
    body: FutureBuilder<List<Notebook>>(
      future: data,
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        final items = s.data!;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.all(20),
              child: Text(
                'Meine Schulhefte',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.bold),
              ),
            ),
            if (items.isEmpty)
              const Expanded(
                child: EmptyNotes(icon: Icons.auto_stories, title: 'Platz für deine Ideen!', detail: 'Lege mit „Neues Heft“ dein erstes Schulheft an.'),
              )
            else
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 90),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 250,
                    mainAxisExtent: 210,
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                  ),
                  itemCount: items.length,
                  itemBuilder: (c, i) {
                    final n = items[i];
                    return Card(
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () async { if (widget.verify != null && !await widget.verify!()) return; if (!mounted) return; await Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                EntryScreen(store: widget.store, notebook: n, verify: widget.verify, client: widget.client),
                          ),
                        ); if (mounted) refresh(); },
                        child: Container(
                          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(n.color), Color.lerp(Color(n.color), Colors.black, .25)!])),
                          child: Column(
                          children: [
                            Align(
                              alignment: Alignment.topRight,
                              child: PopupMenuButton<String>(
                                iconColor: Colors.white,
                                onSelected: (v) async {
                                  if (v == 'edit') {
                                    await edit(n);
                                  } else if (await confirm(
                                        context,
                                        'Das gesamte Heft mit allen Seiten löschen?',
                                      ) &&
                                      context.mounted) {
                                    try {
                                      await widget.store.deleteNotebook(n.id);
                                      if (mounted) refresh();
                                    } catch (e) {
                                      if (mounted) error(this.context, e);
                                    }
                                  }
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: 'edit',
                                    child: Text('Bearbeiten'),
                                  ),
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text('Löschen'),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              (n.symbol == null ? subjectIcon(n.name) : symbols[n.symbol] ?? Icons.book),
                              size: 48,
                              color: Colors.white,
                            ),
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                n.name,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold, color: Colors.white, fontSize: 17,
                                ),
                              ),
                            ),
                            const Spacer(),
                            FutureBuilder<List<NoteEntry>>(future: widget.store.entries(n.id), builder: (context, snapshot) => Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(snapshot.hasData ? '${snapshot.data!.length} Mitschriften' : 'Schulheft', style: const TextStyle(color: Colors.white)))),
                          ],
                        )),
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    ),
  );
}

class NotebookDialog extends StatefulWidget {
  const NotebookDialog({super.key, this.notebook});
  final Notebook? notebook;
  @override
  State<NotebookDialog> createState() => _NotebookDialogState();
}

class _NotebookDialogState extends State<NotebookDialog> {
  late final controller = TextEditingController(text: widget.notebook?.name);
  late int color = widget.notebook?.color ?? colors.first;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Schulheft'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Fach / Heftname'),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            for (final v in colors)
              ChoiceChip(
                label: Icon(Icons.book, color: Color(v)),
                selected: color == v,
                onSelected: (_) => setState(() => color = v),
              ),
          ],
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Abbrechen'),
      ),
      FilledButton(
        onPressed: () {
          if (controller.text.trim().isNotEmpty) {
            Navigator.pop(context, (controller.text.trim(), color));
          }
        },
        child: const Text('Speichern'),
      ),
    ],
  );
}

class EntryScreen extends StatefulWidget {
  final Future<bool> Function()? verify;
  const EntryScreen({super.key, this.verify, this.client, required this.store, required this.notebook});
  final SupabaseClient? client;
  final SchoolStore store;
  final Notebook notebook;
  @override
  State<EntryScreen> createState() => _EntryScreenState();
}

class _EntryScreenState extends State<EntryScreen> {
  StreamSubscription<String>? cloudSubscription;
  @override void initState() { super.initState(); cloudSubscription = widget.store.cloudUpdates.listen((_) { if (mounted) setState(() => data = widget.store.entries(widget.notebook.id)); }); }
  @override void dispose() { cloudSubscription?.cancel(); super.dispose(); }

  late Future<List<NoteEntry>> data = widget.store.entries(widget.notebook.id);
  void refresh() =>
      setState(() => data = widget.store.entries(widget.notebook.id));
  Future<void> edit([NoteEntry? e]) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => EntryDialog(entry: e),
    );
    if (result == null || !mounted) return;
    try {
      await widget.store.saveEntry(
        widget.notebook.id,
        e?.id,
        result.$1,
        result.$2,
      );
      if (mounted) refresh();
    } catch (e) {
      if (mounted) error(context, e);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.notebook.name)),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: () => edit(),
      icon: const Icon(Icons.add),
      label: const Text('Mitschrift'),
    ),
    body: FutureBuilder<List<NoteEntry>>(
      future: data,
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('${s.error}'));
        if (!s.hasData) return const Center(child: CircularProgressIndicator());
        if (s.data!.isEmpty) {
          return const EmptyNotes(icon: Icons.edit_note, title: 'Dein Heft ist bereit!', detail: 'Erstelle deine erste Mitschrift mit dem Plus-Button.');
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 90),
          children: [
            Container(padding: const EdgeInsets.all(20), decoration: BoxDecoration(color: Color(widget.notebook.color), borderRadius: BorderRadius.circular(20)), child: Row(children: [Icon((widget.notebook.symbol == null ? subjectIcon(widget.notebook.name) : symbols[widget.notebook.symbol] ?? Icons.book), color: Colors.white, size: 36), const SizedBox(width: 16), Expanded(child: Text('${s.data!.length} Mitschriften', style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)))])),
            const SizedBox(height: 12),
            for (final e in s.data!)
              Card(child: ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: CircleAvatar(backgroundColor: Color(widget.notebook.color), child: const Icon(Icons.description_outlined, color: Colors.white)),
                title: Text(e.title),
                subtitle: Text(e.date),
                onTap: () async { if (widget.verify != null && !await widget.verify!()) return; if (!mounted) return; await Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PageScreen(store: widget.store, entry: e, verify: widget.verify, client: widget.client),
                  ),
                ); },
                trailing: PopupMenuButton<String>(
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Bearbeiten')),
                    PopupMenuItem(value: 'delete', child: Text('Löschen')),
                  ],
                  onSelected: (v) async {
                    if (v == 'edit') {
                      await edit(e);
                    } else if (await confirm(
                          context,
                          'Mitschrift und alle Seiten löschen?',
                        ) &&
                        context.mounted) {
                      try {
                        await widget.store.deleteEntry(e.id);
                        if (mounted) refresh();
                      } catch (e) {
                        if (mounted) error(this.context, e);
                      }
                    }
                  },
                ),
              )),
          ],
        );
      },
    ),
  );
}

class EntryDialog extends StatefulWidget {
  const EntryDialog({super.key, this.entry});
  final NoteEntry? entry;
  @override
  State<EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<EntryDialog> {
  late final controller = TextEditingController(text: widget.entry?.title);
  late DateTime date =
      DateTime.tryParse(widget.entry?.date ?? '') ?? DateTime.now();
  String get day => date.toIso8601String().substring(0, 10);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Mitschrift'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Thema'),
        ),
        TextButton.icon(
          onPressed: () async {
            final d = await showDatePicker(
              context: context,
              initialDate: date,
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (d != null && mounted) setState(() => date = d);
          },
          icon: const Icon(Icons.calendar_today),
          label: Text(day),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Abbrechen'),
      ),
      FilledButton(
        onPressed: () {
          if (controller.text.trim().isNotEmpty) {
            Navigator.pop(context, (controller.text.trim(), day));
          }
        },
        child: const Text('Speichern'),
      ),
    ],
  );
}

class PageScreen extends StatefulWidget {
  final Future<bool> Function()? verify;
  const PageScreen({super.key, this.verify, this.client, required this.store, required this.entry, this.preferredShareClass, this.preferredShareYear, this.dailyShareSubject, this.notebookLabel});
  final String? preferredShareClass, preferredShareYear, dailyShareSubject, notebookLabel;
  final SupabaseClient? client;
  final SchoolStore store;
  final NoteEntry entry;
  @override
  State<PageScreen> createState() => _PageScreenState();
}

class _PageScreenState extends State<PageScreen> {
  StreamSubscription<String>? cloudSubscription;
  Timer? ownShareTimer;
  bool hasOwnShares = false;
  int ownShareRevision = 0;
  @override void initState() {
    super.initState();
    cloudSubscription = widget.store.cloudUpdates.listen((_) {
      if (mounted) {
        setState(() => data = widget.store.pages(widget.entry.id));
        unawaited(refreshOwnShareStatus());
      }
    });
    if (widget.client != null && widget.store.owner != null) {
      unawaited(refreshOwnShareStatus());
      ownShareTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        if (mounted && !busy && ModalRoute.of(context)?.isCurrent == true) {
          unawaited(refreshOwnShareStatus());
        }
      });
    }
  }
  @override void dispose() { ownShareRevision++; ownShareTimer?.cancel(); cloudSubscription?.cancel(); super.dispose(); }

  Future<List<ShareRow>> loadOwnShares() async {
    if (widget.client == null || widget.store.owner == null) return [];
    final alias = await widget.store.cloudEntryId(widget.entry.id);
    if (alias == null) return [];
    return NoteSharing(widget.client!, widget.store.owner!).ownShares(entry: alias);
  }

  Future<void> refreshOwnShareStatus() async {
    final token = ++ownShareRevision;
    var active = false;
    try {
      active = (await loadOwnShares()).isNotEmpty;
    } catch (_) { /* Online-only status. Do not retain an unverified flag. */ }
    if (mounted && token == ownShareRevision && hasOwnShares != active) {
      setState(() => hasOwnShares = active);
    }
  }

  Future<void> manageOwnShares() async {
    if (busy || widget.client == null || widget.store.owner == null) return;
    setState(() => busy = true);
    try {
      final sharing = NoteSharing(widget.client!, widget.store.owner!);
      await showOwnShareManager(context, sharing, title: widget.notebookLabel ?? widget.entry.title,
        load: loadOwnShares);
    } finally {
      if (mounted) { setState(() => busy = false); unawaited(refreshOwnShareStatus()); }
    }
  }

  late Future<List<NotePage>> data = widget.store.pages(widget.entry.id);
  bool busy = false;
  void refresh() => setState(() => data = widget.store.pages(widget.entry.id));
  Future<void> share() async {
    if (busy || widget.client == null || widget.store.owner == null) return;
    setState(() => busy = true);
    try {
      if (widget.verify != null && !await widget.verify!()) return;
      if (!mounted || widget.client!.auth.currentUser?.id != widget.store.owner) return;
      await Navigator.push<void>(context, MaterialPageRoute<void>(builder: (_) =>
          ShareNoteScreen(client: widget.client!, store: widget.store, entry: widget.entry, preferredClass: widget.preferredShareClass, preferredYear: widget.preferredShareYear, dailySubject: widget.dailyShareSubject)));
    } finally {
      if (mounted) { setState(() => busy = false); unawaited(refreshOwnShareStatus()); }
    }
  }

  Future<void> scan() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (widget.verify != null && !await widget.verify!()) return;
      if (!mounted) return;
      final pages = await const MethodChannel('at.schoolbuddy/document_scanner')
          .invokeListMethod<Uint8List>('scan');
      if (!mounted || pages == null || pages.isEmpty) return;
      if (pages.any((bytes) => bytes.isEmpty || bytes.length > 20 * 1024 * 1024)) {
        throw StateError('Ungültige Seitengröße');
      }
      final count = await Navigator.push<int>(context,
        MaterialPageRoute(builder: (_) => _ScanPreview(
          images: pages, date: widget.entry.date,
          onSave: (drafts) async {
            if (widget.verify != null && !await widget.verify!()) {
              throw StateError('Keine Berechtigung zum Speichern.');
            }
            if (!mounted) throw StateError('Mitschrift nicht mehr geöffnet.');
            await widget.store.saveEditedScan(widget.entry.id, widget.entry.date, drafts);
          },
        )));
      if (mounted && count != null) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$count Scan-Seiten gespeichert.')));
    } catch (e, stack) {
      await Diagnostics.record(widget.store.owner, 'documentScan', e, stack);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e is PlatformException
          ? 'Scanner nicht verfügbar. Beim ersten Start kann Internet erforderlich sein. Bitte erneut versuchen oder Foto verwenden.'
          : 'Scan konnte nicht gespeichert werden. Bitte erneut versuchen.')));
    } finally {
      if (mounted) setState(() { busy = false; data = widget.store.pages(widget.entry.id); });
    }
  }

  Future<void> editPage(NotePage page) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (widget.verify != null && !await widget.verify!()) return;
      if (!mounted) return;
      final parts = await Navigator.push<List<PageDraft>>(context,
          MaterialPageRoute(builder: (_) => PageEditor(bytes: page.bytes, date: widget.entry.date)));
      if (parts == null || !mounted) return;
      if (parts.length == 1 && identical(parts.first.bytes, page.bytes) &&
          parts.first.date == widget.entry.date) return;
      if (widget.verify != null && !await widget.verify!()) return;
      if (!mounted) return;
      await widget.store.replacePage(widget.entry.id, widget.entry.date, page.id, parts);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${parts.length} bearbeitete Seite(n) gespeichert. Original lokal gesichert.')));
    } catch (e, stack) {
      await Diagnostics.record(widget.store.owner, 'pageEdit', e, stack);
      if (mounted) error(context, e);
    } finally {
      if (mounted) setState(() { busy = false; data = widget.store.pages(widget.entry.id); });
    }
  }

  Future<void> undoPage(NotePage page) async {
    final confirmed = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Original wiederherstellen?'),
      content: const Text('Alle Teile dieser Bearbeitung werden entfernt, auch wenn sie an verschiedenen Tagen liegen. Das Original wird wieder in der ursprünglichen Mitschrift abgelegt.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Abbrechen')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Wiederherstellen')),
      ],
    ));
    if (confirmed != true || !mounted || busy) return;
    setState(() => busy = true);
    try {
      if (widget.verify != null && !await widget.verify!()) return;
      if (!mounted) return;
      await widget.store.undoPageEdit(page.id);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Original wiederhergestellt.')));
    } catch (e, stack) {
      await Diagnostics.record(widget.store.owner, 'undoPageEdit', e, stack);
      if (mounted) error(context, e);
    } finally {
      if (mounted) setState(() { busy = false; data = widget.store.pages(widget.entry.id); });
    }
  }

  Future<void> add(bool camera) async {
    setState(() => busy = true);
    try {
      final picker = ImagePicker();
      final List<XFile> files;
      if (camera) {
        final photo = await picker.pickImage(
          source: ImageSource.camera,
          maxWidth: 2500,
          maxHeight: 2500,
          imageQuality: 85,
        );
        files = photo == null ? [] : [photo];
      } else {
        files = await picker.pickMultiImage(
          maxWidth: 2500,
          maxHeight: 2500,
          imageQuality: 85,
        );
      }
      for (final f in files) {
        final bytes = await f.readAsBytes();
        if (bytes.length > 20 * 1024 * 1024) {
          throw Exception('Datei zu groß (max. 20 MB)');
        }
        await widget.store.addPage(widget.entry.id, bytes);
      }
    } catch (e) {
      if (mounted) error(context, e);
    } finally {
      if (mounted) {
        setState(() => busy = false);
        refresh();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text('${widget.notebookLabel ?? widget.entry.title} · ${pageDateLabel(widget.entry.date)}'), actions: [
      if (widget.client != null && widget.store.owner != null) ...[
        if (hasOwnShares)
          IconButton(tooltip: 'Freigaben widerrufen', icon: const Icon(Icons.link_off),
            color: Theme.of(context).colorScheme.primary, onPressed: busy ? null : manageOwnShares),
        IconButton(tooltip: 'Mitschrift freigeben', icon: const Icon(Icons.share), onPressed: busy ? null : share),
      ],
    ]),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Wrap(
          alignment: WrapAlignment.center,
          spacing: 12,
          runSpacing: 8,
          children: [
            if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
              FilledButton.icon(
                onPressed: busy ? null : scan,
                icon: const Icon(Icons.document_scanner),
                label: const Text('Scannen'),
              ),
            if (!kIsWeb &&
                (defaultTargetPlatform == TargetPlatform.android ||
                    defaultTargetPlatform == TargetPlatform.iOS))
              FilledButton.icon(
                onPressed: busy ? null : () => add(true),
                icon: const Icon(Icons.camera_alt),
                label: const Text('Foto'),
              ),
            OutlinedButton.icon(
              onPressed: busy ? null : () => add(false),
              icon: const Icon(Icons.photo_library),
              label: const Text('Bilder importieren'),
            ),
          ],
        ),
      ),
    ),
    body: FutureBuilder<List<NotePage>>(
      future: data,
      builder: (c, s) {
        if (s.hasError) return Center(child: Text('${s.error}'));
        if (!s.hasData || busy) {
          return const Center(child: CircularProgressIndicator());
        }
        final pages = s.data!;
        if (pages.isEmpty) {
          return const EmptyNotes(icon: Icons.document_scanner_outlined, title: 'Deine erste Seite', detail: 'Fotografiere oder importiere deine Mitschrift.');
        }
        Future<void> move(int from, int to) async {
          final reordered = [...pages];
          reordered.insert(to, reordered.removeAt(from));
          try { await widget.store.reorder(reordered); if (mounted) refresh(); }
          catch (e) { if (mounted) error(context, e); }
        }
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 300, mainAxisExtent: 280, crossAxisSpacing: 12, mainAxisSpacing: 12),
          itemCount: pages.length,
          itemBuilder: (c, i) {
            final p = pages[i];
            return Card(clipBehavior: Clip.antiAlias, child: Column(children: [
              Expanded(child: InkWell(onTap: () async { if (widget.verify != null && !await widget.verify!()) return; if (!mounted) return; await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => Reader(pages: pages, start: i))); }, child: SizedBox.expand(child: Image.memory(p.bytes, fit: BoxFit.contain, cacheWidth: 700)))),
              Text('Seite ${i + 1}'),
              if (p.origin != null) Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.content_copy, size: 14), const SizedBox(width: 4),
                  Flexible(child: Text('Von ${p.origin!.author}', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall)),
                ]),
              ),
              Wrap(alignment: WrapAlignment.center, children: [
                IconButton(tooltip: 'Nach vorne', onPressed: i == 0 ? null : () => move(i, i - 1), icon: const Icon(Icons.arrow_back)),
                IconButton(tooltip: 'Nach hinten', onPressed: i == pages.length - 1 ? null : () => move(i, i + 1), icon: const Icon(Icons.arrow_forward)),
                PopupMenuButton<String>(
                  tooltip: 'Seite bearbeiten',
                  icon: const Icon(Icons.edit_outlined),
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'edit', child: Text('Teilen, zuschneiden, drehen')),
                    if (p.hasLocalOriginal) const PopupMenuItem(value: 'undo', child: Text('Original wiederherstellen')),
                  ],
                  onSelected: (value) async {
                    if (value == 'edit') { await editPage(p); }
                    if (value == 'undo') { await undoPage(p); }
                  },
                ),
                IconButton(tooltip: 'Löschen', icon: const Icon(Icons.delete_outline), onPressed: () async { if (await confirm(context, 'Diese Seite löschen?') && mounted) { try { await widget.store.deletePage(p.id); if (mounted) refresh(); } catch (e) { if (mounted) error(context, e); } } }),
              ]),
            ]));
          },
        );
      },
    ),
  );
}

class _ScanPreview extends StatefulWidget {
  const _ScanPreview({required this.images, required this.date, required this.onSave});
  final List<Uint8List> images;
  final String date;
  final Future<void> Function(List<PageDraft>) onSave;
  @override
  State<_ScanPreview> createState() => _ScanPreviewState();
}

class _ScanPreviewState extends State<_ScanPreview> {
  late final List<PageDraft> images = [
    for (final bytes in widget.images) PageDraft(bytes, widget.date, original: bytes),
  ];

  bool saving = false;

  Future<void> save() async {
    if (saving || images.isEmpty) return;
    setState(() => saving = true);
    try {
      await widget.onSave(List.of(images));
      if (mounted) Navigator.pop(context, images.length);
    } catch (e) {
      if (mounted) error(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> edit(int i) async {
    if (saving) return;
    final old = images[i];
    final parts = await Navigator.push<List<PageDraft>>(context, MaterialPageRoute(
      builder: (_) => PageEditor(bytes: old.bytes, date: old.date),
    ));
    if (parts == null || !mounted) return;
    setState(() => images.replaceRange(i, i + 1, [
      for (final p in parts) PageDraft(p.bytes, p.date, original: old.original),
    ]));
  }

  void restore(int i) {
    final original = images[i].original!;
    final first = images.indexWhere((p) => identical(p.original, original));
    setState(() {
      images.removeWhere((p) => identical(p.original, original));
      images.insert(first, PageDraft(original, widget.date, original: original));
    });
  }

  @override
  Widget build(BuildContext context) => PopScope(canPop: !saving, child: Scaffold(
    appBar: AppBar(title: Text('Scan-Vorschau (${images.length})')),
    body: saving ? const Center(child: CircularProgressIndicator()) : ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: images.length,
      itemBuilder: (context, i) => Card(child: Column(children: [
        SizedBox(height: 340, width: double.infinity,
          child: Image.memory(images[i].bytes, fit: BoxFit.contain, cacheWidth: 1000)),
        Text('Seite ${i + 1}'),
        TextButton.icon(icon: const Icon(Icons.calendar_today),
          label: Text(pageDateLabel(images[i].date)), onPressed: () async {
            final old = images[i];
            final date = await pickPageDate(context, old.date);
            if (date != null && mounted) setState(() => images[i] = PageDraft(old.bytes, date, original: old.original));
          }),
        Wrap(alignment: WrapAlignment.center, children: [
          IconButton(tooltip: 'Nach oben', icon: const Icon(Icons.arrow_upward),
            onPressed: i == 0 ? null : () => setState(() { images.insert(i - 1, images.removeAt(i)); })),
          IconButton(tooltip: 'Nach unten', icon: const Icon(Icons.arrow_downward),
            onPressed: i == images.length - 1 ? null : () => setState(() { images.insert(i + 1, images.removeAt(i)); })),
          IconButton(tooltip: 'Seite bearbeiten / teilen', icon: const Icon(Icons.content_cut),
            onPressed: () => edit(i)),
          if (!identical(images[i].bytes, images[i].original) || images[i].date != widget.date)
            IconButton(tooltip: 'Original wiederherstellen', icon: const Icon(Icons.undo),
              onPressed: () => restore(i)),
          IconButton(tooltip: 'Entfernen', icon: const Icon(Icons.delete_outline),
            onPressed: () => setState(() { images.removeAt(i); })),
        ]),
      ])),
    ),
    bottomNavigationBar: SafeArea(child: Padding(padding: const EdgeInsets.all(12),
      child: Wrap(alignment: WrapAlignment.center, spacing: 12, children: [
        OutlinedButton(onPressed: saving ? null : () => Navigator.pop(context), child: const Text('Abbrechen')),
        FilledButton(onPressed: saving || images.isEmpty ? null : save,
          child: Text('${images.length} Seiten speichern')),
      ]))),
  ));
}

class Reader extends StatefulWidget {
  const Reader({super.key, required this.pages, required this.start});
  final List<NotePage> pages;
  final int start;
  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  late int index = widget.start;
  final transform = TransformationController();
  Offset? gestureStart;
  Offset? gestureEnd;
  Offset doubleTapPosition = Offset.zero;
  bool canSwipe = false;

  bool get zoomed => transform.value.getMaxScaleOnAxis() > 1.01;

  void resetZoom() {
    transform.value = transform.value.clone()..setIdentity();
  }

  void changePage(int next) {
    if (next < 0 || next >= widget.pages.length || next == index) return;
    resetZoom();
    setState(() => index = next);
  }

  void toggleZoom() {
    if (zoomed) {
      resetZoom();
      return;
    }
    const scale = 2.5;
    final matrix = transform.value.clone()..setIdentity();
    matrix.setEntry(0, 0, scale);
    matrix.setEntry(1, 1, scale);
    matrix.setEntry(2, 2, scale);
    matrix.setEntry(0, 3, doubleTapPosition.dx * (1 - scale));
    matrix.setEntry(1, 3, doubleTapPosition.dy * (1 - scale));
    transform.value = matrix;
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Column(
      crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min,
      children: [
        Text('Seite ${index + 1} / ${widget.pages.length}'),
        if (widget.pages[index].origin != null) Text(
          'Übernommen von ${widget.pages[index].origin!.author} · ${pageDateLabel(widget.pages[index].origin!.sourceDate)}',
          style: Theme.of(context).textTheme.labelSmall, maxLines: 1, overflow: TextOverflow.ellipsis,
        ),
      ],
    )),
    body: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onDoubleTapDown: (details) => doubleTapPosition = details.localPosition,
      onDoubleTap: toggleZoom,
      child: InteractiveViewer(
        key: ValueKey(index),
        transformationController: transform,
        minScale: 1,
        maxScale: 5,
        onInteractionStart: (details) {
          gestureStart = details.localFocalPoint;
          gestureEnd = gestureStart;
          canSwipe = !zoomed && details.pointerCount == 1;
        },
        onInteractionUpdate: (details) {
          gestureEnd = details.localFocalPoint;
          if (details.pointerCount != 1 ||
              zoomed ||
              (details.scale - 1).abs() > 0.01) {
            canSwipe = false;
          }
        },
        onInteractionEnd: (_) {
          final start = gestureStart;
          final end = gestureEnd;
          final swipe = canSwipe && !zoomed;
          canSwipe = false;
          if (!swipe || start == null || end == null) return;
          final delta = end - start;
          if (delta.dx.abs() >= 65 && delta.dx.abs() > delta.dy.abs() * 1.5) {
            changePage(index + (delta.dx < 0 ? 1 : -1));
          }
        },
        child: SizedBox.expand(
          child: Image.memory(widget.pages[index].bytes, fit: BoxFit.contain),
        ),
      ),
    ),
    bottomNavigationBar: SafeArea(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconButton(
            onPressed: index == 0 ? null : () => changePage(index - 1),
            icon: const Icon(Icons.chevron_left),
          ),
          IconButton(
            tooltip: 'Originalgröße',
            onPressed: resetZoom,
            icon: const Icon(Icons.fit_screen),
          ),
          IconButton(
            onPressed: index == widget.pages.length - 1
                ? null
                : () => changePage(index + 1),
            icon: const Icon(Icons.chevron_right),
          ),
        ],
      ),
    ),
  );
}
