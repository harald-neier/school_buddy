import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

import '../../core/store.dart';

/// The preview uses the same EXIF-corrected coordinate system as the full
/// resolution render. No changes are written until the caller saves.
class EditorImage {
  const EditorImage(this.bytes, this.width, this.height);
  final Uint8List bytes;
  final int width, height;
}

img.Image _decode(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null)
    throw const FormatException('Bildformat nicht unterstützt');
  return img.bakeOrientation(decoded);
}

EditorImage editorPreview(Uint8List bytes) {
  var image = _decode(bytes);
  if (image.width > 1200 || image.height > 1200) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? 1200 : null,
      height: image.height > image.width ? 1200 : null,
    );
  }
  return EditorImage(
    img.encodeJpg(image, quality: 85),
    image.width,
    image.height,
  );
}

class PageEditRequest {
  const PageEditRequest(
    this.bytes,
    this.turns,
    this.left,
    this.top,
    this.right,
    this.bottom,
    this.cuts,
  );
  final Uint8List bytes;
  final int turns;
  final double left, top, right, bottom;
  final List<double> cuts;
}

/// Rotation, then crop, then split. All boundaries are in the rotated image.
/// Adjacent sections share exactly the same pixel boundary (no missing rows).
List<Uint8List> renderPageEdit(PageEditRequest request) {
  if (request.turns % 4 == 0 &&
      request.left == 0 &&
      request.right == 0 &&
      request.top == 0 &&
      request.bottom == 0 &&
      request.cuts.isEmpty) {
    return [request.bytes];
  }
  var image = _decode(request.bytes);
  if (request.turns % 4 != 0) {
    image = img.copyRotate(image, angle: (request.turns % 4) * 90);
  }
  final x = (image.width * request.left).round();
  final y = (image.height * request.top).round();
  final right = (image.width * (1 - request.right)).round();
  final bottom = (image.height * (1 - request.bottom)).round();
  if (x < 0 ||
      y < 0 ||
      right > image.width ||
      bottom > image.height ||
      right <= x ||
      bottom <= y) {
    throw const FormatException('Der Bildausschnitt ist zu klein.');
  }
  final height = bottom - y;
  final boundaries = [
    0,
    ...request.cuts.map((cut) => (height * cut).round()),
    height,
  ];
  final result = <Uint8List>[];
  for (var i = 0; i < boundaries.length - 1; i++) {
    final start = boundaries[i], end = boundaries[i + 1];
    if (start < 0 || end > height || end <= start) {
      throw const FormatException(
        'Die Trennlinien liegen zu dicht beieinander.',
      );
    }
    final part = img.copyCrop(
      image,
      x: x,
      y: y + start,
      width: right - x,
      height: end - start,
    );
    var bytes = img.encodeJpg(part, quality: 95);
    if (bytes.length > 20 * 1024 * 1024)
      bytes = img.encodeJpg(part, quality: 85);
    if (bytes.length > 20 * 1024 * 1024) {
      throw const FormatException(
        'Bild zu groß (max. 20 MB). Bitte weiter zuschneiden.',
      );
    }
    result.add(bytes);
  }
  return result;
}

String pageDateLabel(String day) {
  final d = DateTime.tryParse(day);
  if (d == null) return day;
  const weekdays = ['Mo', 'Di', 'Mi', 'Do', 'Fr', 'Sa', 'So'];
  return '${weekdays[d.weekday - 1]}, ${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
}

Future<String?> pickPageDate(BuildContext context, String current) async {
  final now = DateTime.now();
  final date = DateTime.tryParse(current) ?? now;
  final picked = await showDatePicker(
    context: context,
    initialDate: date,
    firstDate: DateTime(math.min(2000, date.year)),
    lastDate: DateTime(math.max(2100, date.year), 12, 31),
  );
  return picked?.toIso8601String().substring(0, 10);
}

class PageEditor extends StatefulWidget {
  const PageEditor({super.key, required this.bytes, required this.date});
  final Uint8List bytes;
  final String date;
  @override
  State<PageEditor> createState() => _PageEditorState();
}

class _PageEditorState extends State<PageEditor> {
  late final Future<EditorImage> preview = compute(editorPreview, widget.bytes);
  int turns = 0;
  double left = 0, top = 0, right = 0, bottom = 0;
  final cuts = <double>[];
  int? dragging;
  bool busy = false;
  bool crop = false;

  void rotate(int n) => setState(() {
    turns = (turns + n) % 4;
    // Rotate first: margins and lines refer to the displayed orientation.
    left = top = right = bottom = 0;
    cuts.clear();
  });

  void addCut() => setState(() {
    if (cuts.length >= 3) return;
    final edges = [0.0, ...cuts, 1.0];
    var widest = 0;
    for (var i = 1; i < edges.length - 1; i++) {
      if (edges[i + 1] - edges[i] > edges[widest + 1] - edges[widest])
        widest = i;
    }
    cuts.insert(widest, (edges[widest] + edges[widest + 1]) / 2);
  });

