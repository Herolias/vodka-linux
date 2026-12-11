#!/usr/bin/env bash
# Launches the title through vodka.exe inside Proton (umu-run).
# Adapted from LarpCity's linux/run.sh (larpcity/larp v1.3.1-linux-rc.4, GPL-3.0-or-later).
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename "${BASH_SOURCE[0]}")"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/common.sh"

REPO_ROOT="$(larp_repo_root)"
larp_load_config "$REPO_ROOT"

DRY_RUN=0
RUN_SETUP=0
NO_TAIL=0
PRINT_ENV=0
PROFILE="release"
GAME_ARG=""
PASS_ARGS=()
EXEC=0
EXE_ARG=""
EXPOSE=()

usage() {
  cat <<'EOF'
Usage: linux/run.sh [options] [game_exe_or_dir] [-- extra vodka args...]
       linux/run.sh --exec [options] -- <vodka.exe args...>

Launch an Xbox Series title via vodka.exe inside Proton (umu-run).

Options:
  --exec                   Run vodka.exe with the arguments after -- as they are
                           (any command: run, prepare-shaders, config...); the
                           launcher starts the game this way
  --exe <path>             The vodka.exe to run (default: this checkout's build,
                           else the package's)
  --expose <dir>           Also give Proton's container this folder (repeatable;
                           folders outside your home, e.g. a game on /mnt)
  --dry-run                Prepare without passing --execute to vodka.exe
  --setup                  Run linux/setup.sh before launching
  --profile <name>         Binary profile: release (default), diag, or tracy
  --gpu <auto|nvidia|amd>  Override GPU vendor detection
  --no-tail                Do not stream play.log to stdout while running
  --print-env              Print resolved environment and command, then exit
  -h, --help               Show this help message
EOF
}

ORIG_ARGS=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      DRY_RUN=1
      shift
      ;;
    --setup)
      RUN_SETUP=1
      shift
      ;;
    --profile)
      if [[ $# -lt 2 ]]; then
        printf 'error: --profile requires an argument.\n' >&2
        exit 1
      fi
      PROFILE="$2"
      shift 2
      ;;
    --gpu)
      if [[ $# -lt 2 ]]; then
        printf 'error: --gpu requires auto, nvidia, or amd.\n' >&2
        exit 1
      fi
      export LARP_LINUX_GPU="$2"
      shift 2
      ;;
    --no-tail)
      NO_TAIL=1
      shift
      ;;
    --print-env)
      PRINT_ENV=1
      shift
      ;;
    --exec)
      EXEC=1
      shift
      ;;
    --exe|--expose)
      if [[ $# -lt 2 ]]; then
        printf 'error: %s requires an argument.\n' "$1" >&2
        exit 1
      fi
      if [[ "$1" == --exe ]]; then
        EXE_ARG="$2"
      else
        EXPOSE+=("$2")
      fi
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      PASS_ARGS+=("$@")
      break
      ;;
    -*)
      PASS_ARGS+=("$1")
      shift
      ;;
    *)
      if [[ -z "$GAME_ARG" ]]; then
        GAME_ARG="$1"
      else
        PASS_ARGS+=("$1")
      fi
      shift
      ;;
  esac
done

case "$PROFILE" in
  release|diag|tracy) ;;
  *)
    printf 'error: invalid profile "%s" (expected release, diag, or tracy).\n' "$PROFILE" >&2
    exit 1
    ;;
esac

if [[ "$RUN_SETUP" -eq 1 && "$PRINT_ENV" -eq 0 ]]; then
  "$SCRIPT_DIR/setup.sh"
fi

if [[ "$PRINT_ENV" -eq 0 ]] && ! command -v umu-run >/dev/null 2>&1; then
  larp_reexec_in_nix "$REPO_ROOT" "$SCRIPT_PATH" "${ORIG_ARGS[@]}" || true
  printf 'error: umu-run is required to launch vodka under Proton.\n' >&2
  if [[ -f "$REPO_ROOT/flake.nix" ]]; then
    printf 'Install umu-launcher or run: nix develop "%s"\n' "$REPO_ROOT" >&2
  else
    printf 'Install umu-launcher.\n' >&2
  fi
  exit 1
fi

