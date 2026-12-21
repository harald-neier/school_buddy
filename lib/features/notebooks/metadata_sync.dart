import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/store.dart';
import 'page_sync.dart';

class MetadataSync extends StatefulWidget {
  const MetadataSync({super.key, required this.client});
  final SupabaseClient client;
  @override State<MetadataSync> createState() => _MetadataSyncState();
}
class _MetadataSyncState extends State<MetadataSync> {
  bool busy = false;
  String? message;
  String progress = '';
  Future<void> sync() async {
    final owner = widget.client.auth.currentUser?.id;
    if (owner == null || busy) return;
    setState(() {busy = true; message = null;});
    final store = SchoolStore(owner: owner);
    try {
      if (await widget.client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 15)) != true) throw StateError('Keine Berechtigung');
      await store.open();
      final payload = await store.metadataSnapshot();
      if (widget.client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final result = await widget.client.rpc('sb_sync_metadata_v2', params: {'payload': payload}).timeout(const Duration(seconds: 60));
      if (widget.client.auth.currentUser?.id != owner || await widget.client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 15)) != true) throw StateError('Keine Berechtigung');
      if (widget.client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final response = Map<String, dynamic>.from(result as Map);
      final books = response['books'] as List;
      final stats = await store.importMetadata(books, Map<String, dynamic>.from(response['aliases'] as Map));
      final images = await syncPages(widget.client, store, owner, (value) { if (mounted) setState(() => progress = value); });
      if (mounted) setState(() => message = 'Metadaten abgeglichen: ${books.length} Cloud-Schulhefte. Mitschriften hochgeladen: ${response['uploaded']}, heruntergeladen: ${stats['downloaded']}, bereits vorhanden oder übersprungen: ${stats['skipped']}. Abweichungen: ${stats['conflicts']}. Bilder: ${images.uploaded} hochgeladen, ${images.downloaded} heruntergeladen, ${images.failed} fehlgeschlagen. ${images.error ?? ''}');
    } catch (e) {
      if (mounted) setState(() => message = 'Abgleich nicht abgeschlossen. Lokale Daten bleiben erhalten. Bitte erneut versuchen. $e');
    } finally {
      await store.close();
      if (mounted) setState(() => busy = false);
    }
  }
  @override Widget build(BuildContext context) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Cloud-Synchronisierung (Test)', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 8), const Text('Neue Schulhefte, Einträge und Bilder. Änderungen, Löschungen und Keine-Mitschrift-Status werden noch nicht synchronisiert.'),
    const SizedBox(height: 12), FilledButton.icon(onPressed: busy ? null : sync, icon: const Icon(Icons.sync), label: Text(busy ? 'Abgleich läuft …' : 'Jetzt synchronisieren')),
    if (busy) ...[const LinearProgressIndicator(), Text(progress)],
    if (message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message!)),
  ])));
}
