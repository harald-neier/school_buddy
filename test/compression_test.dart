import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:school_buddy/features/storage/storage_screen.dart';

void main() {
  test('Suitable JPEG never grows', () {
    final source = img.Image(width: 320, height: 240);
    for (var y = 0; y < source.height; y++) {
      for (var x = 0; x < source.width; x++) {
        final v = (x * 17 + y * 31) % 256;
        source.setPixelRgb(x, y, v, v, v);
      }
    }
    final bytes = img.encodeJpg(source, quality: 35);
    final result = compressPage(bytes).bytes;
    expect(result.length, lessThanOrEqualTo(bytes.length));
    expect(img.decodeJpg(result)!.width, 320);
    if (result.length == bytes.length) expect(result, orderedEquals(bytes));
  });
  test('Small high resolution JPEG is retained', () {
    final bytes = img.encodeJpg(img.Image(width: 2600, height: 100));
    final result = compressPage(bytes);
    expect(result.bytes, orderedEquals(bytes));
    expect(result.width, 2600);
  });
  test('Small PNG is retained with correct MIME', () {
    final bytes = img.encodePng(img.Image(width: 32, height: 32));
    final result = compressPage(bytes);
    expect(result.bytes, orderedEquals(bytes));
    expect(result.mimeType, 'image/png');
    expect(result.extension, 'png');
  });
  test('Copied PNG and JPEG are preserved byte-for-byte', () {
    final image = img.Image(width: 32, height: 24);
    for (final bytes in [img.encodePng(image), img.encodeJpg(image)]) {
      final result = prepareCopiedPage(bytes);
      expect(result.bytes, orderedEquals(bytes));
      expect(result.width, 32);
      expect(result.height, 24);
    }
    expect(
      () => prepareCopiedPage(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });
  test('Invalid image is rejected', () {
    expect(
      () => compressPage(Uint8List.fromList([1, 2, 3])),
      throwsFormatException,
    );
  });
}
