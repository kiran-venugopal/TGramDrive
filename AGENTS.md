---
description: Workspace rules, architecture invariants, and dev commands for TGramDrive (Flutter + TDLib + SQLite).
---

# TGramDrive Agent Guide

TGramDrive is a **zero-backend, local-first Flutter application** targeting **iOS, Android, macOS, Windows, Linux, and Web**. It uses Telegram as cloud storage via direct MTProto (`TDLib` FFI on native, `tdweb.js` WASM on Web) and a local-first SQLite index (`WAL` + `FTS5` on native, `sqlite3.wasm` + IndexedDB VFS on Web).

> **Note on legacy artifacts:** Do not follow `.agent/skills/react-refactoring/SKILL.md` — it is a leftover from an earlier React/Express version of this repository that has been replaced by Flutter.

## Reference Documentation

Read these on demand before making architectural or cross-platform changes:

- [Architecture Guide](docs/agent/architecture.md) — module layout, native/web conditional bridges, SQLite schema, sync, and streaming.
- [Requirements Specification (Reconstructed PRD)](docs/agent/requirements-spec.md) — `FR-*` requirements and behavioral contracts derived from codebase annotations.

## Core Invariants (Must Never Break)

1. **Zero Custom Backend:** Never introduce an external app server or third-party cloud database. All persistence is local SQLite + OS secure storage + Telegram MTProto.
2. **Permission-Gated Saved Messages Sync:** Never upload or edit `tgramdrive_index.v1.db.gz` in Saved Messages until the user explicitly grants consent (`Allow & Enable Cloud Sync`). Local-only mode must remain fully functional.
3. **Resilience to Missing Remote Index:** If `tgramdrive_index.v1.db.gz` is deleted from Saved Messages, preserve all local SQLite data and transition sync state to `SyncMode.missingRemoteIndex` with a restore path (`restoreToSavedMessages()`).
4. **Per-Account Isolation:** Isolate SQLite databases (`userId`) and `SecureStore` secrets (`tgramdrive.account.<userId>.*`) per Telegram user ID.
5. **Conditional Native/Web Compilation:** Any code importing `dart:io`, `dart:ffi`, `HttpServer`, or `dart:js_interop` must stay behind conditional imports (`if (dart.library.js_interop)`). All new `TelegramGateway`, cache, stream, or database capabilities must support both native and web (plus `DemoTelegramGateway` for tests).
6. **Non-Blocking TDLib Event Loop:** Keep `td_receive` inside the dedicated background isolate in `TdlibTelegramGateway`; never block the Flutter UI isolate.
7. **Rate-Limit Safety:** Surface and respect `FLOOD_WAIT_X` (`FloodWaitException`) in `ChannelIndexer` and `SavedMessagesSync`.
8. **Offline-Pinned Cache Protection:** LRU cache eviction and `clearUnpinnedCache()` must never delete `is_pinned = 1` entries.
9. **UUIDv7 & Conflict-Safe Merge:** Generate node/tag IDs with `Formatters.newUuidV7()`. Preserve colliding folder names during snapshot merge with ` (Conflict Copy)`.

## Directory Map

| Path | Responsibility |
| :--- | :--- |
| `lib/app/` | `TGramDriveApp`, Riverpod providers (`SettingsController`, `AuthController`, `WorkspaceController`), themes |
| `lib/core/` | `TelegramConfig`, conditional `platform_bridge`, `BiometricService`, `SecureStore`, `FloodWaitException`, `Formatters` |
| `lib/data/db/` | `DbSchema`, `LocalDatabase` (CRUD, FTS5 search, snapshot export/merge), native/web `db_opener` |
| `lib/data/models/` | Immutable data models (`AuthState`, `FsNode`, `SourceChannel`, `SyncStatus`, `TagItem`, `TransferTask`) |
| `lib/data/tdlib/` | `TelegramGateway` interface, `TdlibFfi`, `TdlibTelegramGateway`, `TdwebTelegramGateway`, `DemoTelegramGateway` |
| `lib/data/sync/` | `SavedMessagesSync` (3s debounce / 15s max wait) and `ChannelIndexer` (100-msg pages) |
| `lib/data/streaming/` | `RangeStreamServer` (native HTTP 206), `WebStreamServerAdapter` + `web/stream_sw.js`, `CacheManager` / `WebAppCacheManager` |
| `lib/data/sharing/` | `ShareHandler` (OS Share Sheet + cold-start queue) and `AppLinkHandler` (`tgramdrive://`, `https://tgramdrive.app`) |
| `lib/ui/` | Responsive desktop/mobile screens and dialogs |
| `web/` | `index.html`, `tgram_bridge.js`, `stream_sw.js`, `sqlite3.wasm`, `tdlib/tdweb.js` |
| `test/` | Unit and widget tests |

## Verification Commands

Run after any Dart/Flutter code change:

```bash
flutter analyze --no-fatal-infos
flutter test
```

- When testing auth, sync, streaming, or sharing without native `libtdjson`, inject `DemoTelegramGateway` and `SecureStore(MemorySecretStore())` via Riverpod overrides (see `test/core_and_sync_test.dart`, `test/app_links_and_sharing_test.dart`, `test/widget_test.dart`).
- Avoid claiming tests pass unless run cleanly after the final edit; if a specific widget test fails due to pre-existing layout overflow, report the exact scope.
