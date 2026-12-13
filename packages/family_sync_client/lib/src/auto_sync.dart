import 'dart:async';
import 'package:flutter/widgets.dart';
import 'offline.dart';

/// Foreground synchronization. Own one controller per paired scope and dispose
/// it before changing the pairing or scope. Local writes remain durable offline.
class AutoSyncController extends ChangeNotifier with WidgetsBindingObserver {
  AutoSyncController(this.scope, {this.interval = const Duration(seconds: 15)});
  final OfflineScope scope;
  final Duration interval;
  Timer? _timer;
  Future<void>? _active;
  bool _enabled = false, _foreground = true, _disposed = false, _again = false;
  int _failures = 0;
  Object? lastError;
  bool get enabled => _enabled;
  bool get syncing => _active != null;

  void start() {
    if (_disposed || _enabled) return;
    _enabled = true;
    final binding = WidgetsBinding.instance;
    _foreground = binding.lifecycleState == null || binding.lifecycleState == AppLifecycleState.resumed;
    binding.addObserver(this);
    notifyListeners();
    if (_foreground) unawaited(syncNow());
  }
  Future<void> stop() async {
    if (_enabled) WidgetsBinding.instance.removeObserver(this);
    _enabled = false;
    _again = false;
    _timer?.cancel();
    await _active;
    if (!_disposed) notifyListeners();
  }
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _timer?.cancel();
    if (_enabled && _foreground) unawaited(syncNow());
  }
  Future<void> enqueue(String collection, String recordId, Map<String,dynamic> payload, {bool deleted = false}) async {
    await scope.enqueue(collection, recordId, payload, deleted: deleted);
    if (_enabled && _foreground) unawaited(syncNow());
  }
  Future<void> resolve(String changeId, {required bool keepLocal}) async {
    await scope.resolve(changeId, keepLocal: keepLocal);
    if (_enabled && _foreground) unawaited(syncNow());
  }
  /// Errors are exposed via lastError; pending changes remain in storage.
  Future<void> syncNow() {
    if (_disposed) return Future.value();
    if (_active != null) { _again = true; return _active!; }
    _timer?.cancel();
    final future = Future<void>.microtask(_perform);
    _active = future;
    notifyListeners();
    return future;
  }
  Future<void> _perform() async {
    try {
      await scope.synchronize();
      lastError = null;
      _failures = 0;
    } catch (e) {
      lastError = e;
      if (_failures < 5) _failures++;
    } finally {
      _active = null;
      final again = _again;
      _again = false;
      if (!_disposed && _enabled && _foreground) {
        final delay = lastError != null ? Duration(seconds: 5 * (1 << (_failures - 1))) : again ? Duration.zero : interval;
        _timer = Timer(delay, () => unawaited(syncNow()));
      }
      if (!_disposed) notifyListeners();
    }
  }
  @override
  void dispose() {
    _disposed = true;
    unawaited(stop());
    super.dispose();
  }
}
