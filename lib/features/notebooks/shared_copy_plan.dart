import '../../core/page_origin.dart';

/// Snapshot of only the explicitly selected, presently copy-authorized pages.
/// No URLs, access tokens or data are written to disk by this class.
class SharedCopyPlan {
  SharedCopyPlan._(this.shareId, this.author, this.date, this.pages);

  static const maxPages = 20;
  static const maxBytes = 80 * 1024 * 1024;

  factory SharedCopyPlan.fromManifest(
    String shareId,
    Map manifest,
    Set<String> selected,
  ) {
    if (manifest['id'] != shareId ||
        manifest['allow_copy'] != true ||
        manifest['is_mine'] != false) {
      throw StateError('Übernahme nicht freigegeben');
    }
    if (selected.isEmpty || selected.length > maxPages) {
      throw StateError('Bitte 1 bis $maxPages Seiten auswählen');
    }
    final available = (manifest['pages'] as List)
        .map((r) => Map<String, dynamic>.from(r as Map))
        .where((r) => selected.contains(r['page_id']))
        .toList();
    if (available.length != selected.length ||
        available.map((p) => p['page_id']).toSet().length != selected.length) {
      throw StateError('Ausgewählte Seiten wurden inzwischen geändert');
    }
    final plan = SharedCopyPlan._(
      shareId,
      manifest['author_name'] as String,
      manifest['note_date'] as String,
      available,
    );
    for (final page in available) {
      plan.originFor(page);
      if (page['storage_path'] is! String ||
          (page['storage_path'] as String).isEmpty) {
        throw const FormatException('Bildpfad fehlt');
      }
    }
    return plan;
  }

  final String shareId, author, date;
  final List<Map<String, dynamic>> pages;

  PageOrigin originFor(Map page) => PageOrigin(
    sourcePageId: page['page_id'] as String,
    author: author,
    sourceDate: date,
  );

  void verifyUnchanged(Map manifest) {
    final current = SharedCopyPlan.fromManifest(
      shareId,
      manifest,
      pages.map((p) => p['page_id'] as String).toSet(),
    );
    if (current.date != date || current.author != author) {
      throw StateError('Freigabedaten wurden inzwischen geändert');
    }
    for (var i = 0; i < pages.length; i++) {
      if (current.pages[i]['page_id'] != pages[i]['page_id'] ||
          current.pages[i]['storage_path'] != pages[i]['storage_path']) {
        throw StateError('Freigabe wurde inzwischen geändert');
      }
    }
  }
}
