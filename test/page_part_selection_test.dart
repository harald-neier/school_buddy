import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/features/notebooks/page_editor.dart';

void main() {
  test(
    'Discarded fragment is not saved; remaining dates and order stay intact',
    () {
      final parts = [
        for (var i = 1; i <= 3; i++) Uint8List.fromList([i]),
      ];
      final selection = PagePartSelection(parts, '2026-12-21');
      selection.dates[1] = '2026-12-22';
      selection.dates[2] = '2026-12-23';
      selection.discard(1);
      expect(selection.keptCount, 2);
      expect(selection.drafts.map((p) => p.bytes.first), [1, 3]);
      expect(selection.drafts.map((p) => p.date), ['2026-12-21', '2026-12-23']);
      selection.restore(1);
      expect(selection.keptCount, 3);
      expect(selection.drafts[1].bytes, same(parts[1]));
      expect(selection.drafts[1].date, '2026-12-22');
    },
  );

  test(
    'Discard all then restore one; no empty draft may be submitted by the UI',
    () {
      final parts = [
        Uint8List.fromList([1]),
        Uint8List.fromList([2]),
      ];
      final selection = PagePartSelection(parts, '2026-12-21');
      selection.discard(0);
      selection.discard(1);
      selection.discard(1);
      expect(selection.keptCount, 0);
      expect(selection.drafts, isEmpty);
      selection.restore(1);
      expect(selection.keptCount, 1);
      expect(selection.drafts.single.bytes, same(parts[1]));
    },
  );
}
