#!/usr/bin/env bash
# Adds the VODKA launcher to the desktop's application menu (or takes it out
# again): a .desktop file and the icon, in your own data folder, no root.
#
# The entry is named after the launcher's file name (vodka-launcher in a
# package): that is the window's app ID on Wayland and its class on X11, so
# the taskbar shows VODKA's icon for the window too.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"

LAUNCHER=""
REMOVE=0

usage() {
  cat <<'EOF'
Usage: linux/desktop-entry.sh [--launcher <path>] [--remove]

Add the VODKA launcher to the application menu.

Options:
  --launcher <path>  The launcher to start (default: vodka-launcher beside
                     this linux/ folder, or this checkout's launcher build)
  --remove           Take the entry and its icon out of the menu again
  -h, --help         Show this help message

Files: ${XDG_DATA_HOME:-~/.local/share}/applications/<name>.desktop and
       ${XDG_DATA_HOME:-~/.local/share}/icons/hicolor/256x256/apps/<name>.png
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --launcher)
      [[ $# -ge 2 ]] || { printf 'error: --launcher requires a path.\n' >&2; exit 1; }
      LAUNCHER="$2"
      shift 2
      ;;
    --remove) REMOVE=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'error: unknown option: %s\n' "$1" >&2; usage >&2; exit 1 ;;
  esac
done

if [[ -z "$LAUNCHER" ]]; then
  for candidate in "$SCRIPT_DIR/../vodka-launcher" \
    "$SCRIPT_DIR/../launcher/src-tauri/target/release/larp-launcher"; do
    if [[ -x "$candidate" ]]; then
      LAUNCHER="$candidate"
      break
    fi
  done
fi
if [[ -z "$LAUNCHER" ]]; then
  printf 'error: no launcher found beside %s. Pass --launcher /path/to/vodka-launcher.\n' "$SCRIPT_DIR" >&2
  exit 1
fi
if [[ "$REMOVE" -eq 0 && ! -x "$LAUNCHER" ]]; then
  printf 'error: %s is not an executable launcher.\n' "$LAUNCHER" >&2
  exit 1
fi
LAUNCHER="$(cd "$(dirname "$LAUNCHER")" && pwd -P)/$(basename "$LAUNCHER")"
NAME="$(basename "$LAUNCHER")"

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
DESKTOP_FILE="$DATA/applications/$NAME.desktop"
ICON_FILE="$DATA/icons/hicolor/256x256/apps/$NAME.png"

# Tell the menus and icon caches, where the desktop has them (all optional).
refresh() {
  if command -v update-desktop-database >/dev/null 2>&1; then
    update-desktop-database -q "$DATA/applications" 2>/dev/null || true
  fi
  if command -v gtk-update-icon-cache >/dev/null 2>&1 && [[ -f "$DATA/icons/hicolor/index.theme" ]]; then
    gtk-update-icon-cache -q -t "$DATA/icons/hicolor" 2>/dev/null || true
  fi
  for sycoca in kbuildsycoca6 kbuildsycoca5; do
    if command -v "$sycoca" >/dev/null 2>&1; then
      "$sycoca" >/dev/null 2>&1 || true
      break
    fi
  done
}

if [[ "$REMOVE" -eq 1 ]]; then
  rm -f "$DESKTOP_FILE" "$ICON_FILE"
  refresh
  printf 'Removed %s from the application menu.\n' "$NAME"
  exit 0
fi

ICON_SRC=""
for candidate in "$SCRIPT_DIR/vodka.png" "$SCRIPT_DIR/../launcher/src-tauri/icons/icon.png"; do
  if [[ -f "$candidate" ]]; then
    ICON_SRC="$candidate"
    break
  fi
done

# Desktop Entry values: a backslash is written as two. Exec's argument is also
# quoted, with ", `, $ and \ escaped inside the quotes.
desktop_string() {
  local value="$1"
  printf '%s' "${value//\\/\\\\}"
}
exec_arg() {
  local value="$1"
  value="${value//\\/\\\\}"
  value="${value//\"/\\\"}"
  value="${value//\`/\\\`}"
  value="${value//\$/\\\$}"
  desktop_string "\"$value\""
}

mkdir -p "$(dirname "$DESKTOP_FILE")"
icon_line="Icon=applications-games"
if [[ -n "$ICON_SRC" ]]; then
  mkdir -p "$(dirname "$ICON_FILE")"
  cp "$ICON_SRC" "$ICON_FILE"
  icon_line="Icon=$NAME"
fi

tmp="$(mktemp "$DESKTOP_FILE.XXXXXX")"
cat > "$tmp" <<EOF
[Desktop Entry]
Type=Application
Name=VODKA
GenericName=Game Launcher
Comment=Play and set up VODKA (runs in Proton)
Exec=$(exec_arg "$LAUNCHER")
TryExec=$(desktop_string "$LAUNCHER")
Path=$(desktop_string "$(dirname "$LAUNCHER")")
$icon_line
Terminal=false
Categories=Game;
Keywords=vodka;larp;proton;
StartupWMClass=$NAME
EOF
chmod 644 "$tmp"
mv "$tmp" "$DESKTOP_FILE"

if command -v desktop-file-validate >/dev/null 2>&1; then
  desktop-file-validate "$DESKTOP_FILE" || printf 'warning: desktop-file-validate reports the problems above.\n' >&2
fi
refresh
printf 'Added VODKA to the application menu (Games): %s\n' "$DESKTOP_FILE"
printf 'It starts %s.\n' "$LAUNCHER"
