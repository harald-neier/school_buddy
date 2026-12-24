import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/store.dart';
import '../../core/diagnostics.dart';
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
      final hidden = await store.deletionSnapshot();
      final deleted = await client.rpc('sb_sync_deletions', params: {'hidden': hidden}).timeout(const Duration(seconds: 60));
      if (client.auth.currentUser?.id != owner || disposed) throw StateError('Konto gewechselt');
      if (await store.applyCloudDeletions(deleted as List)) localChanged = true;
      final payload = await store.metadataSnapshot();
      if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final result = await client.rpc('sb_sync_metadata_v2', params: {'payload': payload}).timeout(const Duration(seconds: 60));
      if (client.auth.currentUser?.id != owner || await client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 15)) != true) throw StateError('Keine Berechtigung');
      if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final response = Map<String, dynamic>.from(result as Map);
      final books = response['books'] as List;
      final stats = await store.importMetadata(books, Map<String, dynamic>.from(response['aliases'] as Map));
      localChanged = localChanged || (stats['downloaded'] ?? 0) > 0 || (stats['downloadedBooks'] ?? 0) > 0;
      final images = await syncPages(client, store, owner, (value) { progress = value; publish(); }, onImported: () => localChanged = true);
      if (client.auth.currentUser?.id != owner || disposed) throw StateError('Konto gewechselt');
      // Replacement tombstones are eligible only after their images are
      // acknowledged. Flush newly eligible deletions in the same sync cycle.
      final afterUploads = await store.deletionSnapshot();
      if (afterUploads.toSet().difference(hidden.toSet()).isNotEmpty) {
        final lateDeleted = await client.rpc('sb_sync_deletions', params: {'hidden': afterUploads}).timeout(const Duration(seconds: 60));
        if (client.auth.currentUser?.id != owner || disposed) throw StateError('Konto gewechselt');
        if (await store.applyCloudDeletions(lateDeleted as List)) localChanged = true;
      }
      final fields = await client.rpc('sb_sync_fields', params: {'changes': await store.fieldSnapshot()}).timeout(const Duration(seconds: 60));
      if (client.auth.currentUser?.id != owner || disposed) throw StateError('Konto gewechselt');
      if (await store.applyFields(fields as List)) localChanged = true;
      final marks = await client.rpc('sb_sync_no_notes', params: {'changes': await store.noNotesSnapshot()}).timeout(const Duration(seconds: 60));
      if (client.auth.currentUser?.id != owner || disposed) throw StateError('Konto gewechselt');
      if (await store.applyNoNotes(marks as List)) localChanged = true;
      failed = images.failed > 0;
      if (!failed) lastSuccess = DateTime.now();
      message = 'Metadaten abgeglichen: ${books.length} Cloud-Schulhefte. Mitschriften hochgeladen: ${response['uploaded']}, heruntergeladen: ${stats['downloaded']}, bereits vorhanden oder übersprungen: ${stats['skipped']}. Abweichungen: ${stats['conflicts']}. Bilder: ${images.uploaded} hochgeladen, ${images.downloaded} heruntergeladen, ${images.failed} fehlgeschlagen. ${images.error ?? ''}';

    } catch (e, stack) {
      await Diagnostics.record(owner, 'Cloud-Abgleich', e, stack);
      failed = true; message = 'Abgleich nicht abgeschlossen. Lokale Daten bleiben erhalten. Bitte erneut versuchen. $e';
    } finally {
      try { await store.close(); } catch (e, stack) {
        await Diagnostics.record(owner, 'Datenbank schließen', e, stack);
        failed = true; message = 'Datenbank konnte nicht sauber geschlossen werden.';
      } finally {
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
    const SizedBox(height: 8), const Text('Neue Schulhefte, Einträge und Bilder werden bei geöffneter App automatisch abgeglichen. Löschungen werden ebenfalls abgeglichen. Titel, Farben, Datum und Seitenpositionen werden abgeglichen. Auch Keine-Mitschrift-Markierungen werden abgeglichen.'),
    const SizedBox(height: 12), FilledButton.icon(onPressed: controller.busy || !online ? null : controller.sync, icon: const Icon(Icons.sync), label: Text(controller.busy ? 'Abgleich läuft …' : 'Jetzt synchronisieren')),
    if (controller.busy) ...[const LinearProgressIndicator(), Text(controller.progress)],
    if (!online) const Text('Offline – lokale Daten bleiben erhalten.'),
    if (controller.message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(controller.message!)),
  ]))));
}
