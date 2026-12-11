#!/usr/bin/env bash
# Tests linux/run.sh the way the launcher starts it (`--exec`): vodka.exe's
# arguments pass through as they are, the variables the launcher leaves unset
# stay unset (LARP_LINUX_UNSET), only a game keeps the screen awake, and a TERM
# (the launcher's Stop) ends vodka.exe inside Proton and then run.sh.
# umu-run and xset are stand-ins on a private PATH, under `env -i`: no Proton,
# GPU or display is needed.
#
#   ./linux/tests/launcher-exec.sh
#
# No `set -e`: a failed assertion must not stop the ones after it.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
LINUX_SRC="${LINUX_SRC:-$TESTS_DIR/..}"

WORK="$(cd "$(mktemp -d)" && pwd -P)"
cleanup() {
  [[ -z "${KEEP:-}" ]] || { echo "kept $WORK" >&2; return; }
  rm -rf "$WORK"
}
trap cleanup EXIT

FAILED=0
fail() {
  printf 'FAIL: %s\n' "$1" >&2
  FAILED=1
}
assert_eq() {
  local what="$1" expected="$2" actual="$3"
  if [[ "$expected" == "$actual" ]]; then
    printf 'ok: %s\n' "$what"
  else
    fail "$what"
    printf '  expected: %s\n  actual:   %s\n' "$expected" "$actual" >&2
  fi
}

# --- the private PATH -------------------------------------------------------

