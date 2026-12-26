import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

class PreparedPage {
  const PreparedPage(this.bytes, this.format, this.originalFormat,
      this.originalWidth, this.originalHeight, this.width, this.height,
      this.orientation, this.reason);
  final Uint8List bytes;
  final String format, originalFormat, reason;
  final int originalWidth, originalHeight, width, height, orientation;
  String get extension => format == 'JPEG' ? 'jpg' : format.toLowerCase();
  String get mimeType => 'image/${format.toLowerCase()}';
}

PreparedPage compressPage(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Bildformat nicht unterstützt');
  final orientation = decoded.exif.imageIfd.orientation ?? 1;
  final originalFormat = bytes.length >= 3 && bytes[0] == 255 &&
      bytes[1] == 216 && bytes[2] == 255 ? 'JPEG'
      : bytes.length >= 8 && listEquals(bytes.sublist(0, 8),
          [137, 80, 78, 71, 13, 10, 26, 10]) ? 'PNG'
      : bytes.length >= 12 && String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
          String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP' ? 'WebP' : 'Anderes';
  const limit = 20 * 1024 * 1024;
  // Small originals are already economical; preserve their resolution and bytes.
  final supported = originalFormat != 'Anderes';
  final small = bytes.length <= 512 * 1024;
  final needsResize = decoded.width > 2400 || decoded.height > 2400;
  if (supported && orientation == 1 && small) {
    return PreparedPage(bytes, originalFormat, originalFormat, decoded.width,
        decoded.height, decoded.width, decoded.height, orientation,
        'Kleines Original unverändert übernommen.');
  }
  var page = img.bakeOrientation(decoded);
  if (page.width > 2400 || page.height > 2400) {
    page = img.copyResize(page, width: page.width >= page.height ? 2400 : null,
        height: page.height > page.width ? 2400 : null,
        interpolation: img.Interpolation.average);
  }
  var result = img.encodeJpg(page, quality: 90);
  var quality = 90;
  for (final q in [85, 80]) {
    if (result.length <= bytes.length && result.length <= 512 * 1024) break;
    final candidate = img.encodeJpg(page, quality: q);
    if (candidate.length < result.length) { result = candidate; quality = q; }
  }
  if (supported && orientation == 1 && bytes.length <= limit &&
      bytes.length <= result.length) {
    return PreparedPage(bytes, originalFormat, originalFormat, decoded.width,
        decoded.height, decoded.width, decoded.height, orientation,
        'Original ist kleiner als die Neukodierung.');
  }
  if (result.length > limit) {
    throw const FormatException('Bild überschreitet das Cloud-Limit von 20 MB');
  }
  final reasons = [if (!supported) 'Format konvertiert',
    if (orientation != 1) 'Ausrichtung korrigiert',
    if (needsResize) 'Auflösung reduziert', 'JPEG-Qualität $quality %'];
  return PreparedPage(result, 'JPEG', originalFormat, decoded.width,
      decoded.height, page.width, page.height, orientation, reasons.join(' · '));
}

/// Received pages are already cloud-ready. Validate their bytes without
/// recompressing them, so an imported copy can sync without further loss.
PreparedPage prepareCopiedPage(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > 20 * 1024 * 1024) {
    throw const FormatException('Ungültige Bildgröße');
  }
  final format = bytes.length >= 3 && bytes[0] == 255 && bytes[1] == 216 && bytes[2] == 255
      ? 'JPEG'
      : bytes.length >= 8 && listEquals(bytes.sublist(0, 8), [137, 80, 78, 71, 13, 10, 26, 10])
      ? 'PNG'
      : bytes.length >= 12 && String.fromCharCodes(bytes.sublist(0, 4)) == 'RIFF' &&
          String.fromCharCodes(bytes.sublist(8, 12)) == 'WEBP'
      ? 'WebP' : null;
  if (format == null) throw const FormatException('Bildformat nicht unterstützt');
  final decoded = img.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Bild kann nicht dekodiert werden');
  return PreparedPage(bytes, format, format, decoded.width, decoded.height,
      decoded.width, decoded.height, decoded.exif.imageIfd.orientation ?? 1,
      'Übernommene Seite unverändert gespeichert.');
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
  PreparedPage? prepared;
  Uint8List? downloaded;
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
        final page = await compute(compressPage, bytes);
        if (mounted) setState(() { prepared = page; originalSize = bytes.length; downloaded = null; message = 'Bild vorbereitet.'; });
      }), child: const Text('Testbild auswählen')),
      if (prepared != null) ...[
        Text('Original: ${(originalSize / 1024).round()} KB · ${prepared!.format}: ${(prepared!.bytes.length / 1024).round()} KB'),
        Text(prepared!.bytes.length <= originalSize
            ? 'Speicherersparnis: ${((1 - prepared!.bytes.length / originalSize) * 100).toStringAsFixed(1)} %'
            : 'Datei benötigt ${((prepared!.bytes.length / originalSize - 1) * 100).toStringAsFixed(1)} % mehr Speicher.'),
        Text('Original: ${prepared!.originalFormat} · ${prepared!.originalWidth} × ${prepared!.originalHeight} px · EXIF ${prepared!.orientation}'),
        Text('Cloud: ${prepared!.width} × ${prepared!.height} px · ${prepared!.reason}'),
        Image.memory(prepared!.bytes, height: 200, fit: BoxFit.contain),
      ],
      FilledButton(onPressed: busy || prepared == null ? null : () => run(() async {
        path ??= '$owner/test/${const Uuid().v4()}.${prepared!.extension}';
        await widget.client.storage.from('notebook-pages').uploadBinary(path!, prepared!.bytes, fileOptions: FileOptions(contentType: prepared!.mimeType, upsert: true));
        if (mounted) setState(() => message = 'Upload erfolgreich.');
      }), child: const Text('Hochladen / erneut versuchen')),
      OutlinedButton(onPressed: busy || path == null ? null : () => run(() async {
        final bytes = await widget.client.storage.from('notebook-pages').download(path!);
        final equal = listEquals(bytes, prepared?.bytes);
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
