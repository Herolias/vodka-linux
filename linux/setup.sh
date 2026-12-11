#!/usr/bin/env bash
# One-time preparation for running vodka.exe under Proton.
# Adapted from LarpCity's linux/setup.sh (larpcity/larp v1.3.1-linux-rc.4, GPL-3.0-or-later).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/common.sh"

REPO_ROOT="$(larp_repo_root)"
larp_load_config "$REPO_ROOT"

CHECK_ONLY=0
SKIP_D3DCOMPILER=0
FORCE_D3DCOMPILER=0
SKIP_RUNTIMES=0
RUNTIME_ARGS=()

usage() {
  cat <<'EOF'
Usage: linux/setup.sh [options]

Prepare vodka's folders, its Proton prefix, Microsoft's d3dcompiler_47.dll
(for host ray tracing) and the runtimes (DLSS, Streamline, FSR, XeSS, SDL3),
all outside the vodka checkout.

Options:
  --check              Check current Linux setup status without modifying anything
  --skip-d3dcompiler   Skip winetricks installation of native d3dcompiler_47.dll
  --force-d3dcompiler  Reinstall native d3dcompiler_47.dll via winetricks even if present
  --skip-runtimes      Do not run linux/get-runtimes.sh
  --runtimes-from <d>  Reuse matching runtime DLLs found in <d> (e.g. a LarpCity
                       or Windows vodka folder) before downloading
  --components <list>  Runtimes to install (see linux/get-runtimes.sh --help)
  --offline            Download no runtimes (only what --runtimes-from has)
  -h, --help           Show this help message
EOF
}

ORIG_ARGS=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --check)
      CHECK_ONLY=1
      shift
      ;;
    --runtimes-from|--components)
      if [[ $# -lt 2 ]]; then
        printf 'error: %s requires an argument.\n' "$1" >&2
        exit 1
      fi
      if [[ "$1" == --runtimes-from ]]; then
        RUNTIME_ARGS+=(--from "$2")
      else
        RUNTIME_ARGS+=(--components "$2")
      fi
      shift 2
      ;;
    --offline)
      RUNTIME_ARGS+=(--offline)
      shift
      ;;
    --skip-d3dcompiler)
      SKIP_D3DCOMPILER=1
      shift
      ;;
    --force-d3dcompiler)
      FORCE_D3DCOMPILER=1
      shift
      ;;
    --skip-runtimes)
      SKIP_RUNTIMES=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

GPU_VENDOR="$(larp_detect_gpu)"
PROTON_DIR="$(larp_find_proton || true)"

if [[ "$CHECK_ONLY" -eq 1 ]]; then
  printf 'vodka Linux setup check\n'
  printf '  checkout:    %s\n' "$REPO_ROOT"
  printf '  vodka.exe:   %s\n' "$(larp_find_exe "$REPO_ROOT" release || echo 'MISSING (run linux/build.sh)')"
  printf '  data dir:    %s\n' "$LARP_LINUX_DATA"
  printf '  cache dir:   %s\n' "$LARP_LINUX_CACHE"
  printf '  wineprefix:  %s\n' "$WINEPREFIX"
  printf '  gpu:         %s\n' "$GPU_VENDOR"
  printf '  proton:      %s\n' "${PROTON_DIR:-MISSING}"
  printf '  umu-run:     %s\n' "$(command -v umu-run || echo MISSING)"
  printf '  winetricks:  %s\n' "$(command -v winetricks || echo MISSING)"
  if [[ -f "$WINEPREFIX/pfx/system.reg" ]]; then
    printf '  prefix init: yes\n'
  else
    printf '  prefix init: no\n'
  fi
  if larp_has_old_d3dcompiler; then
    printf '  d3dcompiler: outdated 2013 version (run setup to upgrade)\n'
  elif larp_has_native_d3dcompiler; then
    printf '  d3dcompiler: native d3dcompiler_47.dll present (version not checked)\n'
  else
    printf '  d3dcompiler: missing or Wine builtin (host ray tracing disabled)\n'
  fi
  printf 'runtimes (%s):\n' "$LARP_LINUX_RUNTIMES"
  "$SCRIPT_DIR/get-runtimes.sh" --check | sed 's/^/  /'
  exit 0
fi

missing_tools=()
if ! command -v umu-run >/dev/null 2>&1; then
  missing_tools+=(umu-run)
fi
if [[ "$SKIP_D3DCOMPILER" -eq 0 ]] && ! command -v winetricks >/dev/null 2>&1; then
  missing_tools+=(winetricks)
