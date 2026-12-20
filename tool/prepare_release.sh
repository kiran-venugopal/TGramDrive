#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: ./tool/prepare_release.sh <version> [--tag] [--allow-dirty]

Examples:
  ./tool/prepare_release.sh 1.0.1
  ./tool/prepare_release.sh 1.1.0-beta.1 --tag

What it does:
  1. Validates SemVer format (MAJOR.MINOR.PATCH[-prerelease]).
  2. Increments the build number in pubspec.yaml and sets the new version.
  3. Promotes [Unreleased] entries in CHANGELOG.md under [<version>] - YYYY-MM-DD.
  4. Optionally (--tag) commits both files and creates an annotated v<version> tag.
EOF
}

if [ $# -lt 1 ]; then
  usage
  exit 1
fi

VERSION="${1#v}"
shift

CREATE_TAG=false
ALLOW_DIRTY=false
while [ $# -gt 0 ]; do
  case "$1" in
    --tag) CREATE_TAG=true ;;
    --allow-dirty) ALLOW_DIRTY=true ;;
    -h|--help) usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
  shift
done

if ! [[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$ ]]; then
  echo "Error: '$VERSION' is not valid SemVer (expected MAJOR.MINOR.PATCH or MAJOR.MINOR.PATCH-prerelease)." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

if [ "$ALLOW_DIRTY" = false ] && [ -n "$(git status --porcelain)" ]; then
  echo "Error: Git working tree is not clean. Commit/stash changes first or pass --allow-dirty." >&2
  exit 1
fi

TAG_NAME="v$VERSION"
if git rev-parse -q --verify "refs/tags/$TAG_NAME" >/dev/null; then
  echo "Error: Git tag '$TAG_NAME' already exists." >&2
  exit 1
fi

CURRENT_VERSION_LINE="$(awk -F': *' '/^version:/{print $2; exit}' pubspec.yaml | tr -d '[:space:]')"
CURRENT_BUILD="${CURRENT_VERSION_LINE#*+}"
if ! [[ "$CURRENT_BUILD" =~ ^[0-9]+$ ]]; then
  CURRENT_BUILD=0
fi
NEXT_BUILD=$((CURRENT_BUILD + 1))

python3 - "$VERSION" "$NEXT_BUILD" <<'PY'
import datetime
import pathlib
import re
import sys

version = sys.argv[1]
build_number = sys.argv[2]

pubspec = pathlib.Path('pubspec.yaml')
text = pubspec.read_text(encoding='utf-8')
updated, count = re.subn(
    r'^version:\s*[^\s]+',
    f'version: {version}+{build_number}',
    text,
    count=1,
    flags=re.MULTILINE,
)
if count != 1:
  raise SystemExit('Could not update version line in pubspec.yaml')
pubspec.write_text(updated, encoding='utf-8')

changelog = pathlib.Path('CHANGELOG.md')
if changelog.exists():
  cl = changelog.read_text(encoding='utf-8')
  today = datetime.date.today().isoformat()
  target_header = f'## [{version}] - {today}'
  if f'## [{version}]' not in cl and '## [Unreleased]' in cl:
    cl = cl.replace(
        '## [Unreleased]',
        f'## [Unreleased]\n\n{target_header}',
        1,
    )
    changelog.write_text(cl, encoding='utf-8')
PY

echo "Updated pubspec.yaml to version: ${VERSION}+${NEXT_BUILD}"
echo "Updated CHANGELOG.md for [${VERSION}]"

if [ "$CREATE_TAG" = true ]; then
  git add pubspec.yaml CHANGELOG.md
  git commit -m "chore(release): prepare ${TAG_NAME}"
  git tag -a "$TAG_NAME" -m "Release ${TAG_NAME}"
  echo ""
  echo "Created commit and tag ${TAG_NAME}."
  echo "Push to trigger the GitHub Release workflow:"
  echo "  git push origin HEAD ${TAG_NAME}"
else
  echo ""
  echo "Next steps:"
  echo "  1. Review CHANGELOG.md and pubspec.yaml"
  echo "  2. git add pubspec.yaml CHANGELOG.md && git commit -m \"chore(release): prepare ${TAG_NAME}\""
  echo "  3. git tag -a ${TAG_NAME} -m \"Release ${TAG_NAME}\""
  echo "  4. git push origin HEAD ${TAG_NAME}"
fi
