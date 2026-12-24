import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:school_buddy/features/notebooks/page_editor.dart';

void main() {
  Uint8List sample(int width, int height) {
    final image = img.Image(width: width, height: height);
    for (var y = 0; y < height; y++) {
      for (var x = 0; x < width; x++) {
        image.setPixelRgb(x, y, y < height ~/ 2 ? 200 : 10, 50, 0);
      }
    }
    return img.encodePng(image);
  }

  test('Unchanged page retains exact input bytes', () {
    final bytes = sample(45, 99);
    expect(
      renderPageEdit(PageEditRequest(bytes, 0, 0, 0, 0, 0, [])).single,
      same(bytes),
    );
  });

  test('Horizontal split retains every pixel row, including odd height', () {
    final bytes = sample(45, 99);
    final parts = renderPageEdit(PageEditRequest(bytes, 0, 0, 0, 0, 0, [.4]));
    final top = img.decodeJpg(parts[0])!, bottom = img.decodeJpg(parts[1])!;
    expect([top.width, bottom.width], [45, 45]);
    expect([top.height, bottom.height], [40, 59]);
    expect(top.getPixel(10, 10).r, greaterThan(150));
    expect(bottom.getPixel(10, 45).r, lessThan(50));
  });

  test('Three cuts produce four parts without overlap', () {
    final parts = renderPageEdit(
      PageEditRequest(sample(100, 103), 0, 0, 0, 0, 0, [.25, .5, .75]),
    );
    expect(parts.map((p) => img.decodeJpg(p)!.height), [26, 26, 25, 26]);
  });

  test('Rotation precedes crop and split', () {
    final parts = renderPageEdit(
      PageEditRequest(sample(100, 200), 1, .1, .1, .1, .1, [.5]),
    );
    for (final p in parts) {
      final image = img.decodeJpg(p)!;
      expect(image.width, 160);
      expect(image.height, 40);
    }
  });

  test('Degenerate cut or invalid image is rejected', () {
    expect(
      () => renderPageEdit(PageEditRequest(sample(8, 8), 0, 0, 0, 0, 0, [.01])),
      throwsFormatException,
    );
    expect(
      () => renderPageEdit(PageEditRequest(Uint8List(3), 1, 0, 0, 0, 0, [])),
      throwsFormatException,
    );
  });
}
