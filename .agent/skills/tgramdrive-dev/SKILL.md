---
name: tgramdrive-dev
description: >-
  Use this skill when modifying TGramDrive's TDLib gateways, SQLite schema/sync,
  streaming/cache adapters, or platform bridges across native (FFI) and Web (WASM).
---

# TGramDrive Cross-Platform Development Workflow

Follow this checklist whenever changing core data, sync, streaming, or platform-specific code in TGramDrive.

## 1. Adding or Modifying `TelegramGateway` Capabilities

Update all four files in lockstep so native, Web, and tests remain consistent:

1. Interface: [lib/data/tdlib/telegram_gateway.dart](../../../lib/data/tdlib/telegram_gateway.dart)
2. Native FFI: [lib/data/tdlib/tdlib_telegram_gateway.dart](../../../lib/data/tdlib/tdlib_telegram_gateway.dart) (keep `td_receive` inside the background `Isolate`)
3. Web WASM: [lib/data/tdlib/tdweb_telegram_gateway.dart](../../../lib/data/tdlib/tdweb_telegram_gateway.dart) and [web/tgram_bridge.js](../../../web/tgram_bridge.js)
4. Test double: [lib/data/tdlib/demo_telegram_gateway.dart](../../../lib/data/tdlib/demo_telegram_gateway.dart)

Always surface `FLOOD_WAIT_X` errors as `FloodWaitException` (`FloodWaitException.parseSeconds`) and missing messages as `MissingTelegramMessageException`.

## 2. Modifying SQLite Schema or Sync Snapshots

When altering tables or columns in [lib/data/db/schema.dart](../../../lib/data/db/schema.dart):

1. Add idempotent migration logic in `LocalDatabase._configureAndMigrate()` ([lib/data/db/local_database.dart](../../../lib/data/db/local_database.dart)).
2. Keep `exportCompressedSnapshot()` and `mergeCompressedSnapshot()` backwards-compatible with `tgramdrive_index.v1.db.gz`, preserving `(Conflict Copy)` collision handling and calling `rebuildFtsIndex()` after merge.
3. Update `fs_nodes_fts` whenever `name`, `note`, or `tags` change.
4. Ensure any new mutation triggers `bumpRevision()` and `SavedMessagesSync.markDirty()` where cloud-synced.

## 3. Native vs. Web Platform Bridges

Keep platform-specific imports isolated behind conditional exports:

```dart
import 'foo_native.dart'
    if (dart.library.js_interop) 'foo_web.dart' as impl;
```

Check `lib/core/platform/platform_bridge.dart`, `lib/data/db/db_opener.dart`, `lib/data/streaming/stream_server.dart`, `lib/data/streaming/cache_manager_api.dart`, and `lib/data/sharing/share_handler.dart` before adding new `dart:io`, `dart:ffi`, or `dart:js_interop` imports.

## 4. Verification

Run static analysis and the test suite (using `DemoTelegramGateway` and `MemorySecretStore`):

```bash
flutter analyze --no-fatal-infos
flutter test
```
