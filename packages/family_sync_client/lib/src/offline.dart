import 'dart:convert';
import 'dart:math';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'client.dart';

/// One instance per paired client and scope. Operations are serialized.
/// The snapshot, queue and cursor are committed together in one storage entry.
class OfflineScope {
  OfflineScope(this.client, this.scope, {FlutterSecureStorage? storage})
      : storage = storage ?? const FlutterSecureStorage();
  final FamilySyncClient client;
  final String scope;
  final FlutterSecureStorage storage;
  Future<void> _tail = Future.value();
  String get _key => 'family_sync.offline.${client.appId}.${client.pairingIdentity}.$scope';
  Future<T> _run<T>(Future<T> Function(Map<String,dynamic>, String) action) {
    final result = _tail.then((_) async {
      if (!client.isPaired) throw StateError('Nicht gekoppelt');
      if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(scope)) throw ArgumentError.value(scope);
      final key = _key;
      final raw = await storage.read(key: key);
      final state = raw == null ? <String,dynamic>{'cursor':0,'records':<String,dynamic>{},'pending':<dynamic>[], 'conflicts':<dynamic>[]} : Map<String,dynamic>.from(jsonDecode(raw) as Map);
      return action(state,key);
    });
    _tail = result.then<void>((_) {}, onError: (Object e, StackTrace s) {});
    return result;
  }
  Future<void> _save(Map<String,dynamic> s, String key) => storage.write(key:key,value:jsonEncode(s));
  String _id(Map r) => '${r['collection']}/${r['recordId']}';
  String _newId() { final random = Random.secure(); return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2,'0')).join(); }
  Future<Map<String,dynamic>> snapshot() => _run((s,k) async => s);
  Future<void> enqueue(String collection, String recordId, Map<String,dynamic> payload, {bool deleted = false}) => _run((s,k) async {
    for (final id in [collection,recordId]) { if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id)) throw ArgumentError.value(id); }
    final item = <String,dynamic>{'collection':collection,'recordId':recordId,'payload':payload,'deleted':deleted};
    final id = _id(item);
    if ([...s['pending'] as List,...s['conflicts'] as List].any((e) => _id(e as Map)==id)) throw StateError('Datensatz hat bereits eine offene Änderung');
    item['changeId'] = _newId();
    item['baseRevision'] = (s['records'] as Map)[id]?['revision'] ?? 0;
    (s['pending'] as List).add(item);
    await _save(s,k);
  });
  Future<void> _pull(Map<String,dynamic> s,String k) async {
    bool more;
    do {
      final page = await client.pull(scope,s['cursor'] as int);
      for (final r in page['changes'] as List) { (s['records'] as Map)[_id(r as Map)] = r; }
      s['cursor'] = page['nextCursor'];
      await _save(s,k);
      more = page['hasMore'] == true;
    } while (more);
  }
  /// Retry by calling again; pending change IDs remain identical after failure.
  Future<void> synchronize() => _run((s,k) async {
    await _pull(s,k);
    final pending = s['pending'] as List;
    while (pending.isNotEmpty) {
      final batch = pending.take(50).map((e) => Map<String,dynamic>.from(e as Map)).toList();
      final response = await client.push(scope,batch);
      final results = response['results'] as List;
      for (final item in batch) {
        final result = results.singleWhere((e) => e['changeId']==item['changeId']) as Map;
        if (result['status']=='conflict') { (s['conflicts'] as List).add(item); }
        else if (result['status']!='applied') { throw StateError('Unbekanntes Push-Ergebnis'); }
        pending.removeWhere((e) => e['changeId']==item['changeId']);
      }
      await _save(s,k);
    }
    await _pull(s,k);
    s['lastSync'] = DateTime.now().toUtc().toIso8601String();
    await _save(s,k);
  });
  /// Keep remote version, or queue local version against latest known revision.
  Future<void> resolve(String changeId,{required bool keepLocal}) => _run((s,k) async {
    final conflicts = s['conflicts'] as List;
    final item = Map<String,dynamic>.from(conflicts.singleWhere((e)=>e['changeId']==changeId) as Map);
    if (keepLocal) {
      await _pull(s,k);
      item['baseRevision'] = (s['records'] as Map)[_id(item)]?['revision'] ?? 0;
      item['changeId'] = _newId();
      (s['pending'] as List).add(item);
    }
    conflicts.removeWhere((e)=>e['changeId']==changeId);
    await _save(s,k);
  });
}
