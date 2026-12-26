import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/store.dart';
import '../../core/page_origin.dart';
import '../storage/storage_screen.dart';

class PageSyncResult {
  int uploaded = 0, downloaded = 0, failed = 0;
  String? error;
}

Future<PageSyncResult> syncPages(SupabaseClient client, SchoolStore store,
    String owner, void Function(String) progress, {void Function()? onImported}) async {
  final result = PageSyncResult();
  Future<void> check() async {
    if (client.auth.currentUser?.id != owner ||
        await client.rpc('sb_can_use_notebooks').timeout(const Duration(seconds: 15)) != true ||
        client.auth.currentUser?.id != owner) throw StateError('Keine Berechtigung');
  }
  final bucket = client.storage.from('notebook-pages');
  await check();
  final local = await store.pageManifest();
  // Paginate rather than silently truncating at the API row limit.
  final remote = <String, Map<String, dynamic>>{};
  for (var offset = 0;; offset += 200) {
    final rows = await client.from('pages').select('id,entry_id,position,storage_path,deleted_at,import_origin').eq('owner_id', owner).order('id').range(offset, offset+199).timeout(const Duration(seconds: 30));
    for (final row in rows) { remote[row['id'] as String] = row; }
    if (rows.length < 200) break;
  }
  final acknowledged = <String>{};
  var done = 0;
  for (final page in local) {
    progress('Bilder hochladen: ${++done}/${local.length}');
    final id = page['id'] as String;
    if (remote.containsKey(id)) {
      if (remote[id]!['deleted_at'] == null) acknowledged.add(id);
      continue;
    }
    await check();
    try {
      final bytes = await store.pageBytes(id);
      if (bytes == null) continue;
      final prepared = await compute(page['origin_json'] == null ? compressPage : prepareCopiedPage, bytes);
      final path = '$owner/pages/$id.${prepared.extension}';
      await check();
      // Retry an interrupted upload at the same path, without overwriting it.
      try {
        await bucket.uploadBinary(path, prepared.bytes, fileOptions: FileOptions(contentType: prepared.mimeType, upsert: false)).timeout(const Duration(seconds: 90));
      } on StorageException {
        final existing = await bucket.download(path).timeout(const Duration(seconds: 90));
        if (!listEquals(existing, prepared.bytes)) rethrow;
      }
      await check();
      await client.from('pages').insert({'id':id,'owner_id':owner,'entry_id':page['cloud_id'],'position':page['position'],'storage_path':path,
        if (page['origin_json'] != null) 'import_origin': jsonDecode(page['origin_json'] as String),
      }).timeout(const Duration(seconds: 30));
      acknowledged.add(id);
      result.uploaded++;
    } catch (e) { result.failed++; result.error = e.toString(); }
  }
  await store.acknowledgePageUploads(acknowledged);
  done = 0;
  for (final page in remote.values) {
    progress('Bilder herunterladen: ${++done}/${remote.length}');
    if (page['deleted_at'] != null) continue;
    final id = page['id'] as String, entry = page['entry_id'] as String;
    try {
      if (client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      final origin = page['import_origin'] == null ? null : PageOrigin.fromJson(page['import_origin'] as Map);
      if (origin != null && await store.applyRemoteOrigin(id, origin)) onImported?.call();
      if (!await store.canImportCloudPage(id, entry)) continue;
      await check();
      final path = page['storage_path'] as String;
      if (!path.startsWith('$owner/pages/$id.')) throw StateError('Ungültiger Bildpfad');
      final bytes = await bucket.download(path).timeout(const Duration(seconds: 90));
      if (bytes.isEmpty || bytes.length > 20*1024*1024) throw StateError('Ungültige Bildgröße');
      await check();
      if (await store.importCloudPage(id, entry, page['position'] as int, bytes, origin: origin)) { result.downloaded++; onImported?.call(); }
    } catch (e) { result.failed++; result.error = e.toString(); }
  }
  return result;
}