GAME_EXE=""
GAME_DIR=""
if [[ "$EXEC" -eq 1 ]]; then
  # The arguments are vodka.exe's own: a path in them is already a Wine path.
  if [[ -n "$GAME_ARG" ]]; then
    PASS_ARGS=("$GAME_ARG" "${PASS_ARGS[@]}")
    GAME_ARG=""
  fi
else
  GAME_INPUT="${GAME_ARG:-${LARP_GAME_EXE:-}}"
  if [[ -z "$GAME_INPUT" ]]; then
    printf 'error: no game executable specified.\n' >&2
    printf 'Pass /path/to/game_scarlett_master.exe or set LARP_GAME_EXE in ~/.config/vodka/linux.env.\n' >&2
    exit 1
  fi

  if [[ -d "$GAME_INPUT" ]]; then
    if [[ -f "$GAME_INPUT/game_scarlett_master.exe" ]]; then
      GAME_EXE="$GAME_INPUT/game_scarlett_master.exe"
    elif [[ -f "$GAME_INPUT/game/game_scarlett_master.exe" ]]; then
      GAME_EXE="$GAME_INPUT/game/game_scarlett_master.exe"
    else
      printf 'error: could not find game_scarlett_master.exe inside directory "%s".\n' "$GAME_INPUT" >&2
      exit 1
    fi
  else
    GAME_EXE="$GAME_INPUT"
  fi

  if [[ ! -f "$GAME_EXE" ]]; then
    printf 'error: game executable not found: %s\n' "$GAME_EXE" >&2
    exit 1
  fi
  GAME_EXE="$(larp_abspath "$GAME_EXE")"
  GAME_DIR="$(dirname "$GAME_EXE")"
fi

if [[ -n "$EXE_ARG" ]]; then
  if [[ ! -f "$EXE_ARG" ]]; then
    printf 'error: --exe %s: no such file.\n' "$EXE_ARG" >&2
    exit 1
  fi
  LARP_EXE="$(larp_abspath "$EXE_ARG")"
else
  LARP_EXE="$(larp_find_exe "$REPO_ROOT" "$PROFILE" || true)"
fi
if [[ -z "$LARP_EXE" ]]; then
  printf 'error: vodka.exe not found (looked for %s and %s).\n' \
    "$REPO_ROOT/target/x86_64-pc-windows-msvc/$PROFILE/vodka.exe" "$REPO_ROOT/vodka.exe" >&2
  printf 'Build it first with: %s/build.sh%s, or extract vodka-win64.zip beside this linux/ folder.\n' "$SCRIPT_DIR" "$([[ "$PROFILE" == "release" ]] || printf ' --%s' "$PROFILE")" >&2
  exit 1
fi

PROTON_DIR="$(larp_find_proton || true)"
if [[ -z "$PROTON_DIR" ]]; then
  printf 'error: no Steam Proton installation found. Set PROTONPATH=/path/to/proton.\n' >&2
  exit 1
fi

if [[ ! -f "$WINEPREFIX/pfx/system.reg" ]]; then
  printf 'warning: Proton prefix %s is not initialized yet; run %s/setup.sh first for best results.\n' "$WINEPREFIX" "$SCRIPT_DIR" >&2
elif larp_has_old_d3dcompiler; then
  printf 'warning: d3dcompiler_47.dll is an outdated 2013 version; run %s/setup.sh to update it for host ray tracing.\n' "$SCRIPT_DIR" >&2
elif ! larp_has_native_d3dcompiler; then
  printf 'warning: native d3dcompiler_47.dll is not installed in %s/pfx; host ray tracing will stay disabled until %s/setup.sh runs.\n' "$WINEPREFIX" "$SCRIPT_DIR" >&2
fi

if [[ -n "${LARP_RESOLUTION:-}" ]]; then
  printf 'warning: LARP_RESOLUTION=%s is set; Xbox Series X builds allocate a fixed 64 MiB 4K backbuffer arena and can assert on lower resolutions.\n' "$LARP_RESOLUTION" >&2
fi

GPU_VENDOR="$(larp_detect_gpu)"
CPUS="$(nproc 2>/dev/null || echo 8)"
PRELOAD_DEFAULT="$(( (CPUS * 3) / 4 ))"
[[ "$PRELOAD_DEFAULT" -lt 4 ]] && PRELOAD_DEFAULT=4
[[ "$PRELOAD_DEFAULT" -gt 18 ]] && PRELOAD_DEFAULT=18

