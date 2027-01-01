# TGramDrive

Zero-backend, local-first Telegram-backed virtual file manager built with **Flutter** for **iOS, Android, macOS, Windows, Linux, and Web**.

TGramDrive connects directly to Telegram data centers via MTProto (`TDLib` over Dart FFI on native platforms, `tdweb.js` WASM on Web) and stores your virtual folder tree, full-text index, tags, and notes in a local **SQLite** database (`WAL` + `FTS5` on native, `sqlite3.wasm` + IndexedDB VFS on Web).

<img width="2688" height="1530" alt="Gemini_Generated_Image_4a2d6ffbaf5fb565-clean" src="https://github.com/user-attachments/assets/ed74f94c-223e-42a0-9789-54367b324cb4" />
<img width="2688" height="1530" alt="Gemini_Generated_Image_4a2d6ffbaf5fb565 (2)-clean" src="https://github.com/user-attachments/assets/6a73d838-b374-4582-9756-bf9d394a4cfe" />
<img width="2688" height="1530" alt="Gemini_Generated_Image_4a2d6ffbaf5fb565 (1)-clean" src="https://github.com/user-attachments/assets/cc67a1e3-9b37-4dd5-b2bc-d4ebb67b4058" />


---

## Features & Architecture Highlights

- **Direct MTProto (`lib/data/tdlib/`):**
  - **Native (`TdlibTelegramGateway`):** Binds to `libtdjson` via Dart FFI (`td_create_client_id`, `td_send`, `td_receive`, `td_execute`) with `td_receive` running in a dedicated background isolate.
  - **Web (`TdwebTelegramGateway`):** Bridges to `web/tdlib/tdweb.js` WASM via `dart:js_interop` and `web/tgram_bridge.js`.
  - Supports phone + OTP, Two-Step Verification (2FA), QR code login, and automatic **2,000 MiB** (Standard) vs **4,000 MiB** (Telegram Premium) single-file tier detection.
- **Local-First SQLite (`lib/data/db/`):**
  - Per-account isolated database (`accounts/<userId>/tgramdrive_local.db` on native; `tgramdrive_db_<userId>` IndexedDB VFS on Web).
  - Native WAL mode (`busy_timeout = 5000`), `FTS5` (`unicode61`) full-text search across file names, notes, and custom tags, O(1) virtual folder moves, virtual copy references, and Trash/Restore.
- **Permission-Gated Saved Messages Sync (`lib/data/sync/`):**
  - Explicitly prompts before writing `tgramdrive_index.v1.db.gz` to **Saved Messages** (`Allow & Enable Cloud Sync` vs `Use Local Cache Only`).
  - Debounces index mutations (`3s` debounce / `15s` max wait) and edits the index message in-place (`editMessageMedia`).
  - Conflict-safe merge uses node-level Last-Write-Wins (`updated_at`) and preserves colliding folders as `<Name> (Conflict Copy)`.
  - If the index file is deleted from Saved Messages, the app continues operating from local SQLite and shows a **Restore Sync File** banner.
- **Rate-Limit-Safe Channel Indexer (`ChannelIndexer`):**
  - Incrementally scans mounted Channels, Supergroups, and Saved Messages in pages of 100 messages with automatic `FLOOD_WAIT_X` backoff.
- **Byte-Range Streaming & Bounded LRU Cache (`lib/data/streaming/`):**
  - **Native (`RangeStreamServer`):** Loopback HTTP server (`127.0.0.1:<ephemeral_port>`) translating `Range: bytes=start-end` into TDLib chunk reads for instant video/audio scrubbing (`media_kit`).
  - **Web (`WebStreamServerAdapter` + `web/stream_sw.js`):** Service Worker serving HTTP `206 Partial Content` responses under `/tgram_stream/<nodeId>` (with blob fallback while activating).
  - Bounded LRU preview cache (`500 MB – 50 GB`, default `2 GB`) stored on disk (native) or IndexedDB (Web) that preserves offline-pinned files when clearing or evicting cache.
- **Native OS Integrations:**
  - Desktop drag-and-drop (`desktop_drop`) and keyboard shortcuts (`Cmd/Ctrl+F`, `Cmd/Ctrl+N`, `F2`, `Delete`, `Space`, `Backspace`).
  - Incoming Android `ACTION_SEND` / `ACTION_SEND_MULTIPLE` & iOS/macOS Share Sheet targets (`lib/data/sharing/share_handler.dart`) with cold-start buffering.
  - Deep links / App Links (`tgramdrive://...` and `https://tgramdrive.app/...`) via `AppLinkHandler`.
  - Biometric App Lock (`local_auth`) and OS-backed credential storage (`flutter_secure_storage`).

---

## Project Structure

