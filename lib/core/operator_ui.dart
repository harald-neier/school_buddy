/// Controls the availability of the operator screens in the current client.
/// The server still checks authorisation for every admin operation.
bool canOpenOperatorUi({
  required bool android,
  required bool localAdminBuild,
  required bool playStoreBuild,
  required bool administrator,
  required bool blocked,
  required bool offline,
}) =>
    !playStoreBuild &&
    (!android || localAdminBuild) &&
    administrator &&
    !blocked &&
    !offline;