DSTORAGE_DEFAULT="$(( (CPUS * 2) / 3 ))"
[[ "$DSTORAGE_DEFAULT" -lt 4 ]] && DSTORAGE_DEFAULT=4
[[ "$DSTORAGE_DEFAULT" -gt 16 ]] && DSTORAGE_DEFAULT=16

export GAMEID="${GAMEID:-umu-default}"
export PROTONPATH="$PROTON_DIR"
# When LARP_PIPELINE_BLOBS=0 (#732 RADV/RDNA2 workaround), avoid forcing
# vkd3d-proton's pipeline_library_app_cache unless the user set VKD3D_CONFIG.
_blobs_lower="${LARP_PIPELINE_BLOBS:-1}"
_blobs_lower="${_blobs_lower,,}"
if [[ "$_blobs_lower" != "0" && "$_blobs_lower" != "off" ]]; then
  export VKD3D_CONFIG="${VKD3D_CONFIG:-pipeline_library_app_cache}"
fi

export LARP_CACHE_DIR="${LARP_CACHE_DIR:-$(larp_to_wine_path "$LARP_LINUX_CACHE")}"
export LARP_DATA_DIR="${LARP_DATA_DIR:-$(larp_to_wine_path "$LARP_LINUX_DATA/data")}"

SHADER_REPLACE_DIR="$(larp_find_shader_replace "$LARP_EXE" || true)"
if [[ -n "$SHADER_REPLACE_DIR" && -z "${LARP_SHADER_REPLACE:-}" ]]; then
  export LARP_SHADER_REPLACE
  LARP_SHADER_REPLACE="$(larp_to_wine_path "$SHADER_REPLACE_DIR")"
fi

# Graphics choices (frame rate, upscaler, frame generation, Reflex) are left to
# settings.ini, which the F10 menu and the launcher write: a LARP_* variable
# for them would win over the file at every start. Set them in linux.env only
# to pin one.
# Leave LARP_PRELOAD_THREADS unset unless the user chose one so larp's
# RAM- and UMA-aware worker cap protects 16 GB systems and handhelds (#456, #755).
export LARP_DSTORAGE_WORKERS="${LARP_DSTORAGE_WORKERS:-$DSTORAGE_DEFAULT}"
export LARP_DSTORAGE_CACHE_GB="${LARP_DSTORAGE_CACHE_GB:-64}"