```text
lib/
├── main.dart                  # Entrypoint (MediaKit init + ProviderScope)
├── app/
│   ├── app.dart               # Root TGramDriveApp routing (Lock / Login / Onboarding / Workspace)
│   ├── router/app_providers.dart  # Riverpod state (Settings, Auth, Workspace controllers)
│   └── theme/                 # Dark Slate / AMOLED / Light themes & typography
├── core/
│   ├── config/                # TelegramConfig (API ID & Hash defaults / --dart-define)
│   ├── platform/              # Conditional native vs web platform bridges
│   ├── security/              # BiometricService & per-account SecureStore
│   └── utils/                 # FLOOD_WAIT_X parser, UUIDv7, formatters
├── data/
│   ├── db/                    # SQLite schema, FTS5 search, snapshot export/merge, openers
│   ├── models/                # AuthState, FsNode, SourceChannel, SyncStatus, TagItem, TransferTask
│   ├── sharing/               # ShareHandler & AppLinkHandler
│   ├── streaming/             # RangeStreamServer / stream_sw.js & CacheManager
│   ├── sync/                  # SavedMessagesSync & ChannelIndexer
│   └── tdlib/                 # TelegramGateway, TdlibFfi, TdlibTelegramGateway, TdwebTelegramGateway, DemoTelegramGateway
└── ui/
    ├── screens/               # Login, ChannelSelection, Workspace, Preview, Settings, BiometricLock
    └── widgets/               # Dialogs, banners, file tiles, tag manager, upload drop panel
web/                           # Web entrypoint, tdweb.js WASM, sqlite3.wasm, stream_sw.js, tgram_bridge.js
test/                          # Unit & widget tests (using DemoTelegramGateway & MemorySecretStore)
docs/
├── architecture.html          # Interactive system architecture diagram (open in any browser)
└── agent/                     # Agent-facing architecture & requirements documentation
```

---

## Getting Started

### Prerequisites

- **Flutter SDK** (Dart SDK `^3.14.0` per `pubspec.yaml`)
- **Native platforms:** `libtdjson` shared library (see below)
- **Web:** Served over HTTP/HTTPS (required for `sqlite3.wasm`, `tdweb.js` WASM, and `stream_sw.js` Service Worker)

### Install, Analyze & Test

```bash
flutter pub get
flutter analyze --no-fatal-infos
flutter test
```

Run a single test suite if needed:

```bash
flutter test test/core_and_sync_test.dart
flutter test test/widget_test.dart
flutter test test/app_links_and_sharing_test.dart
```

> Unit and widget tests use `DemoTelegramGateway` and `MemorySecretStore` and do not require `libtdjson` or network access.

### Telegram API Credentials

