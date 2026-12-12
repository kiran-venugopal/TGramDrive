# TGramDrive Architecture Reference

This document summarizes the runtime architecture, state management, database schema, platform bridges, and sync/streaming pipelines observed in `lib/` and `web/`.

---

## 1. Application Lifecycle & Routing

Entrypoint: `lib/main.dart` initializes `WidgetsFlutterBinding`, attempts `MediaKit.ensureInitialized()` (catching headless test failures), and mounts `ProviderScope(child: TGramDriveApp())`.

`TGramDriveApp` (`lib/app/app.dart`) eagerly watches `shareHandlerProvider` and `appLinkHandlerProvider` so cold-start intents buffer before the workspace mounts, then routes declaratively from Riverpod state:

1. `settings.biometricLockEnabled && settings.isLocked` → `BiometricLockScreen` (`lib/ui/screens/biometric_lock_screen.dart`)
2. `auth.step != AuthStep.ready` → `LoginScreen` (`lib/ui/screens/login_screen.dart`)
3. `!workspace.initialized` → loading indicator
4. `!workspace.onboardingCompleted` → `ChannelSelectionScreen` (`lib/ui/screens/channel_selection_screen.dart`)
5. Otherwise → `WorkspaceScreen` (`lib/ui/screens/workspace_screen.dart`)

---

## 2. State Management (`lib/app/router/app_providers.dart`)

- **`settingsProvider` (`SettingsController`):** Loads/persists theme preset (`TGramThemePreset.system | darkSlate | amoled`), biometric lock (disabled on Web), cache limit (`500`–`51200` MB, default `2048`), Wi-Fi-only upload flag, parallel worker toggle, and `TelegramConfig` in `SecureStore`.
- **`authProvider` (`AuthController`):** Calls `createPlatformTelegramGateway()` on boot. If `null` (missing `libtdjson` on native), emits `AuthStep.error`. Listens to `gateway.authStream`; on `AuthStep.ready`, upserts `SecureAccountRecord` and calls `workspaceProvider.notifier.attachSession(...)`.
- **`workspaceProvider` (`WorkspaceController`):** Owns per-user `LocalDatabase`, `SavedMessagesSync`, `ChannelIndexer`, `StreamServerAdapter`, and `AppCacheManager`.

---

## 3. MTProto Gateways (`lib/data/tdlib/`)

All Telegram operations go through the abstract `TelegramGateway` interface (`lib/data/tdlib/telegram_gateway.dart`):

| Implementation | Platform | Transport |
| :--- | :--- | :--- |
| `TdlibTelegramGateway` | iOS, Android, macOS, Windows, Linux | Dart FFI (`TdlibFfi.tryLoad()`) to `libtdjson`; `td_receive` runs in a background `Isolate` |
| `TdwebTelegramGateway` | Web | `dart:js_interop` calls to `window.TGramWebBridge` (`web/tgram_bridge.js` → `web/tdlib/tdweb.js` WASM) |
| `DemoTelegramGateway` | Tests | In-memory simulated Telegram account, channels, messages, and file chunks |

### Key Gateway Responsibilities
- Auth flow: `initialize`, `submitPhoneNumber`, `requestQrCodeLogin`, `submitVerificationCode`, `submitTwoFactorPassword`, `logOut`.
- Discovery & Indexing: `fetchAvailableChannels()`, `fetchChannelHistory(chatId, fromMessageId, limit: 100)`.
- Saved Messages Sync: `findSavedMessagesIndex()`, `upsertSavedMessagesIndex()`, `checkMessageExists()`.
- Transfers & Streaming: `uploadDocument()`, `uploadBytes()`, `downloadToPath()`, `downloadBytes()`, `readFileChunk(offset, count)`, `deleteMessages()`.
- Errors: `MissingTelegramMessageException` (`MESSAGE_ID_INVALID`) and `FloodWaitException` (`lib/core/utils/flood_wait.dart`).

---

## 4. Local-First SQLite Database (`lib/data/db/`)

`LocalDatabase` (`lib/data/db/local_database.dart`) opens per-user storage via conditional `db_opener.dart`:
- **Native (`db_opener_native.dart`):** `<appSupportDir>/accounts/<userId>/tgramdrive_local.db` with `PRAGMA journal_mode = WAL;`.
- **Web (`db_opener_web.dart`):** Loads `web/sqlite3.wasm` and mounts `IndexedDbFileSystem` (`tgramdrive_db_<userId>`).

Common pragmas: `PRAGMA foreign_keys = ON;`, `PRAGMA busy_timeout = 5000;`.

