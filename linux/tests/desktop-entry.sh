#!/usr/bin/env bash
# Tests linux/desktop-entry.sh in a private data folder: the entry and icon it
# writes, a launcher path with spaces and quotes, and --remove.
#
#   ./linux/tests/desktop-entry.sh
#
# No `set -e`: a failed assertion must not stop the ones after it.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
LINUX_SRC="${LINUX_SRC:-$TESTS_DIR/..}"

WORK="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$WORK"' EXIT

FAILED=0
assert_eq() {
  local what="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok: %s\n' "$what"
  else
    printf 'FAIL: %s\n  expected: %s\n  actual:   %s\n' "$what" "$expected" "$actual" >&2
    FAILED=1
  fi
}

# A package: vodka-launcher beside linux/, with the icon in linux/.
PKG="$WORK/a \"quoted\" \$dir/vodka-linux-x64"
mkdir -p "$PKG/linux"
cp "$LINUX_SRC/desktop-entry.sh" "$PKG/linux/"
printf 'png\n' > "$PKG/linux/vodka.png"
printf '#!/bin/sh\n' > "$PKG/vodka-launcher"
chmod +x "$PKG/vodka-launcher"

# A private PATH: the menu and icon caches of the real desktop (kbuildsycoca,
# update-desktop-database, gtk-update-icon-cache) stay out of reach.
BIN="$WORK/bin"
mkdir -p "$BIN"
for tool in bash dirname basename mkdir cp mktemp chmod mv rm cat sed desktop-file-validate; do
  path="$(command -v "$tool" 2>/dev/null || true)"
  [[ "$path" == /* ]] && ln -s "$path" "$BIN/$tool"
done

DATA="$WORK/data"
run() { env -i HOME="$WORK/home" XDG_DATA_HOME="$DATA" PATH="$BIN" bash "$PKG/linux/desktop-entry.sh" "$@" > "$WORK/out" 2>&1; }
key() { sed -n "s/^$1=//p" "$DATA/applications/vodka-launcher.desktop"; }

run
assert_eq "the entry is written, named after the launcher" "yes" \
  "$([[ -f "$DATA/applications/vodka-launcher.desktop" ]] && echo yes || echo no)"
assert_eq "the icon is installed under the same name" "png" \
  "$(cat "$DATA/icons/hicolor/256x256/apps/vodka-launcher.png" 2>/dev/null)"
assert_eq "Icon and StartupWMClass name the launcher (its Wayland app ID)" "vodka-launcher vodka-launcher" \
  "$(key Icon) $(key StartupWMClass)"
assert_eq "Exec quotes the path and escapes \", \$ and backslashes" \
  "\"$WORK/a \\\\\"quoted\\\\\" \\\\\$dir/vodka-linux-x64/vodka-launcher\"" "$(key Exec)"
assert_eq "TryExec and Path are the plain paths" "$PKG/vodka-launcher|$PKG" "$(key TryExec)|$(key Path)"
if [[ -e "$BIN/desktop-file-validate" ]]; then
  assert_eq "desktop-file-validate accepts the entry" "" \
    "$(desktop-file-validate "$DATA/applications/vodka-launcher.desktop" 2>&1)"
fi

run --remove
assert_eq "--remove takes the entry and the icon out" "no no" \
  "$([[ -e "$DATA/applications/vodka-launcher.desktop" ]] && echo yes || echo no) $([[ -e "$DATA/icons/hicolor/256x256/apps/vodka-launcher.png" ]] && echo yes || echo no)"

run --launcher "$WORK/missing/vodka-launcher"
assert_eq "a launcher that does not exist is an error" "1" "$([[ -e "$DATA/applications/vodka-launcher.desktop" ]] && echo 0 || echo 1)"

if [[ "$FAILED" -ne 0 ]]; then
  printf '\ndesktop-entry: FAILED\n' >&2
  exit 1
fi
printf '\ndesktop-entry: all passed\n'