dlss_symlinks=()
case "$GPU_VENDOR" in
  nvidia)
    export PROTON_FORCE_NVAPI="${PROTON_FORCE_NVAPI:-1}"
    export VKD3D_FILTER_DEVICE_NAME="${VKD3D_FILTER_DEVICE_NAME:-NVIDIA}"
    export DXVK_FILTER_DEVICE_NAME="${DXVK_FILTER_DEVICE_NAME:-NVIDIA}"
    export __GL_SHADER_DISK_CACHE="${__GL_SHADER_DISK_CACHE:-1}"
    export __GL_SHADER_DISK_CACHE_SKIP_CLEANUP="${__GL_SHADER_DISK_CACHE_SKIP_CLEANUP:-1}"
    export __GL_SHADER_DISK_CACHE_PATH="${__GL_SHADER_DISK_CACHE_PATH:-$LARP_LINUX_CACHE/gl-shader-cache}"

    if [[ -e "$LARP_LINUX_DLSS_DIR/nvngx_dlss.dll" ]]; then
      export LARP_DLSS_PATH="${LARP_DLSS_PATH:-$(larp_to_wine_path "$LARP_LINUX_DLSS_DIR")}"
      dlss_symlinks+=("$LARP_LINUX_DLSS_DIR/nvngx_dlss.dll")
      if [[ -e "$LARP_LINUX_DLSS_DIR/nvngx_dlssg.dll" ]]; then
        dlss_symlinks+=("$LARP_LINUX_DLSS_DIR/nvngx_dlssg.dll")
      fi
      if [[ -e "$LARP_LINUX_DLSS_DIR/nvngx_dlssd.dll" ]]; then
        dlss_symlinks+=("$LARP_LINUX_DLSS_DIR/nvngx_dlssd.dll")
      fi
    fi
    # DLSS frame generation and Reflex through Streamline (dxvk-nvapi under
    # Proton), with the MFG-Unlocker for RTX 20/30 when it is installed.
    if [[ -z "${LARP_STREAMLINE_DIR:-}" && -f "$LARP_LINUX_RUNTIMES/streamline/sl.interposer.dll" ]]; then
      LARP_STREAMLINE_DIR="$(larp_to_wine_path "$LARP_LINUX_RUNTIMES/streamline")"
      export LARP_STREAMLINE_DIR
    fi
    if [[ -z "${LARP_MFG_UNLOCKER:-}" && -f "$LARP_LINUX_RUNTIMES/mfg/MFGUnlocker.dll" ]]; then
      LARP_MFG_UNLOCKER="$(larp_to_wine_path "$LARP_LINUX_RUNTIMES/mfg/MFGUnlocker.dll")"
      export LARP_MFG_UNLOCKER
    fi
    if [[ -z "${LARP_DLSS_INT8_DIR:-}" && -d "$LARP_LINUX_RUNTIMES/dlss-int8" ]]; then
      LARP_DLSS_INT8_DIR="$(larp_to_wine_path "$LARP_LINUX_RUNTIMES/dlss-int8")"
      export LARP_DLSS_INT8_DIR
    fi
    ;;
  amd)
    export AMD_VULKAN_ICD="${AMD_VULKAN_ICD:-RADV}"
    # FSR 4 in place of FSR 3.1, when this Proton can (larp_proton_has_fsr4).
    if larp_proton_has_fsr4 "$PROTON_DIR"; then
      export PROTON_FSR4_UPGRADE="${PROTON_FSR4_UPGRADE:-1}"
    fi
    if [[ -z "${LARP_FSR_PATH:-}" && -f "$LARP_LINUX_FSR_DIR/amd_fidelityfx_loader_dx12.dll" ]]; then
      LARP_FSR_PATH="$(larp_to_wine_path "$LARP_LINUX_FSR_DIR")"
      export LARP_FSR_PATH
    fi
    if [[ "${LARP_RADV_TRANSFER_QUEUE:-0}" == "1" ]]; then
      case ",${RADV_EXPERIMENTAL:-}," in
        *,transfer_queue,*) ;;
        ,,) export RADV_EXPERIMENTAL="transfer_queue" ;;
        *) export RADV_EXPERIMENTAL="${RADV_EXPERIMENTAL},transfer_queue" ;;
      esac
    fi
    ;;
esac

# FSR, XeSS and SDL3 (gamepads) serve every vendor: point vodka.exe at the
# folders linux/get-runtimes.sh fills, unless linux.env names others.
if [[ -z "${LARP_FSR_PATH:-}" && -f "$LARP_LINUX_FSR_DIR/amd_fidelityfx_loader_dx12.dll" ]]; then
  LARP_FSR_PATH="$(larp_to_wine_path "$LARP_LINUX_FSR_DIR")"
  export LARP_FSR_PATH
fi
if [[ -z "${LARP_XESS_PATH:-}" && -f "$LARP_LINUX_RUNTIMES/xess/libxess.dll" ]]; then
  LARP_XESS_PATH="$(larp_to_wine_path "$LARP_LINUX_RUNTIMES/xess")"
  export LARP_XESS_PATH
fi
if [[ -z "${LARP_SDL_PATH:-}" && -f "$LARP_LINUX_RUNTIMES/SDL3.dll" ]]; then
  LARP_SDL_PATH="$(larp_to_wine_path "$LARP_LINUX_RUNTIMES")"
  export LARP_SDL_PATH
fi

PV_RW="$(larp_collect_pv_paths \
  "$REPO_ROOT" \
  "$GAME_DIR" \
  "$LARP_LINUX_DATA" \
  "$LARP_LINUX_CACHE" \
  "$WINEPREFIX" \
  "$LARP_LINUX_RUNTIMES" \
  "$LARP_LINUX_DLSS_DIR" \
  "$(dirname "$LARP_EXE")" \
  "${EXPOSE[@]}" \
  "${dlss_symlinks[@]}")"
if [[ -n "$PV_RW" ]]; then
  export PRESSURE_VESSEL_FILESYSTEMS_RW="$PV_RW"
fi

LARP_EXE_WIN="$(larp_to_wine_path "$LARP_EXE")"
GAME_EXE_WIN=""
if [[ -n "$GAME_EXE" ]]; then
  GAME_EXE_WIN="$(larp_to_wine_path "$GAME_EXE")"