  void moveCut(int i, double value) {
    final min = i == 0 ? 0.05 : cuts[i - 1] + 0.05;
    final max = i == cuts.length - 1 ? 0.95 : cuts[i + 1] - 0.05;
    if (min <= max) setState(() => cuts[i] = value.clamp(min, max).toDouble());
  }

  Future<void> next() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final unchanged =
          turns == 0 &&
          left == 0 &&
          top == 0 &&
          right == 0 &&
          bottom == 0 &&
          cuts.isEmpty;
      final result = unchanged
          ? [widget.bytes]
          : await compute(
              renderPageEdit,
              PageEditRequest(
                widget.bytes,
                turns,
                left,
                top,
                right,
                bottom,
                List.of(cuts),
              ),
            );
      if (!mounted) return;
      final parts = await Navigator.push<List<PageDraft>>(
        context,
        MaterialPageRoute(
          builder: (_) => _PartsPreview(images: result, date: widget.date),
        ),
      );
      if (mounted && parts != null) Navigator.pop(context, parts);
    } catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Bild konnte nicht bearbeitet werden: $e')),
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget margin(String label, double value, ValueChanged<double> onChanged) =>
      Row(
        children: [
          SizedBox(width: 56, child: Text(label)),
          Expanded(
            child: Slider(
              value: value,
              max: 0.45,
              divisions: 45,
              onChanged: busy ? null : onChanged,
            ),
          ),
          SizedBox(width: 42, child: Text('${(value * 100).round()} %')),
        ],
      );

  Widget imageView(EditorImage image) => LayoutBuilder(
    builder: (context, c) {
      final aspect = turns.isOdd
          ? image.height / image.width
          : image.width / image.height;
      final width = math.min(c.maxWidth, c.maxHeight * aspect);
      final height = width / aspect;
      double fraction(double y) => (y / height - top) / (1 - top - bottom);
      return Center(
        child: SizedBox(
          width: width,
          height: height,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: busy || cuts.isEmpty
                ? null
                : (details) {
                    final f = fraction(details.localPosition.dy);
                    var nearest = 0;
                    for (var i = 1; i < cuts.length; i++) {
                      if ((f - cuts[i]).abs() < (f - cuts[nearest]).abs())
                        nearest = i;
                    }
                    dragging = nearest;
                    moveCut(nearest, f);
                  },
            onVerticalDragUpdate: busy || cuts.isEmpty
                ? null
                : (details) {
                    if (dragging != null)
                      moveCut(dragging!, fraction(details.localPosition.dy));
                  },
            onVerticalDragEnd: (_) => dragging = null,
            onVerticalDragCancel: () => dragging = null,
            child: Stack(
              fit: StackFit.expand,
              children: [
                RotatedBox(
                  quarterTurns: turns,
                  child: Image.memory(image.bytes, fit: BoxFit.fill),
                ),
                IgnorePointer(
                  child: CustomPaint(
                    painter: _EditOverlay(
                      left,
                      top,
                      right,
                      bottom,
                      List.of(cuts),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Seite bearbeiten')),
    body: FutureBuilder<EditorImage>(
      future: preview,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return Center(
            child: Text('Bild konnte nicht geöffnet werden: ${snapshot.error}'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        return SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => Column(
              children: [
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: imageView(snapshot.data!),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: constraints.maxHeight * 0.42,
                  ),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            IconButton(
                              tooltip: '90° nach links drehen',
                              onPressed: busy ? null : () => rotate(-1),
                              icon: const Icon(Icons.rotate_left),
                            ),
                            IconButton(
                              tooltip: '90° nach rechts drehen',
                              onPressed: busy ? null : () => rotate(1),
                              icon: const Icon(Icons.rotate_right),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy
                                  ? null
                                  : () => setState(() => crop = !crop),
                              icon: const Icon(Icons.crop),
                              label: Text(
                                crop ? 'Zuschnitt schließen' : 'Zuschneiden',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy || cuts.length >= 3
                                  ? null
                                  : addCut,
                              icon: const Icon(Icons.content_cut),
                              label: Text(
                                cuts.isEmpty ? 'Teilen' : 'Trennlinie +',
                              ),
                            ),
                            IconButton(
                              tooltip: 'Bearbeitung zurücksetzen',
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                      turns = 0;
                                      left = top = right = bottom = 0;
                                      cuts.clear();
                                      crop = false;
                                    }),
                              icon: const Icon(Icons.undo),
                            ),
                          ],
                        ),
                        if (cuts.isNotEmpty || left + top + right + bottom > 0)
                          const Text(
                            'Drehen setzt Zuschnitt und Trennlinien zurück.',
                          ),
                        if (crop) ...[
                          margin(
                            'Links',
                            left,
                            (v) => setState(() => left = v),
                          ),
                          margin(
                            'Rechts',
                            right,
                            (v) => setState(() => right = v),
                          ),
                          margin('Oben', top, (v) => setState(() => top = v)),
                          margin(
                            'Unten',
                            bottom,
                            (v) => setState(() => bottom = v),
                          ),
                        ],
                        if (cuts.isNotEmpty) ...[
                          Text(
                            '${cuts.length + 1} Teile – Trennlinien im Bild verschieben',
                          ),
                          for (var i = 0; i < cuts.length; i++)
                            Row(
                              children: [
                                Text('${i + 1}'),
                                Expanded(
                                  child: Slider(
                                    value: cuts[i],
                                    onChanged: busy
                                        ? null
                                        : (v) => moveCut(i, v),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Trennlinie entfernen',
                                  onPressed: busy
                                      ? null
                                      : () => setState(() => cuts.removeAt(i)),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (busy) const LinearProgressIndicator(),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: FilledButton.icon(
                    onPressed: busy ? null : next,
                    icon: const Icon(Icons.arrow_forward),
                    label: const Text('Vorschau & Datum'),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );
}

class _EditOverlay extends CustomPainter {
  const _EditOverlay(this.left, this.top, this.right, this.bottom, this.cuts);
  final double left, top, right, bottom;
  final List<double> cuts;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Rect.fromLTRB(
      size.width * left,
      size.height * top,
      size.width * (1 - right),
      size.height * (1 - bottom),
    );
    final shade = Paint()..color = const Color(0x99000000);
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, rect.top), shade);
    canvas.drawRect(
      Rect.fromLTRB(0, rect.bottom, size.width, size.height),
      shade,
    );
    canvas.drawRect(Rect.fromLTRB(0, rect.top, rect.left, rect.bottom), shade);
    canvas.drawRect(
      Rect.fromLTRB(rect.right, rect.top, size.width, rect.bottom),
      shade,
    );
    final line = Paint()
      ..color = const Color(0xff00a6ff)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;
    if (left + top + right + bottom > 0) canvas.drawRect(rect, line);
    for (final cut in cuts) {
      final y = rect.top + rect.height * cut;
      canvas.drawLine(
        Offset(rect.left, y),
        Offset(rect.right, y),
        Paint()
          ..color = Colors.white
          ..strokeWidth = 5,
      );
      canvas.drawLine(Offset(rect.left, y), Offset(rect.right, y), line);
      canvas.drawCircle(
        Offset(rect.center.dx, y),
        8,
        Paint()..color = const Color(0xff00a6ff),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _EditOverlay oldDelegate) => true;
}

/// A preview-only selection. Discarding a fragment never changes the
/// rendered images or their date assignments, so it is reversible.
class PagePartSelection {
  PagePartSelection(this.images, String date)
    : dates = List.filled(images.length, date);
  final List<Uint8List> images;
  final List<String> dates;
  final _discarded = <int>{};

  bool isDiscarded(int index) => _discarded.contains(index);
  int get keptCount => images.length - _discarded.length;
  void discard(int index) => _discarded.add(index);
  void restore(int index) => _discarded.remove(index);

  List<PageDraft> get drafts => [
    for (var i = 0; i < images.length; i++)
      if (!isDiscarded(i)) PageDraft(images[i], dates[i]),
  ];
}

class _PartsPreview extends StatefulWidget {
  const _PartsPreview({required this.images, required this.date});
  final List<Uint8List> images;
  final String date;
  @override
  State<_PartsPreview> createState() => _PartsPreviewState();
}

class _PartsPreviewState extends State<_PartsPreview> {
  late final selection = PagePartSelection(widget.images, widget.date);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Vorschau & Zuordnung')),
    body: ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: widget.images.length,
      itemBuilder: (context, i) {
        final title = widget.images.length == 1 ? 'Seite' : 'Teil ${i + 1}';
        if (selection.isDiscarded(i)) {
          return Card(
            child: ListTile(
              leading: const Icon(Icons.delete_outline),
              title: Text('$title entfernt'),
              subtitle: Text(pageDateLabel(selection.dates[i])),
              trailing: IconButton(
                tooltip: '$title wiederherstellen',
                icon: const Icon(Icons.undo),
                onPressed: () => setState(() => selection.restore(i)),
              ),
            ),
          );
        }
        return Card(
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(title, textAlign: TextAlign.center)),
                    if (widget.images.length > 1)
                      IconButton(
                        tooltip: '$title entfernen',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => setState(() => selection.discard(i)),
                      ),
                  ],
                ),
                SizedBox(
                  height: 220,
                  width: double.infinity,
                  child: Image.memory(
                    widget.images[i],
                    fit: BoxFit.contain,
                    cacheWidth: 1000,
                  ),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.calendar_today),
                  label: Text(pageDateLabel(selection.dates[i])),
                  onPressed: () async {
                    final d = await pickPageDate(context, selection.dates[i]);
                    if (d != null && mounted) {
                      setState(() => selection.dates[i] = d);
                    }
                  },
                ),
              ],
            ),
          ),
        );
      },
    ),
    bottomNavigationBar: SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              selection.keptCount == 0
                  ? 'Bitte mindestens einen Teil behalten oder wiederherstellen.'
                  : 'Die verbleibenden Teile werden im gleichen Schulheft beim gewählten Datum abgelegt.',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: selection.keptCount == 0
                  ? null
                  : () => Navigator.pop(context, selection.drafts),
              child: Text(
                widget.images.length == 1
                    ? 'Übernehmen'
                    : '${selection.keptCount} von ${widget.images.length} Teilen übernehmen',
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
