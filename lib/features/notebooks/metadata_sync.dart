import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/store.dart';
import 'page_sync.dart';

class SyncController extends ChangeNotifier {
  SyncController(this.client, this.owner);
  final SupabaseClient client;
  final String owner;
  bool busy = false, disposed = false, failed = false;
  String? message;
  String progress = '';
  DateTime? lastSuccess;
  void publish() { if (!disposed) notifyListeners(); }
  @override void dispose() { disposed = true; super.dispose(); }
  Future<void> sync() async {
    if (disposed || busy || client.auth.currentUser?.id != owner) return;
    busy = true; failed = false; progress = 'Metadaten abgleichen'; publish();
    final store = SchoolStore(owner: owner);
    var localChanged = false;
    try {
      if (await client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 15)) != true) throw StateError('Keine Berechtigung');
      await store.open();
      final payload = await store.metadataSnapshot();
      if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final result = await client.rpc('sb_sync_metadata_v2', params: {'payload': payload}).timeout(const Duration(seconds: 60));
      if (client.auth.currentUser?.id != owner || await client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 15)) != true) throw StateError('Keine Berechtigung');
      if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final response = Map<String, dynamic>.from(result as Map);
      final books = response['books'] as List;
      final stats = await store.importMetadata(books, Map<String, dynamic>.from(response['aliases'] as Map));
      localChanged = (stats['downloaded'] ?? 0) > 0 || (stats['downloadedBooks'] ?? 0) > 0;
      final images = await syncPages(client, store, owner, (value) { progress = value; publish(); }, onImported: () => localChanged = true);
      failed = images.failed > 0;
      if (!failed) lastSuccess = DateTime.now();
      message = 'Metadaten abgeglichen: ${books.length} Cloud-Schulhefte. Mitschriften hochgeladen: ${response['uploaded']}, heruntergeladen: ${stats['downloaded']}, bereits vorhanden oder übersprungen: ${stats['skipped']}. Abweichungen: ${stats['conflicts']}. Bilder: ${images.uploaded} hochgeladen, ${images.downloaded} heruntergeladen, ${images.failed} fehlgeschlagen. ${images.error ?? ''}';

    } catch (e) {
      failed = true; message = 'Abgleich nicht abgeschlossen. Lokale Daten bleiben erhalten. Bitte erneut versuchen. $e';
    } finally {
      try { await store.close(); } finally {
        if (localChanged && !disposed && client.auth.currentUser?.id == owner) SchoolStore.cloudChanges(owner);
        busy = false; publish();
      }
    }
  }
}
class MetadataSync extends StatelessWidget {
  const MetadataSync({super.key, required this.controller, required this.online});
  final SyncController controller;
  final bool online;
  @override Widget build(BuildContext context) => ListenableBuilder(listenable: controller, builder: (context, _) => Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
    Text('Cloud-Synchronisierung', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 8), const Text('Neue Schulhefte, Einträge und Bilder werden bei geöffneter App automatisch abgeglichen. Änderungen, Löschungen und Keine-Mitschrift-Status folgen später.'),
    const SizedBox(height: 12), FilledButton.icon(onPressed: controller.busy || !online ? null : controller.sync, icon: const Icon(Icons.sync), label: Text(controller.busy ? 'Abgleich läuft …' : 'Jetzt synchronisieren')),
    if (controller.busy) ...[const LinearProgressIndicator(), Text(controller.progress)],
    if (!online) const Text('Offline – lokale Daten bleiben erhalten.'),
    if (controller.message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(controller.message!)),
  ]))));
}