fi
LOG_WIN="$(larp_to_wine_path "$LARP_LINUX_LOG")"

if [[ "$EXEC" -eq 1 ]]; then
  RUN_ARGS=("${PASS_ARGS[@]}")
else
  RUN_ARGS=("run" "$GAME_EXE_WIN")
  if [[ "$DRY_RUN" -eq 0 ]]; then
    RUN_ARGS+=("--execute")
  fi
  RUN_ARGS+=("${PASS_ARGS[@]}")
fi

# The launcher decides these itself: what it left unset stays unset, whatever
# the defaults above or linux.env would give it.
for key in ${LARP_LINUX_UNSET:-}; do
  if [[ "$key" =~ ^LARP_[A-Z0-9_]+$ ]]; then
    unset "$key"
  fi
done
unset LARP_LINUX_UNSET

if [[ "$PRINT_ENV" -eq 1 ]]; then
  cat <<EOF
GPU vendor:                   $GPU_VENDOR
PROTONPATH:                   $PROTONPATH
WINEPREFIX:                   $WINEPREFIX
LARP_LINUX_DATA:              $LARP_LINUX_DATA
LARP_LINUX_CACHE:             $LARP_LINUX_CACHE
PRESSURE_VESSEL_FILESYSTEMS_RW=${PRESSURE_VESSEL_FILESYSTEMS_RW:-}
LARP_CACHE_DIR:               $LARP_CACHE_DIR
LARP_DATA_DIR:                $LARP_DATA_DIR
LARP_SHADER_REPLACE:          ${LARP_SHADER_REPLACE:-}
LARP_DLSS_PATH:               ${LARP_DLSS_PATH:-}
LARP_STREAMLINE_DIR:          ${LARP_STREAMLINE_DIR:-}
LARP_MFG_UNLOCKER:            ${LARP_MFG_UNLOCKER:-}
LARP_FSR_PATH:                ${LARP_FSR_PATH:-}
LARP_XESS_PATH:               ${LARP_XESS_PATH:-}
LARP_SDL_PATH:                ${LARP_SDL_PATH:-}
LARP_UPSCALER:                ${LARP_UPSCALER:-(settings.ini)}
LARP_FRAME_GENERATION:        ${LARP_FRAME_GENERATION:-(settings.ini)}
LARP_FRAME_RATE:              ${LARP_FRAME_RATE:-(settings.ini)}
LARP_DISPLAY_MODE:            ${LARP_DISPLAY_MODE:-}
LARP_PRELOAD_THREADS:         ${LARP_PRELOAD_THREADS:-}
LARP_DSTORAGE_WORKERS:        ${LARP_DSTORAGE_WORKERS:-}
LARP_EXE_WIN:                 $LARP_EXE_WIN
GAME_EXE_WIN:                 $GAME_EXE_WIN
LOG_WIN:                      $LOG_WIN
EOF
  exit 0
fi

mkdir -p "$(dirname "$LARP_LINUX_LOG")" "$LARP_LINUX_DATA/data" "$LARP_LINUX_CACHE/gl-shader-cache"
: > "$LARP_LINUX_LOG"

BATCH_ARGS=()
for arg in "${RUN_ARGS[@]}"; do
  # Quote any argument that contains spaces for cmd.exe.
  if [[ "$arg" == *[[:space:]]* ]]; then
    BATCH_ARGS+=("\"$arg\"")
  else
    BATCH_ARGS+=("$arg")
  fi
done

BATCH_FILE="$(mktemp -p "$LARP_LINUX_CACHE" vodka-launch.XXXXXX.cmd)"
BATCH_WIN="$(larp_to_wine_path "$BATCH_FILE")"

cat > "$BATCH_FILE" <<EOF
@echo off
"$LARP_EXE_WIN" ${BATCH_ARGS[*]} > "$LOG_WIN" 2>&1
set LARP_RC=%ERRORLEVEL%
echo [vodka exited with code %LARP_RC%] >> "$LOG_WIN"
exit /b %LARP_RC%
EOF

TAIL_PID=""
cleanup() {
  larp_inhibit_idle_stop
  if [[ -n "$TAIL_PID" ]]; then
    kill "$TAIL_PID" 2>/dev/null || true
    wait "$TAIL_PID" 2>/dev/null || true
  fi
  rm -f "$BATCH_FILE"
}
trap cleanup EXIT

