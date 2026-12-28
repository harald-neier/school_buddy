import 'package:flutter_test/flutter_test.dart';
import 'package:school_buddy/core/operator_ui.dart';

bool canOpen({
  bool android = true,
  bool localAdmin = false,
  bool playStore = false,
  bool administrator = true,
  bool blocked = false,
  bool offline = false,
}) => canOpenOperatorUi(
  android: android,
  localAdminBuild: localAdmin,
  playStoreBuild: playStore,
  administrator: administrator,
  blocked: blocked,
  offline: offline,
);

void main() {
  test('Play Store build excludes operator screens, even for an administrator', () {
    expect(canOpen(playStore: true), isFalse);
    expect(canOpen(playStore: true, localAdmin: true), isFalse);
  });

  test('Android without the explicit local-admin opt-in is a student client', () {
    expect(canOpen(), isFalse);
  });

  test('local Android opt-in and web/desktop keep authorised administration', () {
    expect(canOpen(localAdmin: true), isTrue);
    expect(canOpen(android: false), isTrue);
  });

  test('operator screen policy never grants a non-admin, blocked or offline user access', () {
    expect(canOpen(localAdmin: true, administrator: false), isFalse);
    expect(canOpen(localAdmin: true, blocked: true), isFalse);
    expect(canOpen(localAdmin: true, offline: true), isFalse);
    expect(canOpen(android: false, administrator: false), isFalse);
    expect(canOpen(android: false, blocked: true), isFalse);
    expect(canOpen(android: false, offline: true), isFalse);
  });
}
