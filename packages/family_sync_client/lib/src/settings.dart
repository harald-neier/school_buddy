import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'client.dart';
import 'offline.dart';
import 'auto_sync.dart';

class FamilySyncSettingsPage extends StatefulWidget {
  const FamilySyncSettingsPage({super.key, required this.client, this.diagnostics = false});
  final FamilySyncClient client;
  final bool diagnostics;
  @override
  State<FamilySyncSettingsPage> createState() => _FamilySyncSettingsPageState();
}
class _FamilySyncSettingsPageState extends State<FamilySyncSettingsPage> {
  final name = TextEditingController();
  final scope = TextEditingController(text: 'shared');
  final record = TextEditingController(text: 'demo');
  final offlineRecord = TextEditingController(text: 'demo');
  final offlineValue = TextEditingController(text: 'Milch');
  bool diagnosticsExpanded = false;
  final revision = TextEditingController(text: '0');
  final value = TextEditingController(text: 'Milch');
  final cursor = TextEditingController(text: '0');
  final batch = TextEditingController(text: '[{"changeId":"test-1","collection":"test","recordId":"sync-demo","baseRevision":0,"payload":{"value":"Milch"}}]');
  final pushValue = TextEditingController(text: 'Milch');
  final pushRecord = TextEditingController();
  final pushRevision = TextEditingController(text: '0');
  final pending = <Map<String,dynamic>>[];
  List<Map<String,dynamic>>? lastPush;
  bool expert = false;
  String newId() => List.generate(16, (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  void queueChange() {
    final id = pushRecord.text.trim();
    final rev = int.tryParse(pushRevision.text);
    if (!RegExp(r'^[A-Za-z0-9_-]{1,100}$').hasMatch(id) || rev == null || rev < 0 || pending.length >= 50) {
      setState(() => status = 'Ungültige ID, Revision oder Warteschlange voll'); return;
    }
    setState(() { pending.add({'changeId':newId(),'collection':'test','recordId':id,'baseRevision':rev,'payload':{'value':pushValue.text}}); status = '${pending.length} Änderungen vorbereitet'; });
  }
  Future<void> send(List<Map<String,dynamic>> items) async {
    lastPush = items.map((e) => Map<String,dynamic>.from(e)).toList();
    final r = await client.push(scope.text.trim(), lastPush!);
    output = const JsonEncoder.withIndent('  ').convert(r);
    final results = r['results'] as List;
    final conflicts = results.where((e) => e['status'] == 'conflict').length;
    status = 'Push: ${results.length} Ergebnisse, $conflicts Konflikte';
    for (final e in results) {
      if (e['status'] == 'applied' && e['recordId'] == pushRecord.text && mounted) pushRevision.text = '${e['revision']}';
    }
  }
  final offlineScopes = <String, OfflineScope>{};
  OfflineScope get offline => offlineScopes.putIfAbsent('${client.pairingIdentity}/${scope.text.trim()}', () => OfflineScope(client, scope.text.trim()));
  AutoSyncController? automatic;
  void autoChanged() {
    if (!mounted) return;
    setState(() {});
    if (automatic?.syncing == false && !busy) {
      unawaited(refreshAuto());
    }
  }
  Future<void> refreshAuto() async {
    try { await showOffline(diagnosticOutput: false); }
    catch (_) { return; }
    if (mounted) setState(() {});
  }
  Future<void> stopAuto() async {
    final old = automatic;
    automatic = null;
    if (old != null) {
      old.removeListener(autoChanged);
      await old.stop();
      old.dispose();
    }
  }
  void startAuto() {
    automatic = AutoSyncController(offline)..addListener(autoChanged);
    automatic!.start();
  }
  List<Map<String,dynamic>> offlineConflicts = [];
  Map<String,dynamic> offlineRecords = {};
  bool conflictsLoaded = false;
  int? offlineCursor;
  int offlinePending = 0;
  String offlineLastSync = 'Noch nie';
  void clearConflicts() {
    offlineConflicts = [];
    offlineRecords = {};
    conflictsLoaded = false;
    offlineCursor = null;
    offlinePending = 0;
    offlineLastSync = 'Noch nie';
  }
  String conflictValue(Map? item) {
    if (item == null) return 'Kein Datensatz bekannt';
    if (item['deleted'] == true) return 'Gelöscht';
    final payload = item['payload'];
    if (payload is Map && payload.length == 1 && payload.containsKey('value')) {
      return '${payload['value']}';
    }
    return const JsonEncoder.withIndent('  ').convert(payload);
  }
  Widget conflictCard(Map<String,dynamic> item) {
    final remote = offlineRecords['${item['collection']}/${item['recordId']}'] as Map?;
    return Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${item['collection']} / ${item['recordId']}'),
        const Divider(),
        const Text('Lokaler Wert'),
        SelectableText(conflictValue(item)),
        Text('Basisrevision: ${item['baseRevision']}'),
        const Divider(),
        const Text('Hub-Wert (zuletzt synchronisiert)'),
        SelectableText(conflictValue(remote)),
        Text('Revision: ${remote?['revision'] ?? 'unbekannt'}'),
        FilledButton(onPressed: busy ? null : () => run(() async {
          if (automatic != null) { await automatic!.resolve(item['changeId'] as String, keepLocal: true); } else { await offline.resolve(item['changeId'] as String, keepLocal: true); }
          await showOffline();
        }), child: const Text('Lokalen Wert behalten')),
        OutlinedButton(onPressed: busy ? null : () => run(() async {
          if (automatic != null) { await automatic!.resolve(item['changeId'] as String, keepLocal: false); } else { await offline.resolve(item['changeId'] as String, keepLocal: false); }
          await showOffline();
        }), child: const Text('Hub-Wert behalten')),
      ],
    )));
  }
  Future<void> showOffline({bool diagnosticOutput = true}) async {
    final state = await offline.snapshot();
    offlineConflicts = (state['conflicts'] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
    offlineRecords = Map<String,dynamic>.from(state['records'] as Map);
    conflictsLoaded = true;
    offlineCursor = state['cursor'] as int;
    offlinePending = (state['pending'] as List).length;
    final lastSync = DateTime.tryParse('${state['lastSync']}')?.toLocal();
    offlineLastSync = lastSync == null ? 'Noch nie' : lastSync.toString().substring(0, 19);
    if (!diagnosticOutput) return;
    output = const JsonEncoder.withIndent('  ').convert(state);
    status = 'Offline: ${(state['pending'] as List).length} offen, ${(state['conflicts'] as List).length} Konflikte';
  }
  String output = '';
  String status = 'Nicht gekoppelt';
  String apps = '';
  bool appsKnown = false;
  bool busy = true;
  FamilySyncClient get client => widget.client;
  @override
  void initState() { super.initState(); unawaited(load()); }
  @override
  void dispose() { automatic?.removeListener(autoChanged); automatic?.dispose(); name.dispose(); scope.dispose(); record.dispose(); offlineRecord.dispose(); offlineValue.dispose(); revision.dispose(); value.dispose(); cursor.dispose(); batch.dispose(); pushValue.dispose(); pushRecord.dispose(); pushRevision.dispose(); super.dispose(); }
  Future<void> load() async {
    try {
      await client.initialize();
      if (client.isPaired) {
        if (widget.diagnostics) await showOffline(diagnosticOutput: false);
        await check();
      }
    }
    catch (e) { status = '$e'; }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> check() async {
    final result = await client.check();
    status = 'Verbunden'; apps = result.apps; appsKnown = true;
  }
  Future<void> run(Future<void> Function() action) async {
    setState(() { busy = true; status = 'Anfrage läuft …'; output = ''; });
    try { await action(); } catch (e) { status = 'Fehler: $e'; }
    finally { if (mounted) setState(() => busy = false); }
  }
  Future<void> pair() async {
    final deviceName = name.text.trim();
    if (deviceName.isEmpty || deviceName.length > 80) { setState(() => status = 'Bitte Gerätenamen eingeben (max. 80 Zeichen).'); return; }
    final raw = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ScanPage()));
    if (raw == null || !mounted) return;
    await run(() async {
      final result = await client.pair(raw, deviceName);
      status = 'Verbunden'; apps = result.apps; appsKnown = true;
      if (widget.diagnostics) await showOffline(diagnosticOutput: false);
    });
  }
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Family Sync Client')), body: SafeArea(top: false, child: ListView(padding: const EdgeInsets.all(16), children: [
    Card(child: ListTile(title: Text(status), subtitle: Text(!client.isPaired ? 'Noch kein Hub' : 'Hub: ${client.host}'))),
    if (!client.isPaired) ...[TextField(controller: name, decoration: const InputDecoration(labelText: 'Gerätename')), FilledButton(onPressed: busy ? null : pair, child: const Text('QR-Code scannen'))],
    if (client.isPaired) ...[FilledButton(onPressed: busy ? null : () => run(check), child: const Text('Verbindung prüfen')), Text('App-Freigaben (zuletzt geprüft): ${!appsKnown ? 'Noch nicht geprüft' : (apps.isEmpty ? 'Keine' : apps)}'), OutlinedButton(onPressed: busy ? null : () => run(() async { await stopAuto(); await client.forget(); clearConflicts(); status = 'Nicht gekoppelt'; apps = ''; appsKnown = false; }), child: const Text('Kopplung lokal entfernen'))],
    if (widget.diagnostics && client.isPaired) ...[
      const Divider(),
      const Text('Datenbereich (kuehlschrank)'),
      TextField(controller: scope, enabled: !busy && automatic == null, onChanged: (_) { setState(() { clearConflicts(); cursor.text = '0'; revision.text = '0'; output = ''; pending.clear(); lastPush = null; pushRecord.clear(); pushRevision.text = '0'; }); }, decoration: const InputDecoration(labelText: 'Scope-ID')),
      const Divider(),
      const Text('Offline-Synchronisation'),
      SwitchListTile(title: const Text('Automatische Synchronisation'), value: automatic != null, onChanged: busy ? null : (enabled) => run(() async { if (enabled) { startAuto(); } else { await stopAuto(); } await showOffline(diagnosticOutput: false); })),
      if (automatic != null) Text(automatic!.syncing ? 'Synchronisiert …' : automatic!.lastError == null ? 'Automatik aktiv' : 'Wiederholung geplant: ${automatic!.lastError}'),
      Card(child: Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Gespeicherter Cursor: ${offlineCursor ?? 'Noch nicht geladen'}'),
          Text('Lokale Datensätze: ${conflictsLoaded ? offlineRecords.values.where((e) => (e as Map)['deleted'] != true).length : '–'}'),
          Text('Offene Änderungen: ${conflictsLoaded ? offlinePending : '–'}'),
          Text('Konflikte: ${conflictsLoaded ? offlineConflicts.length : '–'}'),
          Text('Letzte Synchronisation: ${conflictsLoaded ? offlineLastSync : '–'}'),
        ],
      ))),
      OutlinedButton(onPressed: busy ? null : () => run(showOffline), child: const Text('Offline-Status aktualisieren')),
      TextField(controller: offlineRecord, enabled: !busy, decoration: const InputDecoration(labelText: 'Lokale Datensatz-ID')),
      TextField(controller: offlineValue, enabled: !busy, decoration: const InputDecoration(labelText: 'Lokaler Testwert')),
      FilledButton(onPressed: busy ? null : () => run(() async { if (automatic != null) { await automatic!.enqueue('test', offlineRecord.text.trim(), {'value':offlineValue.text}); } else { await offline.enqueue('test', offlineRecord.text.trim(), {'value':offlineValue.text}); } await showOffline(); }), child: const Text('Datensatz lokal speichern')),
      OutlinedButton(onPressed: busy ? null : () => run(showOffline), child: const Text('Lokalen Bestand und Warteschlange anzeigen')),
      OutlinedButton(onPressed: busy ? null : () => run(() async { try { if (automatic != null) { await automatic!.syncNow(); if (automatic!.lastError != null) throw StateError('${automatic!.lastError}'); } else { await offline.synchronize(); } } finally { await showOffline(); } }), child: const Text('Offline-Warteschlange synchronisieren')),
      OutlinedButton(onPressed: busy ? null : () => run(showOffline), child: const Text('Konflikte anzeigen / aktualisieren')),
      if (conflictsLoaded) ...[
        Text('Konflikte: ${offlineConflicts.length}'),
        if (offlineConflicts.isEmpty) const Text('Keine offenen Konflikte'),
        for (final item in offlineConflicts) conflictCard(item),
      ],
      const Divider(),
      OutlinedButton(onPressed: busy ? null : () => setState(() => diagnosticsExpanded = !diagnosticsExpanded), child: Text(diagnosticsExpanded ? 'Expertenbereich schließen' : 'Expertenbereich öffnen (Hub-Diagnose)')),
      if (diagnosticsExpanded) ...[
      Text('Direkter Datenbankzugriff', style: Theme.of(context).textTheme.titleLarge),
      const Text('Diagnose: aktuellen Bestand lesen oder einen einzelnen Datensatz schreiben.'),
      TextField(controller: record, decoration: const InputDecoration(labelText: 'Hub-Datensatz-ID')),
      TextField(controller: revision, decoration: const InputDecoration(labelText: 'Basisrevision'), keyboardType: TextInputType.number),
      TextField(controller: value, decoration: const InputDecoration(labelText: 'Hub-Testwert')),
      OutlinedButton(onPressed: busy ? null : () => run(() async { output = '${await client.readScope(scope.text.trim())}'; status = 'Datensätze erfolgreich gelesen'; }), child: const Text('Direkt vom Hub lesen (nur online)')),
      OutlinedButton(onPressed: busy ? null : () => run(() async { final r = await client.writeRecord(scope.text.trim(), {'collection':'test','recordId':record.text.trim(),'baseRevision':int.parse(revision.text),'payload':{'value':value.text}}); output = '$r'; if (mounted) revision.text = '${r['revision']}'; status = 'Datensatz erfolgreich geschrieben'; }), child: const Text('Direkt auf Hub schreiben (nur online)')),
      const Divider(),
      Text('Inkrementelle Synchronisation', style: Theme.of(context).textTheme.titleLarge),
      const Text('Push sendet Änderungen, Pull lädt Änderungen seit dem Cursor.'),
      TextField(controller: cursor, decoration: const InputDecoration(labelText: 'Manueller Pull-Cursor (Test)'), keyboardType: TextInputType.number),
      OutlinedButton(onPressed: busy ? null : () => run(() async { final r = await client.pull(scope.text.trim(), int.parse(cursor.text)); output = const JsonEncoder.withIndent('  ').convert(r); if (mounted) cursor.text = '${r['nextCursor']}'; final count = (r['changes'] as List).length; status = 'Pull: $count Änderungen empfangen${r['hasMore'] == true ? ' – weitere verfügbar' : ''}'; }), child: const Text('Pull – Änderungen abrufen')),
      OutlinedButton(onPressed: busy ? null : () => setState(() { pushRecord.text = 'test-${newId()}'; pushRevision.text = '0'; }), child: const Text('Neuen Testdatensatz vorbereiten')),
      OutlinedButton(onPressed: busy ? null : () => run(() async {
        final rows = await client.readScope(scope.text.trim());
        if (!context.mounted) return;
        final choices = rows.where((e) => e['collection'] == 'test' && e['deleted'] != true).toList();
        final selected = await showDialog<dynamic>(context: context, builder: (context) => SimpleDialog(title: const Text('Datensatz auswählen'), children: [for (final e in choices) SimpleDialogOption(onPressed: () => Navigator.pop(context,e), child: Text('${e['recordId']} – Revision ${e['revision']}'))]));
        if (selected != null && mounted) { pushRecord.text = '${selected['recordId']}'; pushRevision.text = '${selected['revision']}'; pushValue.text = '${selected['payload']['value'] ?? ''}'; }
        status = choices.isEmpty ? 'Keine Testdatensätze vorhanden' : 'Datensätze geladen';
      }), child: const Text('Bestehenden Datensatz auswählen')),
      TextField(controller: pushRecord, enabled: !busy, decoration: const InputDecoration(labelText: 'Push-Datensatz-ID')),
      TextField(controller: pushRevision, enabled: !busy, decoration: const InputDecoration(labelText: 'Push-Basisrevision'), keyboardType: TextInputType.number),
      TextField(controller: pushValue, enabled: !busy, decoration: const InputDecoration(labelText: 'Push-Testwert')),
      OutlinedButton(onPressed: busy ? null : queueChange, child: const Text('Änderung zur Liste hinzufügen')),
      Text('${pending.length} vorbereitete Änderungen'),
      for (final e in pending) Text('${e['recordId']}: ${e['payload']['value']} (Rev. ${e['baseRevision']})'),
      OutlinedButton(onPressed: busy || pending.isEmpty ? null : () => setState(pending.clear), child: const Text('Liste leeren')),
      FilledButton(onPressed: busy || pending.isEmpty ? null : () => run(() async { await send(pending); pending.clear(); }), child: const Text('Push – Liste senden')),
      OutlinedButton(onPressed: busy || lastPush == null ? null : () => run(() => send(lastPush!)), child: const Text('Letzten Push identisch wiederholen')),
      OutlinedButton(onPressed: busy ? null : () => setState(() => expert = !expert), child: Text(expert ? 'Expertenmodus schließen' : 'Expertenmodus (JSON)')),
      if (expert) ...[
        TextField(controller: batch, enabled: !busy, maxLines: 5, decoration: const InputDecoration(labelText: 'Push-Änderungen (JSON-Array)')),
        OutlinedButton(onPressed: busy ? null : () => run(() async { final items = (jsonDecode(batch.text) as List).map((e) => Map<String,dynamic>.from(e as Map)).toList(); await send(items); }), child: const Text('JSON-Push senden')),
      ],
      ],
      if (output.isNotEmpty) SelectableText(output),
    ],
    if (busy) const LinearProgressIndicator(),
  ])));
}
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}
class _ScanPageState extends State<ScanPage> {
  bool done = false;
  @override
  Widget build(BuildContext context) => Scaffold(appBar: AppBar(title: const Text('Hub-QR-Code scannen')), body: SafeArea(child: MobileScanner(onDetect: (capture) { if (done || capture.barcodes.isEmpty) return; final raw = capture.barcodes.first.rawValue; if (raw == null) return; done = true; Navigator.pop(context, raw); })));
}