BIN="$WORK/bin"
mkdir -p "$BIN"
for tool in bash env dirname basename mkdir mktemp rm sed tr realpath cat sleep \
  nproc tail head cut grep awk uname id ls date find sort seq touch wc kill; do
  path="$(command -v "$tool" 2>/dev/null || true)"
  [[ "$path" == /* ]] && ln -s "$path" "$BIN/$tool"
done

# xset: only records that it was called (run.sh keeps the screen awake with it
# on X11 without a desktop).
cat > "$BIN/xset" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$LOG/xset.calls"
if [[ "$*" == q ]]; then
  printf 'Screen Saver:\n  timeout:  600    cycle:  600\nDPMS (Display Power Management Signaling):\n  DPMS is Enabled\n'
fi
EOF

# umu-run: saves the batch file it is given and the LARP_* variables it sees.
# With $FAKE_GAME it starts a stand-in vodka.exe (a process whose command line
# starts with vodka.exe's Wine path, as under Proton) and waits for it.
cat > "$BIN/umu-run" <<'EOF'
#!/usr/bin/env bash
batch="${3:-}"
if [[ "$batch" == 'Z:\'* ]]; then
  unix="${batch#Z:}"
  cat "${unix//\\//}" > "$LOG/batch" 2>/dev/null
fi
env | grep '^LARP_' | sort > "$LOG/env"
if [[ -n "${FAKE_GAME:-}" ]]; then
  (exec -a "$FAKE_GAME" bash -c 'trap "touch \"$LOG/vodka.term\"; exit 143" TERM; touch "$LOG/vodka.started"; sleep 30 & wait')
  exit $?
fi
exit 0
EOF
chmod +x "$BIN/xset" "$BIN/umu-run"

# --- a package the scripts can run in --------------------------------------

REL="$WORK/rel"
mkdir -p "$REL/linux" "$WORK/proton"
cp "$LINUX_SRC/run.sh" "$LINUX_SRC/common.sh" "$REL/linux/"
printf 'binary\n' > "$REL/vodka.exe"
printf 'other\n' > "$WORK/other-vodka.exe"
printf 'proton\n' > "$WORK/proton/proton"
mkdir -p "$WORK/home/larp/pfx/pfx/drive_c/windows/system32"
printf 'reg\n' > "$WORK/home/larp/pfx/pfx/system.reg"
truncate -s 1000000 "$WORK/home/larp/pfx/pfx/drive_c/windows/system32/d3dcompiler_47.dll"
# Runtimes run.sh would point vodka.exe at by itself.
RT="$WORK/home/larp/runtimes"
mkdir -p "$RT/streamline" "$RT/mfg"
printf 'dll\n' > "$RT/streamline/sl.interposer.dll"
printf 'dll\n' > "$RT/mfg/MFGUnlocker.dll"

win() { local p="Z:$1"; printf '%s' "${p//\//\\}"; }
VODKA_WIN="$(win "$REL/vodka.exe")"

# run_exec <name> [VAR=value ...] -- [run.sh args...]: run.sh under `env -i`,
# its exit code in $RC.
run_exec() {
  local name="$1"
  shift
  local -a envs=()
  while [[ $# -gt 0 && "$1" != "--" ]]; do
    envs+=("$1")
    shift
  done
  shift
  LOG="$WORK/log-$name"
  mkdir -p "$LOG"
  env -i PATH="$BIN" HOME="$WORK/home" LARP_HOME="$WORK/home/larp" \
    LARP_LINUX_CONFIG=/dev/null LARP_NO_NIX_AUTO=1 LARP_LINUX_GPU=nvidia \
    PROTONPATH="$WORK/proton" LOG="$LOG" DISPLAY=:fake XDG_SESSION_TYPE=x11 \
    "${envs[@]}" bash "$REL/linux/run.sh" --no-tail "$@" > "$LOG/out" 2> "$LOG/err"
  RC=$?
}

env_has() { grep -q "^$1=" "$LOG/env" && echo yes || echo no; }
batch_line() { grep -F 'vodka.exe' "$LOG/batch" | head -n 1 | tr -d '\r'; }

# --- arguments pass through --------------------------------------------------

run_exec prepare -- --exec -- prepare-shaders 'Z:\games\the game' --pipelines
assert_eq "--exec: exits with vodka.exe's code" "0" "$RC"
assert_eq "--exec: vodka.exe gets the arguments as they are (spaces quoted for cmd.exe)" \
  "\"$VODKA_WIN\" prepare-shaders \"Z:\\games\\the game\" --pipelines > \"$(win "$WORK/home/larp/play.log")\" 2>&1" \
  "$(batch_line)"
assert_eq "--exec prepare-shaders: the screen is not kept awake" "" "$(cat "$LOG/xset.calls" 2>/dev/null)"
assert_eq "--exec: run.sh's own defaults apply when nothing is unset" "yes yes" \
  "$(env_has LARP_STREAMLINE_DIR) $(env_has LARP_MFG_UNLOCKER)"

run_exec exe -- --exec --exe "$WORK/other-vodka.exe" -- config
assert_eq "--exe: that vodka.exe is run" "\"$(win "$WORK/other-vodka.exe")\" config" "$(batch_line | sed 's/ >.*//')"

run_exec missing-exe -- --exec --exe "$WORK/nope.exe" -- config
assert_eq "--exe: a missing file is an error before Proton starts" "1|no" \
  "$RC|$([[ -e "$LOG/env" ]] && echo yes || echo no)"

# --- what the launcher leaves unset stays unset --------------------------------

run_exec unset LARP_LINUX_UNSET="LARP_STREAMLINE_DIR LARP_MFG_UNLOCKER" LARP_CACHE_DIR='Z:\cache' -- \
  --exec -- run 'Z:\g\game_scarlett_master.exe'
assert_eq "LARP_LINUX_UNSET: those variables reach vodka.exe unset" "no no" \
  "$(env_has LARP_STREAMLINE_DIR) $(env_has LARP_MFG_UNLOCKER)"
assert_eq "LARP_LINUX_UNSET: the launcher's own values are kept" "LARP_CACHE_DIR=Z:\\cache" \
  "$(grep '^LARP_CACHE_DIR=' "$LOG/env")"
assert_eq "LARP_LINUX_UNSET itself does not reach vodka.exe" "no" "$(env_has LARP_LINUX_UNSET)"

run_exec unset-bad LARP_LINUX_UNSET='PATH HOME LARP_MFG_UNLOCKER' -- --exec -- config
assert_eq "LARP_LINUX_UNSET: only LARP_ names are unset" "yes no" \
  "$([[ -s "$LOG/batch" ]] && echo yes || echo no) $(env_has LARP_MFG_UNLOCKER)"

# --- a game keeps the screen awake; Stop ends it -------------------------------

LOG="$WORK/log-stop"
mkdir -p "$LOG"
env -i PATH="$BIN" HOME="$WORK/home" LARP_HOME="$WORK/home/larp" \
  LARP_LINUX_CONFIG=/dev/null LARP_NO_NIX_AUTO=1 LARP_LINUX_GPU=nvidia \
  PROTONPATH="$WORK/proton" LOG="$LOG" DISPLAY=:fake XDG_SESSION_TYPE=x11 \
  FAKE_GAME="$VODKA_WIN" \
  bash "$REL/linux/run.sh" --no-tail --exec -- run 'Z:\g\game_scarlett_master.exe' --execute \
  > "$LOG/out" 2> "$LOG/err" &
pid=$!
for _ in $(seq 1 50); do
  [[ -e "$LOG/vodka.started" ]] && break
  sleep 0.1
done
assert_eq "--exec run --execute: the game starts" "yes" "$([[ -e "$LOG/vodka.started" ]] && echo yes || echo no)"
assert_eq "--exec run --execute: the screen is kept awake" "yes" \
  "$(grep -qx 'q' "$LOG/xset.calls" 2>/dev/null && echo yes || echo no)"
start=$SECONDS
kill -TERM "$pid"
wait "$pid"
RC=$?
assert_eq "Stop (TERM): vodka.exe inside Proton is asked to end" "yes" \
  "$([[ -e "$LOG/vodka.term" ]] && echo yes || echo no)"
assert_eq "Stop (TERM): run.sh ends by the signal" "143" "$RC"
assert_eq "Stop (TERM): within a few seconds" "yes" "$([[ $((SECONDS - start)) -le 5 ]] && echo yes || echo no)"
assert_eq "Stop (TERM): no batch file is left behind" "" \
  "$(find "$WORK/home/larp/cache" -name 'vodka-launch.*' 2>/dev/null)"

if [[ "$FAILED" -ne 0 ]]; then
  printf '\nlauncher-exec: FAILED\n' >&2
  exit 1
fi
printf '\nlauncher-exec: all passed\n'
