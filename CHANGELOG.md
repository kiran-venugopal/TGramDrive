# Changelog

All notable changes to **TGramDrive** will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.5] - 2027-01-01

### Added
- Interactive multi-item name conflict resolution dialog (`NameConflictDialog`) across cloud sync merges, uploads, and batch moves, plus inline duplicate validation in folder creation and rename dialogs.
- Logged-in Telegram user profile picture loading and display (`UserProfileAvatar`) across the top bar, account menu sheet, and Settings screen with initials fallback.
- Background file reference preservation and automatic cross-source relinking (`telegram_unique_id`, `sha256`, or `(name, size)`) when unmounting a source and re-discovering the same file from another source.

### Fixed
- Fixed unmounting mounted Telegram chats/channels so inactive source state (`is_active = 0` + `updated_at`) persists across Saved Messages sync and `ChannelIndexer` cancels in-flight scans immediately.
- Ensured cloud-synced Saved Messages index lookup prioritizes the latest server history/search state on app startup and resume (`AppLifecycleListener`).
- Fixed scrolled mobile top bar so menu and profile buttons float over scrolling content without a black background bar and taps pass cleanly through the transparent area between buttons.
- Fixed SQLite schema migration order for `idx_backing_messages_unique` on existing databases and `ListTile` `Material` ancestor ink-splash assertions.
- Fixed local file uploads reporting `0` byte sizes (including Android SAF `content://` picks) and streamed live TDLib upload progress across Files, Media Gallery, and Search views.
- Fixed Flutter Hot Restart `td.binlog` lock errors by rebinding `_TdlibReceiveDispatcher` via `IsolateNameServer` and closing orphaned TDLib clients before initialization.

## [1.0.4] - 2026-12-23

### Added
- Desktop camera capture dialog and mobile camera capture integration for uploading photos and videos.

### Fixed
- Prevented slow/large uploads from falling back to temporary local TDLib `message_id`s on commit timeout, skipped pending/failed outgoing messages (`sending_state != null`) during channel indexing, and improved cross-device snapshot merge deduplication for `copyReference` and chained duplicate tag remaps.
- Deduplicated cross-device auto-indexed files while preserving intentional virtual copies and offline pins, and cleared pending sync revision counters accurately after sync.
- Serialized per-file TDLib downloads and retried transient cancellations during video streaming.
- Hardened loopback `RangeStreamServer`, Web streaming Service Worker, Android/iOS share intents, secret storage, and snapshot merge sanitization.

## [1.0.3] - 2026-12-21

### Fixed
- Added automatic TDLib `inputDocument` schema fallback for `editMessageMedia` and `sendMessage` uploads (`InputFile is not specified` on TDLib `1.8.71` / Linux `master`), while preserving flat `inputMessageDocument` compatibility for Android (`1.8.15`).

## [1.0.2] - 2026-12-21

### Added
- Live sync status subtitle, **Sync Now** button, and error visibility in **Settings → Sync index to Saved Messages**.
- Detailed `AppLogger` entries for every Saved Messages sync attempt and TDLib upload/edit response.

### Fixed
- Kept Cloud Sync enabled across transient errors/rate-limits instead of flipping the toggle OFF.
- Used lightweight `checkMessageExists()` before pushes, queued edits arriving during an active push, used fresh per-upload temp directories for `tgramdrive_index.v1.db.gz`, and buffered early `updateMessageSendSucceeded` commits.

## [1.0.1] - 2026-12-20

### Added
- In-app diagnostic error log capture (`AppLogger`) with **Export Logs** and **Copy Logs** actions in Settings and the Login error banner.
- Local/CI macOS `libtdjson.dylib` bundling (`macos/bundle_tdlib.sh`).

### Fixed
- macOS Keychain `-34018` crash on ad-hoc signed builds (`MacOsOptions(usesDataProtectionKeychain: false)` + resilient local fallback store).
- TDLib `1.8.x` compatibility (`Parameters aren't specified` nested fallback), single process-wide `td_receive` isolate dispatcher, and surfaced login initialization errors.
- Updated Linux release TDLib build from `v1.8.0` to `master` to prevent `UPDATE_APP_TO_LOGIN`.
- Updated native app display/product names to `TGramDrive` across macOS, iOS, Linux, and Windows.

### Added
- In-app diagnostic error log capture (`AppLogger`) with **Export Logs** and **Copy Logs** actions in Settings and the Login error banner.
- Local/CI macOS `libtdjson.dylib` bundling (`macos/bundle_tdlib.sh`).

### Fixed
- macOS Keychain `-34018` crash on ad-hoc signed builds (`MacOsOptions(usesDataProtectionKeychain: false)` + resilient local fallback store).
- TDLib `1.8.x` compatibility (`Parameters aren't specified` nested fallback), single process-wide `td_receive` isolate dispatcher, and surfaced login initialization errors.
- Updated Linux release TDLib build from `v1.8.0` to `master` to prevent `UPDATE_APP_TO_LOGIN`.
- Updated native app display/product names to `TGramDrive` across macOS, iOS, Linux, and Windows.

## [1.0.0] - 2026-12-20

### Added
- Automated GitHub Releases workflow with SHA-256 checksums and categorized release notes.
- Android split APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`) and universal APK distribution via GitHub Releases.
- Bundled TDLib native libraries (`libtdjson`) in macOS and Linux release archives.
- In-app version display and GitHub Releases update checker in Settings.
