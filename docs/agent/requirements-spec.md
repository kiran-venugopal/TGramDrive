# TGramDrive Requirements Specification (Reconstructed from Codebase)

> **Status Note:** No standalone PRD file existed in this repository (neither in the working tree nor in git history). This specification was converted into an agent-readable reference directly from the `FR-*` requirement annotations, schema contracts, tests, and implemented behavior in `lib/` and `test/`.

---

## FR-1: Authentication & Account Tiers

| ID | Requirement | Code Anchor |
| :--- | :--- | :--- |
| **FR-1.1** | Authenticate directly with Telegram via MTProto (phone + OTP, Two-Step Verification password, and QR code login) without a custom backend. | `lib/data/tdlib/telegram_gateway.dart`, `lib/ui/screens/login_screen.dart` |
| **FR-1.2** | Isolate local SQLite databases and OS secure-storage secrets per Telegram `user_id`. | `lib/data/db/db_opener_native.dart`, `lib/data/db/db_opener_web.dart`, `lib/core/security/secure_store.dart` |
| **FR-1.3** | Detect Telegram Premium status and enforce single-file upload limits: **2,000 MiB** (Standard, 1,024-char caption) vs **4,000 MiB** (Premium, 4,096-char caption). | `lib/data/models/auth_state.dart` (`TelegramUser.maxSingleFileBytes`, `tierLabel`, `maxCaptionLength`) |
| **FR-1.4** | Support optional Biometric App Lock on native platforms (`local_auth`) blocking workspace access until unlocked. | `lib/core/security/biometric_service.dart`, `lib/ui/screens/biometric_lock_screen.dart` |

---

## FR-2: Source Channels & Sync Consent

| ID | Requirement | Code Anchor |
| :--- | :--- | :--- |
| **FR-2.1** | Fetch user's Saved Messages, Channels, and Supergroups during onboarding/settings with read/write (`can_post`, `can_delete`) capability detection and bulk selection controls (`Select all`, `Deselect all`, `Writable` filter). | `lib/data/tdlib/telegram_gateway.dart`, `lib/ui/screens/channel_selection_screen.dart` |
| **FR-2.2** | Present an explicit consent modal (`SyncPermissionCard`) before writing `tgramdrive_index.v1.db.gz` to Saved Messages, offering **Allow & Enable Cloud Sync** or **Use Local Cache Only**. | `lib/ui/widgets/sync_permission_modal.dart`, `lib/data/sync/saved_messages_sync.dart` |

---

## FR-3: Indexing, Cloud Snapshot Sync & Conflict Resolution

| ID | Requirement | Code Anchor |
| :--- | :--- | :--- |
| **FR-3.1** | Persist the virtual filesystem locally in SQLite (native WAL + `busy_timeout = 5000`; Web `sqlite3.wasm` + IndexedDB VFS) with time-ordered **UUIDv7** identifiers. | `lib/data/db/local_database.dart`, `lib/data/db/schema.dart`, `lib/core/utils/formatters.dart` |
| **FR-3.2** | Scan mounted source channels incrementally in pages of **100 messages** (`maxPagesPerPass = 50`), yielding between pages and honoring `FLOOD_WAIT_X` backoff. | `lib/data/sync/channel_indexer.dart`, `lib/core/utils/flood_wait.dart` |
| **FR-3.3** | Export snapshot (`tgramdrive_index.v1.db.gz`) on debounced schedule (`3s` debounce / `15s` max wait) and update Saved Messages in-place via `editMessageMedia`. | `lib/data/sync/saved_messages_sync.dart`, `lib/data/db/local_database.dart` |
| **FR-3.4 (Scenario A)** | If the Saved Messages index file is deleted externally, retain all local SQLite data, switch to `SyncMode.missingRemoteIndex`, and surface a **Restore Sync File** banner CTA. | `lib/data/sync/saved_messages_sync.dart`, `lib/ui/widgets/status_banner.dart` |
| **FR-3.4 (Scenario C)** | Merge remote snapshots with node-level Last-Write-Wins (`updated_at`) and preserve colliding folders as `<Name> (Conflict Copy)`. | `lib/data/db/local_database.dart` (`mergeCompressedSnapshot`) |

