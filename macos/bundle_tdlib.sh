#!/usr/bin/env bash
set -euo pipefail

FRAMEWORKS_DIR="${TARGET_BUILD_DIR:-}/${FRAMEWORKS_FOLDER_PATH:-}"
if [ -z "${TARGET_BUILD_DIR:-}" ] || [ -z "${FRAMEWORKS_FOLDER_PATH:-}" ]; then
  echo "bundle_tdlib.sh: TARGET_BUILD_DIR or FRAMEWORKS_FOLDER_PATH not set; skipping."
  exit 0
fi

TDLIB_SRC=""
for candidate in \
  "/opt/homebrew/opt/tdlib/lib/libtdjson.dylib" \
  "/opt/homebrew/lib/libtdjson.dylib" \
  "/usr/local/opt/tdlib/lib/libtdjson.dylib" \
  "/usr/local/lib/libtdjson.dylib"; do
  if [ -e "$candidate" ]; then
    TDLIB_SRC="$candidate"
    break
  fi
done

if [ -z "$TDLIB_SRC" ]; then
  echo "warning: libtdjson.dylib not found in Homebrew paths; skipping TDLib bundle."
  exit 0
fi

mkdir -p "$FRAMEWORKS_DIR"
REAL_TDLIB="$(/usr/bin/python3 -c 'import os, sys; print(os.path.realpath(sys.argv[1]))' "$TDLIB_SRC")"
cp -f "$REAL_TDLIB" "$FRAMEWORKS_DIR/libtdjson.dylib"
chmod 755 "$FRAMEWORKS_DIR/libtdjson.dylib"

/usr/bin/python3 - "$FRAMEWORKS_DIR" <<'PY'
import os
import shutil
import subprocess
import sys

frameworks = sys.argv[1]
queue = [os.path.join(frameworks, 'libtdjson.dylib')]
seen = set()

def external_deps(path):
  out = subprocess.check_output(['otool', '-L', path], text=True)
  deps = []
  for line in out.splitlines()[1:]:
    dep = line.strip().split(' ')[0]
    if dep.startswith('/opt/homebrew/') or dep.startswith('/usr/local/'):
      deps.append(dep)
  return deps

while queue:
  cur = queue.pop(0)
  if cur in seen:
    continue
  seen.add(cur)
  base = os.path.basename(cur)
  subprocess.check_call(['chmod', '755', cur])
  subprocess.check_call(['install_name_tool', '-id', f'@loader_path/{base}', cur])
  for dep in external_deps(cur):
    dep_base = os.path.basename(dep)
    dst = os.path.join(frameworks, dep_base)
    if not os.path.exists(dst):
      shutil.copy2(os.path.realpath(dep), dst)
    queue.append(dst)
    subprocess.check_call(['install_name_tool', '-change', dep, f'@loader_path/{dep_base}', cur])
PY

SIGN_IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:-}"
if [ -z "$SIGN_IDENTITY" ]; then
  SIGN_IDENTITY="-"
fi

for dylib in "$FRAMEWORKS_DIR"/*.dylib; do
  [ -e "$dylib" ] || continue
  /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --timestamp=none "$dylib"
done

echo "Bundled libtdjson.dylib and dependencies into $FRAMEWORKS_DIR"
