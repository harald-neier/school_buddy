import 'package:family_sync_client/family_sync_client.dart';
import 'package:flutter_test/flutter_test.dart';
void main() {
  test('permissions use exact app IDs', () {
    const result = HubConnection('voc_wizard,kuechenzauber');
    expect(result.allows('voc_wizard'), isTrue);
    expect(result.allows('voc'), isFalse);
    expect(result.allows('kuehlschrank'), isFalse);
  });
  test('invalid app ID is rejected', () {
    expect(() => FamilySyncClient(appId: '../invalid'), throwsArgumentError);
  });
}