No Telegram API credentials are committed to this repository. Supply your API ID and API Hash from [my.telegram.org](https://my.telegram.org) via an untracked `.env` file (see [`.env.example`](./.env.example)) or `--dart-define`:

```bash
cp .env.example .env
# Edit .env with TELEGRAM_API_ID and TELEGRAM_API_HASH
```

Alternatively, pass credentials inline on any `run` or `build` command:

```bash
--dart-define=TELEGRAM_API_ID=YOUR_ID --dart-define=TELEGRAM_API_HASH=YOUR_HASH
```

### Development Commands

Check connected devices and toolchain health:

```bash
flutter doctor -v
flutter devices
```

Run in debug/dev mode (hot reload `r`, hot restart `R`):

```bash
# Web (Chrome)
flutter run -d chrome --dart-define-from-file=.env

# Web Server (fixed port, useful for headless/browser testing)
flutter run -d web-server --web-port=8080 --dart-define-from-file=.env

# Mobile & Desktop
flutter run -d android --dart-define-from-file=.env
flutter run -d ios --dart-define-from-file=.env
flutter run -d macos --dart-define-from-file=.env
flutter run -d linux --dart-define-from-file=.env
flutter run -d windows --dart-define-from-file=.env
```

### Build Commands

Add `--build-name=1.0.0 --build-number=1` to any release build command to override the version in `pubspec.yaml`.

#### Web

```bash
flutter build web --release --dart-define-from-file=.env

# Serve the built bundle locally over HTTP (required for WASM & Service Worker)
python3 -m http.server 8080 --bind 127.0.0.1 --directory build/web
```

#### Android

```bash
# Split APKs per ABI (arm64-v8a, armeabi-v7a, x86_64)
flutter build apk --release --split-per-abi --dart-define-from-file=.env

# Universal APK
flutter build apk --release --dart-define-from-file=.env

# Google Play App Bundle (AAB)
flutter build appbundle --release --dart-define-from-file=.env
```

> If `android/key.properties` exists, release builds sign with your release keystore; otherwise Gradle falls back to debug signing (`android/app/build.gradle.kts`).

#### iOS & macOS

```bash
# iOS (signed IPA for App Store / TestFlight)
flutter build ipa --release --dart-define-from-file=.env

# iOS (unsigned .app bundle, e.g. for CI or sideloading)
flutter build ios --release --no-codesign --dart-define-from-file=.env

# macOS (.app bundle under build/macos/Build/Products/Release/)
flutter build macos --release --dart-define-from-file=.env
```

#### Linux & Windows

```bash
# Linux (requires clang, cmake, ninja-build, pkg-config, libgtk-3-dev,
# liblzma-dev, libsecret-1-dev, libjsoncpp-dev, libmpv-dev, mpv, libepoxy-dev)
flutter build linux --release --dart-define-from-file=.env

# Windows
flutter build windows --release --dart-define-from-file=.env
```

---

## CI & Releases (GitHub Actions)

TGramDrive is distributed directly via **GitHub Releases** (not Google Play Store).

- **Continuous Integration (`.github/workflows/ci.yml`):** Pins Flutter `3.50.1`, validates shell scripts, and runs `flutter analyze --no-fatal-infos`, `flutter test`, and a Web release build check on every push and pull request to `main`/`master`.
- **Multi-Platform Releases (`.github/workflows/release.yml`):** Triggered on pushing a SemVer tag (`v*`, e.g. `v1.0.0` or `v1.0.0-beta.1`) or manually via `workflow_dispatch` (supports `draft`, `prerelease`, `allow_unsigned_android`, and `include_aab` inputs). Runs analyzer + tests, builds release artifacts for **Android** (split APKs + universal APK, optional AAB), **Web**, **Linux (x64)** (with cached/bundled `libtdjson.so`), **macOS** (with bundled `libtdjson.dylib` + OpenSSL dylibs), **iOS** (unsigned IPA), and **Windows (x64)**, generates `checksums.sha256.txt`, and publishes a GitHub Release using `.github/release.yml` categories.
- **Repository Secrets (`Settings → Secrets and variables → Actions → Repository secrets`):**
  - **Required for all Releases:** `TELEGRAM_API_ID` & `TELEGRAM_API_HASH` (injected at compile time via `--dart-define`).
  - **Required for Stable Android Releases:** `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Stable releases fail fast if these are missing so every GitHub APK shares a consistent upgradeable signature (pre-releases or manual `allow_unsigned_android=true` runs fall back to debug signing).
- **Cutting a Release:**
  1. Update `CHANGELOG.md` under `## [Unreleased]`.
  2. Run `./tool/prepare_release.sh 1.0.0 --tag` (updates `pubspec.yaml`, promotes the `CHANGELOG.md` heading, commits, and creates annotated tag `v1.0.0`).
  3. Push the commit and tag: `git push origin HEAD v1.0.0`.
- **Android Auto-Updates (Obtainium):** Add `https://github.com/kiran-venugopal/TGramDrive` in [Obtainium](https://obtainium.imranr.dev) to track GitHub Releases directly, or use **Settings → About & Updates → Check for Updates** inside the app.

### Native TDLib (`libtdjson`) Setup

`TdlibFfi.tryLoad()` searches the following locations automatically:

- **macOS:** `brew install tdlib` provides `/opt/homebrew/opt/tdlib/lib/libtdjson.dylib` (also checks `../Frameworks/libtdjson.dylib` in the app bundle and `/usr/local/...`).
- **Android:** Place `libtdjson.so` under `android/app/src/main/jniLibs/<abi>/`.
- **iOS:** Link `tdjson` into the process or bundle `tdjson.framework/tdjson`.
- **Windows:** Place `tdjson.dll` next to the executable (or on `PATH`).
- **Linux:** Place `libtdjson.so` in `./lib/` next to the executable or `/usr/local/lib/` / `/usr/lib/`.

If `libtdjson` cannot be loaded on a native target, `AuthController` transitions to `AuthStep.error` with an error message rather than using a mock runtime (`DemoTelegramGateway` is reserved for tests).

---

## Architecture Diagram & Documentation

- **Interactive Architecture Diagram:** Open [`docs/architecture.html`](./docs/architecture.html) in any web browser for a multi-tab visual breakdown of system layers, Native vs. Web platform bridges, startup/auth routing, sync & streaming data flows, and SQLite Schema v1.

AI coding agents working in this repository should start at [`AGENTS.md`](./AGENTS.md), which links to:
- [`docs/agent/architecture.md`](./docs/agent/architecture.md) — module boundaries, data flow, and platform adapters
- [`docs/agent/requirements-spec.md`](./docs/agent/requirements-spec.md) — functional requirements and invariants reconstructed from codebase specs