fi

if [[ "${#missing_tools[@]}" -gt 0 ]]; then
  larp_reexec_in_nix "$REPO_ROOT" "$SCRIPT_PATH" "${ORIG_ARGS[@]}" || true
  printf 'error: missing required runtime tool(s): %s\n' "${missing_tools[*]}" >&2
  if [[ -f "$REPO_ROOT/flake.nix" ]]; then
    printf 'Install them with your package manager or run: nix develop "%s"\n' "$REPO_ROOT" >&2
  else
    printf 'Install them with your package manager.\n' >&2
  fi
  exit 1
fi

if [[ -z "$PROTON_DIR" ]]; then
  printf 'error: no Steam Proton installation found.\n' >&2
  printf 'Install Proton Experimental via Steam, or set PROTONPATH=/path/to/proton.\n' >&2
  exit 1
fi

mkdir -p \
  "$LARP_LINUX_DATA/data" \
  "$LARP_LINUX_RUNTIMES" \
  "$WINEPREFIX" \
  "$LARP_LINUX_CACHE/gl-shader-cache" \
  "$LARP_LINUX_CACHE/dstorage" \
  "$LARP_LINUX_CACHE/images" \
  "$LARP_LINUX_CACHE/pipelines" \
  "$LARP_LINUX_CACHE/shaders"

PV_RW="$(larp_collect_pv_paths "$REPO_ROOT" "$LARP_LINUX_DATA" "$LARP_LINUX_CACHE" "$WINEPREFIX")"
if [[ -n "$PV_RW" ]]; then
  export PRESSURE_VESSEL_FILESYSTEMS_RW="$PV_RW"
fi

export GAMEID="${GAMEID:-umu-default}"
export PROTONPATH="$PROTON_DIR"

if [[ ! -f "$WINEPREFIX/pfx/system.reg" ]]; then
  printf 'Initializing Proton prefix at %s...\n' "$WINEPREFIX"
  umu-run cmd /c exit 0
fi

if [[ "$SKIP_D3DCOMPILER" -eq 0 ]]; then
  if [[ "$FORCE_D3DCOMPILER" -eq 1 ]] || ! larp_has_native_d3dcompiler; then
    printf 'Installing native Microsoft d3dcompiler_47.dll into %s/pfx (for host ray tracing)...\n' "$WINEPREFIX"
    WINEPREFIX="$WINEPREFIX/pfx" winetricks -q d3dcompiler_47
  else
    printf 'Native d3dcompiler_47.dll already present in %s/pfx.\n' "$WINEPREFIX"
  fi
  if larp_has_old_d3dcompiler; then
    (
      set -e
      for tool in curl cabextract sha256sum; do
        if ! command -v "$tool" >/dev/null 2>&1; then
          printf 'error: %s is required to update the outdated d3dcompiler_47.dll.\n' "$tool" >&2
          exit 1
        fi
      done
      tmp="$(mktemp -d)"
      trap 'rm -rf "$tmp"' EXIT
      printf 'Updating the 2013 d3dcompiler_47.dll to the Microsoft Windows SDK version...\n'
      curl -fsSL 'https://download.microsoft.com/download/38ab8f6d-3676-4860-ae84-3361308b9d7f/KIT_BUNDLE_WINDOWSSDK_MEDIACREATION/Installers/61d57a7a82309cd161a854a6f4619e52.cab' -o "$tmp/compiler.cab"
      cabextract -q -L -F fil3585cb2ea5db13cc0838f8d06b5c9679 -d "$tmp" "$tmp/compiler.cab"
      printf '%s  %s\n' '3e56c1a0867aa04cbca948b3664fcac5d51275865cd044a45a3fd6ce636ee914' "$tmp/fil3585cb2ea5db13cc0838f8d06b5c9679" | sha256sum -c -
      dll="$(larp_wine_system32_dir)/d3dcompiler_47.dll"
      cp -n "$dll" "$dll.old-2013"
      cp "$tmp/fil3585cb2ea5db13cc0838f8d06b5c9679" "$dll"
    )
  fi
fi

if [[ "$SKIP_RUNTIMES" -eq 0 ]]; then
  # A failed download leaves that runtime (and the feature it serves) off; the
  # game itself needs none of them.
  if ! "$SCRIPT_DIR/get-runtimes.sh" "${RUNTIME_ARGS[@]}"; then
    printf 'warning: some runtimes were not installed; run linux/get-runtimes.sh again later.\n' >&2
  fi
fi

printf 'Setup complete.\n'
