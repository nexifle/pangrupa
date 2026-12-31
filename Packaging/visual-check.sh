#!/bin/sh
# Exercise production Web and/or packaged Local, without rebuilding either.
set -eu
root=$(CDPATH='' cd "$(dirname "$0")/.." && pwd)
cd "$root"
mode=${1:-all}
case "$mode" in
  all) pattern='Web:|Local:' ;;
  web) pattern='Web:' ;;
  local) pattern='Local:' ;;
  *) echo 'Usage: sh Packaging/visual-check.sh [all|web|local]' >&2; exit 2 ;;
esac
absolute() {
  case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s/%s\n' "$root" "$1" ;; esac
}
PANGRUPA_TEST_BINARY=$(absolute "${PANGRUPA_TEST_BINARY:-Packaging/out/local/bin/pangrupa}")
PANGRUPA_WEB_DIST=$(absolute "${PANGRUPA_WEB_DIST:-Web/dist/web}")
if [ "$mode" != web ] && [ ! -x "$PANGRUPA_TEST_BINARY" ]; then
  echo "Missing Local executable: $PANGRUPA_TEST_BINARY. Build the Local package first." >&2
  exit 1
fi
if [ "$mode" != local ] && [ ! -f "$PANGRUPA_WEB_DIST/sw.js" ]; then
  echo "Missing Web release: $PANGRUPA_WEB_DIST. Run npm --prefix Web run build:web first." >&2
  exit 1
fi
unset PANGRUPA_WEB_URL
mkdir -p Packaging/out/visual
run=$(mktemp -d "$root/Packaging/out/visual/run.XXXXXXXX")
PANGRUPA_SHOTS=$(absolute "${PANGRUPA_SHOTS:-$run}")
PANGRUPA_TEST_DIR=$(absolute "${PANGRUPA_TEST_DIR:-$run/workspaces}")
export PANGRUPA_TEST_BINARY PANGRUPA_WEB_DIST PANGRUPA_SHOTS PANGRUPA_TEST_DIR
export TMPDIR=${TMPDIR:-$run/tmp}
mkdir -p "$TMPDIR" "$PANGRUPA_SHOTS"
printf 'Screenshots: %s\n' "$PANGRUPA_SHOTS"
cd Web
exec node_modules/.bin/playwright test phase6-visual.spec.ts gallery.spec.ts \
  --grep "$pattern" --output "$run/results" --workers 1
