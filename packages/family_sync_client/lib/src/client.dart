import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:nsd/nsd.dart' as nsd;


class HubConnection {
  const HubConnection(this.apps);
  final String apps;
  bool allows(String appId) => apps.split(',').contains(appId);
}

/// One independently paired installation. No background service required.
class FamilySyncClient {
  FamilySyncClient({required this.appId, FlutterSecureStorage? storage, bool legacyStorage = false})
      : _storage = storage ?? const FlutterSecureStorage(),
        _storageKey = legacyStorage ? 'hub' : 'family_sync.hub.$appId' {
    if (!RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(appId)) {
      throw ArgumentError.value(appId, 'appId');
    }
  }
  final String appId;
  final FlutterSecureStorage _storage;
  final String _storageKey;
  Map<String, dynamic>? _config;
  String get pairingIdentity => '${_config!['hubId']}.${_config!['id']}';
  bool get isPaired => _config != null;
  String? get host => _config?['host'] as String?;
  Future<void> initialize() async {
    final saved = await _storage.read(key: _storageKey);
    _config = saved == null ? null : Map<String, dynamic>.from(jsonDecode(saved) as Map);
  }
  Future<void> forget() async {
    await _storage.delete(key: _storageKey);
    _config = null;
  }
  Future<HubConnection> pair(String raw, String deviceName) async {
    deviceName = deviceName.trim();
    if (deviceName.isEmpty || deviceName.length > 80) throw ArgumentError('Ungültiger Gerätename');
    final c = Map<String, dynamic>.from(jsonDecode(raw) as Map);
    if (c['host'] is! String || InternetAddress.tryParse(c['host'] as String) == null || c['port'] != 8765 || c['hubId'] is! String || !RegExp(r'^[a-f0-9]{64}$').hasMatch('${c['pin']}') || !RegExp(r'^[a-f0-9]{64}$').hasMatch('${c['code']}')) throw const FormatException('Ungültiger Hub-QR-Code');
    // Do not accept credentials or other unexpected fields from a QR code.
    c.remove('token');
    c.remove('id');
    final r = await _request(c, '/api/v1/pair', body: {'code': c['code'], 'name': deviceName, 'appId': appId});
    if (r['token'] is! String || r['id'] is! String) throw const FormatException('Ungültige Kopplungsantwort');
    c.remove('code'); c['token'] = r['token']; c['id'] = r['id'];
    await _storage.write(key: _storageKey, value: jsonEncode(c));
    _config = c;
    return check();
  }
  /// Server-side permission check; never infer authorization from local state.
  Future<bool> hasAccess() async {
    await check();
    final c = _config!;
    try {
      await _request(c, '/api/v1/access/$appId');
      return true;
    } on HttpException catch (e) {
      if (e.message.startsWith('HTTP 403')) return false;
      rethrow;
    }
  }
  Future<Map<String,dynamic>> _request(Map<String,dynamic> c, String path, {Map<String,dynamic>? body, String? host, int? port}) async {
    final client = HttpClient(context: SecurityContext(withTrustedRoots: false));
    client.connectionTimeout = const Duration(seconds: 4);
    client.badCertificateCallback = (cert, _, _) => sha256.convert(cert.der).toString() == c['pin'];
    try {
      final uri = Uri(scheme: 'https', host: host ?? c['host'] as String, port: port ?? c['port'] as int, path: path);
      final req = await client.openUrl(body == null ? 'GET' : 'POST', uri).timeout(const Duration(seconds: 5));
      req.followRedirects = false;
      if (c['token'] != null) req.headers.set('Authorization', 'Bearer ${c['token']}');
      if (body != null) { final bytes = utf8.encode(jsonEncode(body)); req.headers.contentType = ContentType.json; req.contentLength = bytes.length; req.add(bytes); }
      final response = await req.close().timeout(const Duration(seconds: 5));
      final text = await utf8.decoder.bind(response).join().timeout(const Duration(seconds: 5));
      if (response.statusCode != (body == null ? 200 : 201)) throw HttpException('HTTP ${response.statusCode}: $text');
      return Map<String,dynamic>.from(jsonDecode(text) as Map);
    } finally { client.close(force: true); }
  }
  /// Diagnostic snapshot (first 100 records); not incremental sync.
  Future<List<dynamic>> readScope(String scope) async {
    _validateScope(scope);
    await check();
    final result = await _request(_config!, '/api/v1/data/$appId/$scope');
    return result['records'] as List<dynamic>;
  }
  Future<Map<String,dynamic>> writeRecord(String scope, Map<String,dynamic> record) async {
    _validateScope(scope);
    await check();
    return _request(_config!, '/api/v1/data/$appId/$scope', body: record);
  }
  /// Push up to 50 changes. Reuse identical change IDs and content on retry.
  Future<Map<String,dynamic>> push(String scope, List<Map<String,dynamic>> changes) async {
    _validateScope(scope);
    if (changes.isEmpty || changes.length > 50) throw ArgumentError('1–50 Änderungen erforderlich');
    await check();
    return _request(_config!, '/api/v1/sync/$appId/$scope/push', body: {'changes':changes});
  }
  /// Pull one page. Persist nextCursor only after applying all changes locally.
  Future<Map<String,dynamic>> pull(String scope, int cursor) async {
    _validateScope(scope);
    if (cursor < 0) throw ArgumentError.value(cursor);
    await check();
    return _request(_config!, '/api/v1/sync/$appId/$scope/pull', body: {'cursor':cursor});
  }
  void _validateScope(String scope) {
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(scope)) throw ArgumentError.value(scope);
  }
  Future<HubConnection> check() async {
    final c = _config; if (c == null) throw StateError('Nicht gekoppelt');
    Future<HubConnection> verify({String? host, int? port}) async {
      final r = await _request(c, '/api/v1/device', host: host, port: port);
      if (r['hubId'] != c['hubId'] || r['id'] != c['id']) throw StateError('Falsche Hub-Identität');
      if (host != null) { c['host'] = host; c['port'] = port; await _storage.write(key: _storageKey, value: jsonEncode(c)); }
      return HubConnection('${r['apps'] ?? ''}');
    }
    try { return await verify(); } catch (_) { }
    final discovery = await nsd.startDiscovery('_familysync._tcp', ipLookupType: nsd.IpLookupType.v4);
    try {
      await Future<void>.delayed(const Duration(seconds: 4));
      for (final service in discovery.services) {
        for (final address in service.addresses ?? <InternetAddress>[]) {
          try { return await verify(host: address.address, port: service.port ?? 8765); } catch (_) { }
        }
      }
      throw StateError('Hub nicht erreichbar oder Freigabe widerrufen');
    } finally { await nsd.stopDiscovery(discovery); }
  }
}