if [[ "$NO_TAIL" -eq 0 ]]; then
  tail -n +1 -f "$LARP_LINUX_LOG" &
  TAIL_PID=$!
fi

# Only a game keeps the screen awake (not --exec prepare-shaders and the like).
if [[ "$DRY_RUN" -eq 0 && ( "$EXEC" -eq 0 || " ${RUN_ARGS[*]} " == *" run "*"--execute"* ) ]]; then
  larp_inhibit_idle_start || true
fi

# AMD's FidelityFX frame generation reads the Windows build and does not start on a Windows 10
# build, which is what a Proton prefix reports ("the context could not be made (FidelityFX 6)").
# Report Windows 11 to vodka.exe only (Wine's per-program setting), once per prefix.
# LARP_WIN11=0 leaves the prefix as it is.
if [[ "$DRY_RUN" -eq 0 && "$GPU_VENDOR" == "amd" && -n "${LARP_FSR_PATH:-}" && "${LARP_WIN11:-1}" != "0" ]]     && ! larp_has_win11_appdefault "$WINEPREFIX/pfx/user.reg"; then
  printf 'Reporting Windows 11 to vodka.exe for FSR frame generation (LARP_WIN11=0 skips this)...
'
  if ! umu-run reg add 'HKCU\Software\Wine\AppDefaults\vodka.exe' /v Version /t REG_SZ /d win11 /f >/dev/null 2>&1; then
    printf 'warning: could not set Windows 11 for vodka.exe: FSR frame generation may not start.
' >&2
  fi
fi

# umu-run runs in the background so that a TERM or INT (the launcher's Stop,
# Ctrl+C) reaches the trap at once: bash runs a trap only when the foreground
# command ends. The trap ends vodka.exe itself, inside Proton, by its PID:
# the process whose command line starts with our vodka.exe's Wine path.
UMU_PID=""
STOP_SIGNAL=""
stop_game() {
  local proc argv0 found=0 i
  STOP_SIGNAL="$1"
  printf 'Stopping vodka.exe...\n' >&2
  for proc in /proc/[0-9]*; do
    argv0="$(tr '\0' '\n' < "$proc/cmdline" 2>/dev/null | head -n 1)" || continue
    if [[ "$argv0" == "$LARP_EXE_WIN" ]]; then
      kill -TERM "${proc#/proc/}" 2>/dev/null || true
      found=1
    fi
  done
  # umu-run, started with `&`, ignores SIGINT: once the game has had a few
  # seconds to end inside Proton (none when it was not found), end umu-run.
  if [[ "$found" -eq 1 ]]; then
    for i in $(seq 1 50); do
      kill -0 "$UMU_PID" 2>/dev/null || return 0
      sleep 0.2
    done
  fi
  kill -TERM "$UMU_PID" 2>/dev/null || true
}
trap 'stop_game TERM' TERM
trap 'stop_game INT' INT

set +e
umu-run cmd /c "$BATCH_WIN" &
UMU_PID=$!
UMU_RC=0
while :; do
  wait "$UMU_PID"
  UMU_RC=$?
  # A trapped signal ends `wait` with 128+n while umu-run still runs: wait on.
  kill -0 "$UMU_PID" 2>/dev/null || break
done
trap - TERM INT
set -e

# Stopped by a signal: clean up, then end by that signal as before (a caller
# such as a terminal or a test sees the same exit as without the trap).
if [[ -n "$STOP_SIGNAL" ]]; then
  cleanup
  trap - EXIT
  kill -s "$STOP_SIGNAL" "$$"
fi

sleep 0.2
LARP_RC="$(sed -n 's/^\[vodka exited with code \([0-9-]*\)\].*/\1/p' "$LARP_LINUX_LOG" | tail -n 1 | tr -d '\r')"

# A run that ended before its first frame (#4000): say what is known and which
# Proton to try, whatever the exit status was.
larp_no_first_frame_hint "$LARP_LINUX_LOG" "$PROTON_DIR"

if [[ "$UMU_RC" -ne 0 ]]; then
  exit "$UMU_RC"
fi
if [[ -n "$LARP_RC" && "$LARP_RC" -ne 0 ]]; then
  exit "$LARP_RC"
fi
