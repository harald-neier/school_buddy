import 'dart:typed_data';
import 'dart:html' as html;
Future<void> downloadQr(Uint8List bytes, String name) async {
  final url = html.Url.createObjectUrlFromBlob(html.Blob([bytes], 'image/png'));
  try { final anchor = html.AnchorElement(href: url); anchor.download = name; anchor.click(); }
  finally { html.Url.revokeObjectUrl(url); }
}
