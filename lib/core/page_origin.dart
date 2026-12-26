import 'dart:typed_data';

/// A personal copy's immutable attribution. No token, foreign storage path,
/// email address, or connection to the author's private notebook is stored.
class PageOrigin {
  PageOrigin({
    required String sourcePageId,
    required this.author,
    required this.sourceDate,
  }) : sourcePageId = sourcePageId.toLowerCase() {
    if (!_uuid.hasMatch(this.sourcePageId) ||
        author.trim().isEmpty ||
        author.runes.length > 80 ||
        !_validDay(sourceDate)) {
      throw const FormatException('Ungültige Herkunft');
    }
  }

  factory PageOrigin.fromJson(Map raw) => PageOrigin(
    sourcePageId: raw['source_page_id'] as String,
    author: raw['author'] as String,
    sourceDate: raw['source_date'] as String,
  );

  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  );

  static bool _validDay(String value) {
    final date = DateTime.tryParse(value);
    return date != null && date.toIso8601String().substring(0, 10) == value;
  }

  final String sourcePageId;
  final String author;
  final String sourceDate;

  Map<String, String> toJson() => {
    'source_page_id': sourcePageId,
    'author': author,
    'source_date': sourceDate,
  };
}

class SharedPageDraft {
  const SharedPageDraft(this.bytes, this.origin);
  final Uint8List bytes;
  final PageOrigin origin;
}
