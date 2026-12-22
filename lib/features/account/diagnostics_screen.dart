import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import '../../core/diagnostics.dart';

class DiagnosticsScreen extends StatefulWidget {
  const DiagnosticsScreen({super.key, required this.owner});
  final String owner;
  @override State<DiagnosticsScreen> createState() => _DiagnosticsScreenState();
}
class _DiagnosticsScreenState extends State<DiagnosticsScreen> {
  late Future<List<String>> rows = Diagnostics.read(widget.owner);
  void reload() => setState(() => rows = Diagnostics.read(widget.owner));
  @override Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Diagnose'), actions: [IconButton(onPressed: reload, icon: const Icon(Icons.refresh))]),
    body: FutureBuilder<List<String>>(future: rows, builder: (context, snapshot) {
      if (snapshot.hasError) return const Center(child: Text('Protokoll konnte nicht gelesen werden.'));
      if (!snapshot.hasData) return const Center(child: CircularProgressIndicator());
      final entries = snapshot.data!;
      return ListView(padding: const EdgeInsets.all(16), children: [
        Text('${entries.length} / 100 lokale Fehlereinträge'),
        const Text('Keine Mitschriftinhalte oder Zugangsdaten. Nur technische Fehlercodes und interne Quellcodepositionen.'),
        Wrap(spacing: 8, children: [
          OutlinedButton(onPressed: entries.isEmpty ? null : () async { await Clipboard.setData(ClipboardData(text: entries.join('\n\n'))); }, child: const Text('Kopieren')),
          OutlinedButton(onPressed: entries.isEmpty ? null : () async { await Diagnostics.clear(widget.owner); if (mounted) reload(); }, child: const Text('Leeren')),
        ]),
        for (final entry in entries) Card(child: Padding(padding: const EdgeInsets.all(12), child: SelectableText(entry))),
      ]);
    }),
  );
}
