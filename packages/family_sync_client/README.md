# Family Sync Client

Embed the package via a local path or a Git dependency with path `packages/family_sync_client` and ref `v0.2.2` after the tag exists. Use `FamilySyncClient(appId: 'kuechenzauber')` and `FamilySyncSettingsPage(client: client)` for setup. Call `await client.initialize()` before headless use, then `await client.check()` and `await client.hasAccess()`. Serialize calls on each instance. Pair each app separately; use legacyStorage only in the existing test app. Forget removes local credentials only; revoke on the Hub separately.

Android host apps need INTERNET, CAMERA, ACCESS_NETWORK_STATE and CHANGE_WIFI_MULTICAST_STATE permissions (see reference manifest). iOS configuration and testing are deferred. TLS uses the QR certificate SHA-256 pin and no trusted roots; do not disable pin checking. No synchronization engine yet. Server permissions are enforced by the Hub, not by the client appId alone.