### Tables (`lib/data/db/schema.dart`, schema version `1`)
- `sync_meta`: key-value metadata (`schema_version`, `revision`, `base_revision`, `device_id`, `cloud_sync_enabled`, `onboarding_completed`, `saved_msg_index_id`, `updated_at`).
- `mounted_sources`: selected Telegram Chats/Channels/Supergroups/Saved Messages (`chat_id`, `source_type`, `can_post`, `can_delete`, `last_indexed_msg_id`, `is_active`).
- `fs_nodes`: virtual folders and file nodes (`id` UUIDv7, `parent_id`, `source_chat_id`, `name`, `is_folder`, `mime_type`, `size_bytes`, `sha256`, `is_starred`, `is_offline_pinned`, `is_trashed`, `trashed_at`, `is_missing_on_telegram`, `note`, `created_at`, `updated_at`).
- `backing_messages`: maps `node_id` → `(chat_id, message_id, telegram_file_id)`.
- `tags` & `node_tags`: custom color tags attached to nodes.
- `local_cache_entries`: tracks cached preview / offline-pinned files (`node_id`, `local_path`, `size_bytes`, `last_accessed_at`, `is_pinned`).
- `fs_nodes_fts`: `FTS5` virtual table (`tokenize='unicode61'`) indexing `name`, `note`, and `tags_text`.

---

## 5. Sync & Channel Indexing (`lib/data/sync/`)

### `SavedMessagesSync` (`lib/data/sync/saved_messages_sync.dart`)
- Stores a gzipped JSON snapshot (`tgramdrive_index.v1.db.gz`) containing `mounted_sources`, `fs_nodes`, `backing_messages`, `tags`, and `node_tags` in Telegram **Saved Messages** via `upsertSavedMessagesIndex` (`editMessageMedia` in-place when `saved_msg_index_id` is known).
- **Debouncing:** Local mutations call `markDirty()`, scheduling a push after `3s` debounce or `15s` max wait.
- **Consent Gate:** Disabled until `allowAndEnableCloudSync()` is called; `useLocalCacheOnly()` keeps `SyncMode.localOnly`.
- **Missing Index Resilience:** On startup, `initializeAndVerify()` checks `checkMessageExists()` and `findSavedMessagesIndex()`. If deleted remotely, switches to `SyncMode.missingRemoteIndex` without deleting local SQLite rows, exposing `restoreToSavedMessages()`.
- **Merge Strategy (`LocalDatabase.mergeCompressedSnapshot`):** Inserts folders before files, resolves `id` collisions via `updated_at` Last-Write-Wins, renames colliding root/sibling folders to `<name> (Conflict Copy)`, and rebuilds `fs_nodes_fts`.

### `ChannelIndexer` (`lib/data/sync/channel_indexer.dart`)
- Pages channel history in batches of `100` messages (up to `50` pages per pass).
- On `FloodWaitException`, surfaces `floodWaitSeconds` in `IndexerProgress` and awaits `fw.backoffDuration` before retrying.

---

## 6. Byte-Range Streaming & LRU Cache (`lib/data/streaming/`)

- **Native (`RangeStreamServer`):** Binds `127.0.0.1:<ephemeral_port>` (`HttpServer`), responds to `Range: bytes=start-end` with HTTP `206 Partial Content` (`Accept-Ranges: bytes`, `Content-Range`) by reading `512 KB` chunks via `gateway.readFileChunk(...)`. Serves directly from disk if `localCachedPath` exists.
- **Web (`WebStreamServerAdapter` + `web/stream_sw.js` + `web/tgram_bridge.js`):** Registers stream metadata with the Service Worker and returns `/tgram_stream/<nodeId>`. The Service Worker intercepts fetches, converts `Range` headers (capped to `1 MB` windows) into `MessageChannel` requests (`tgram_read_chunk`) handled by `readChunkViaTdweb()` (`4096`-byte aligned `downloadFile` + `readFilePart`). Falls back to `downloadBytes()` + `URL.createObjectURL` if the Service Worker is not yet active.
- **LRU Cache (`CacheManager` on native, `WebAppCacheManager` on Web):**
  - Native stores files under `<cacheDir>/offline_pinned/` or `<cacheDir>/lru_preview/`.
  - Web stores byte arrays in IndexedDB (`tgramdrive_web_cache` / `blobs` store, keyed `u<userId>_<nodeId>`).
  - `evictIfNeeded()` evicts oldest unpinned entries (`is_pinned = 0`) when total unpinned bytes exceed `maxCacheBytes` (`500 MB – 50 GB`, default `2 GB`).
  - `clearUnpinnedCache()` deletes only unpinned entries, keeping offline-pinned files intact.

---

## 7. Deep Links, OS Sharing & Security

- **App Links (`lib/data/sharing/app_link_handler.dart`):** Supports `tgramdrive://` and `https://tgramdrive.app/` for `root`/`folders`/`home`, `folder/<id>`, `file/<id>`, `section/<name>`, `settings`, `search?q=...`, and `upload`. Buffers links arriving before UI attachment (`consumePendingLinks()`).
- **OS Share Sheet (`lib/data/sharing/share_handler*.dart`):** Handles incoming Android `ACTION_SEND` / `ACTION_SEND_MULTIPLE` (via `MainActivity.kt` method channel `com.tgramdrive/share`) and iOS/macOS file shares with cold-start buffering (`consumePendingFiles()`), plus outgoing `share_plus` / Web Share / browser download exports.
- **Security (`lib/core/security/`):** `SecureStore` wraps `FlutterSecureStorage` (or `MemorySecretStore` in tests) for per-account records and settings; `BiometricService` wraps `local_auth`.
