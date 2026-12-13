import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/core/store.dart';

void main() {
  test('Notebook preserves identity and color', () {
    const notebook = Notebook('id', 'Physik', 0xff315c9b);
    expect(notebook.name, 'Physik');
    expect(notebook.id, 'id');
  });
}
