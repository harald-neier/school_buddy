import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

Uint8List compressPage(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Bildformat nicht unterstützt');
  var page = img.bakeOrientation(decoded);
  if (page.width > 2400 || page.height > 2400) {
    page = img.copyResize(page, width: page.width >= page.height ? 2400 : null,
        height: page.height > page.width ? 2400 : null, interpolation: img.Interpolation.average);
  }
  return img.encodeJpg(page, quality: 90);
}

class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key, required this.client});
  final SupabaseClient client;
  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  late final String owner = widget.client.auth.currentUser!.id;
  String? path;
  Uint8List? prepared, downloaded;
  int originalSize = 0;
  bool busy = false;
  String message = 'Wähle ein Testbild. Es wird nicht mit deinen Schulheften verknüpft.';
  Future<void> run(Future<void> Function() action) async {
    if (busy) return;
    setState(() { busy = true; message = 'Bitte warten …'; });
    try {
      if (widget.client.auth.currentUser?.id != owner) throw StateError('Konto gewechselt');
      await action();
    } catch (e) {
      if (mounted) setState(() => message = 'Vorgang fehlgeschlagen: $e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Cloud-Bildspeicher testen')),
    body: Center(child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 520), child: ListView(padding: const EdgeInsets.all(24), children: [
      Text(message),
      if (busy) const LinearProgressIndicator(),
      OutlinedButton(onPressed: busy || path != null ? null : () => run(() async {
        final file = await ImagePicker().pickImage(source: ImageSource.gallery);
        if (file == null) { if (mounted) setState(() => message = 'Keine Datei gewählt.'); return; }
        if (await file.length() > 25 * 1024 * 1024) throw const FormatException('Bild zu groß (max. 25 MB)');
        final bytes = await file.readAsBytes();
        final jpeg = await compute(compressPage, bytes);
        if (mounted) setState(() { prepared = jpeg; originalSize = bytes.length; downloaded = null; message = 'Bild vorbereitet.'; });
      }), child: const Text('Testbild auswählen')),
      if (prepared != null) ...[
        Text('Original: ${(originalSize / 1024).round()} KB · JPEG: ${(prepared!.length / 1024).round()} KB'),
        Image.memory(prepared!, height: 200, fit: BoxFit.contain),
      ],
      FilledButton(onPressed: busy || prepared == null ? null : () => run(() async {
        path ??= '$owner/test/${const Uuid().v4()}.jpg';
        await widget.client.storage.from('notebook-pages').uploadBinary(path!, prepared!, fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true));
        if (mounted) setState(() => message = 'Upload erfolgreich.');
      }), child: const Text('Hochladen / erneut versuchen')),
      OutlinedButton(onPressed: busy || path == null ? null : () => run(() async {
        final bytes = await widget.client.storage.from('notebook-pages').download(path!);
        final equal = listEquals(bytes, prepared);
        if (mounted) setState(() { downloaded = bytes; message = equal ? 'Download erfolgreich – Bilddaten identisch.' : 'Download weicht vom Upload ab.'; });
      }), child: const Text('Herunterladen und vergleichen')),
      if (downloaded != null) Image.memory(downloaded!, height: 200, fit: BoxFit.contain),
      OutlinedButton(onPressed: busy || path == null ? null : () => run(() async {
        await widget.client.storage.from('notebook-pages').remove([path!]);
        if (mounted) setState(() { path = null; downloaded = null; message = 'Testbild gelöscht.'; });
      }), child: const Text('Testbild aus Cloud löschen')),
      if (path != null) SelectableText(path!),
      const Text('Bitte Testbild vor dem Verlassen löschen. Keine automatische Synchronisierung.'),
    ]))),
  );
}