---

## FR-4: Virtual Filesystem, Transfers & OS Sharing

| ID | Requirement | Code Anchor |
| :--- | :--- | :--- |
| **FR-4.1 – FR-4.2** | Create, rename, star, annotate (`note`), and organize virtual folders/files across sections (`My Folders`, `All Files`, `Starred`, `Recent`, `Offline`, `Trash`, `Sources`). | `lib/data/db/local_database.dart`, `lib/data/models/fs_node.dart` |
| **FR-4.3** | Perform **O(1)** batch folder/file moves inside a single atomic SQLite transaction (`parent_id` update). | `lib/data/db/local_database.dart` (`moveNodes`) |
| **FR-4.4** | Support **Copy / Reference**: duplicate a virtual file entry pointing to the same Telegram `backing_messages` record without re-uploading bytes. | `lib/data/db/local_database.dart` (`copyReference`) |
| **FR-4.5** | Soft-delete items to Trash (`is_trashed = 1`) with Restore support; delete backing Telegram messages only when emptying Trash (where `can_delete` applies). | `lib/data/db/local_database.dart`, `lib/data/tdlib/telegram_gateway.dart` |
| **FR-4.6** | Upload files as **uncompressed Telegram Documents** (`disable_content_type_detection: true`) via desktop drag-and-drop, file picker, or share intents. | `lib/data/tdlib/telegram_gateway.dart`, `web/tgram_bridge.js` |
| **FR-4.7** | Buffer incoming OS Share Sheet files (`ACTION_SEND` / `ACTION_SEND_MULTIPLE` / Open-In) and deep links (`tgramdrive://`, `https://tgramdrive.app/`) across cold start, lock, login, and onboarding, then prompt for destination folder (including Root or inline folder creation) and support outgoing share/save exports. | `lib/data/sharing/share_handler*.dart`, `lib/data/sharing/app_link_handler.dart`, `lib/ui/widgets/upload_destination_dialog.dart` |

---

## FR-5: Search, Filtering & Tags

| ID | Requirement | Code Anchor |
| :--- | :--- | :--- |
| **FR-5.1** | Provide fast prefix-matched **FTS5** (`unicode61`) full-text search across file/folder `name`, `note`, and `tags_text`. | `lib/data/db/schema.dart`, `lib/data/db/local_database.dart` (`searchNodes`) |
| **FR-5.2** | Combine FTS5 queries with multi-faceted filters: source channel(s), offline-pinned only, starred only, file category, and size brackets (`<10MB`, `10–100MB`, `100MB–1GB`, `>1GB`). | `lib/data/db/local_database.dart`, `lib/data/models/fs_node.dart` |
| **FR-5.3** | Create/delete custom colored tags and attach/detach tags on nodes, updating FTS5 entries automatically. | `lib/data/db/local_database.dart`, `lib/ui/widgets/tag_manager_sheet.dart` |

---

## FR-6: Media Preview, Streaming & Bounded LRU Cache

| ID | Requirement | Code Anchor |
| :--- | :--- | :--- |
| **FR-6.1** | Provide built-in previews for video/audio (`media_kit`), PDF (`pdfrx`), images, and text/code files with sibling navigation. | `lib/ui/screens/preview_screen.dart` |
| **FR-6.2** | Stream audio/video via HTTP `206 Partial Content` byte-range requests translated to TDLib chunk reads (`RangeStreamServer` on `127.0.0.1:<ephemeral_port>` for native; `stream_sw.js` Service Worker on `/tgram_stream/<nodeId>` for Web). | `lib/data/streaming/range_stream_server.dart`, `lib/data/streaming/stream_server_web.dart`, `web/stream_sw.js` |
| **FR-6.3** | Maintain a configurable bounded LRU preview cache (**500 MB – 50 GB**, default **2 GB**) that evicts oldest unpinned entries while protecting all **offline-pinned** files during both LRU eviction and one-click **Clear Cache**. | `lib/data/streaming/cache_manager.dart`, `lib/data/streaming/cache_manager_web.dart`, `lib/ui/screens/settings_screen.dart` |
