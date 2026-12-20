#!/usr/bin/env bash
set -euo pipefail

FLUTTER_DIR="$PWD/.vercel-flutter"

if [ ! -d "$FLUTTER_DIR" ]; then
  echo "Installing Flutter SDK (stable)..."
  git clone https://github.com/flutter/flutter.git --depth 1 -b stable "$FLUTTER_DIR"
fi

export PATH="$FLUTTER_DIR/bin:$PATH"
git config --global --add safe.directory "$FLUTTER_DIR" || true

flutter config --no-analytics
flutter --version

if [ -z "${TELEGRAM_API_ID:-}" ] || [ -z "${TELEGRAM_API_HASH:-}" ]; then
  echo "Error: TELEGRAM_API_ID and TELEGRAM_API_HASH must be set in Vercel Environment Variables."
  exit 1
fi

flutter pub get
flutter build web --release \
  --dart-define=TELEGRAM_API_ID="$TELEGRAM_API_ID" \
  --dart-define=TELEGRAM_API_HASH="$TELEGRAM_API_HASH"
