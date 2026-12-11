#!/usr/bin/env bash
# Cross-compiles vodka.exe (x86_64-pc-windows-msvc) and its replacement shaders
# on Linux with cargo-xwin, clang-cl, lld-link and dxc, then optionally packs a
# Linux release folder (vodka.exe, shader-replace/, linux/, docs), and builds
# the launcher for Linux with --launcher.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/common.sh"

REPO_ROOT="$(larp_repo_root)"
TOOLCHAIN="$(larp_toolchain_channel "$REPO_ROOT")"
TARGET="x86_64-pc-windows-msvc"

PROFILE="release"
FEATURES=()
INSTALL_TOOLCHAIN=0
CHECK_DEPS=0
PACKAGE=0
LAUNCHER=0
CARGO_ARGS=()

usage() {
  cat <<EOF
Usage: linux/build.sh [options] [-- cargo-args...]

Cross-compile vodka.exe ($TARGET) and the replacement shaders on Linux.

Options:
  --diag               Build with profile 'diag' and '--features diagnostics'
  --tracy              Build with profile 'tracy' and '--features tracy'
  --package            Then pack dist/vodka-linux-x64 and its .tar.gz
  --launcher           Also build the launcher for Linux (and pack it with
                       --package); needs Node.js, pnpm and WebKitGTK 4.1
  --install-toolchain  Install Rust $TOOLCHAIN and its $TARGET target with rustup
  --check-deps         Verify the build tools and Rust target, then exit
  -h, --help           Show this help message

Tools: rustup, cargo-xwin, clang-cl, lld-link, llvm-lib, dxc. LLVM tools are
also looked for outside PATH (llvm-config, /usr/lib*/llvm*/bin, ROCm's LLVM),
and dxc in \$DXC and ~/.local/opt/dxc*/bin.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --diag) PROFILE="diag"; FEATURES+=(diagnostics); shift ;;
    --tracy) PROFILE="tracy"; FEATURES+=(tracy); shift ;;
    --package) PACKAGE=1; shift ;;
    --launcher) LAUNCHER=1; shift ;;
    --install-toolchain) INSTALL_TOOLCHAIN=1; shift ;;
    --check-deps) CHECK_DEPS=1; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; CARGO_ARGS+=("$@"); break ;;
    *) CARGO_ARGS+=("$1"); shift ;;
  esac
done

# rustup's proxies first, so that the toolchain rust-toolchain.toml pins wins
# over a distribution's cargo and rustc for this build.
CARGO_BIN="${CARGO_HOME:-$HOME/.cargo}/bin"
if [[ -x "$CARGO_BIN/rustup" ]]; then
  export PATH="$CARGO_BIN:$PATH"
fi

# LLVM's MSVC-style tools: distributions install them under a versioned or
# vendor folder that is often not on PATH (Fedora's ROCm LLVM, Debian's
# /usr/lib/llvm-N). The first folder with all of them is appended to PATH.
llvm_tools=(clang-cl lld-link llvm-lib)
have_llvm_tools() {
  local tool
  for tool in "${llvm_tools[@]}"; do
    command -v "$tool" >/dev/null 2>&1 || return 1
  done
}
if ! have_llvm_tools; then
  candidates=()
  if command -v llvm-config >/dev/null 2>&1; then
    candidates+=("$(llvm-config --bindir 2>/dev/null || true)")
  fi
  while IFS= read -r dir; do
    candidates+=("$dir")
  done < <(compgen -G '/usr/lib/llvm-*/bin' 2>/dev/null | sort -Vr; compgen -G '/usr/lib64/llvm*/bin' 2>/dev/null | sort -Vr)
  candidates+=(/usr/lib64/rocm/llvm/bin /opt/rocm/llvm/bin)
  for dir in "${candidates[@]}"; do
    [[ -n "$dir" && -d "$dir" ]] || continue
    # clang-cl may already be on PATH (a newer clang); lld-link and llvm-lib
    # are what is usually missing.
    if [[ -x "$dir/lld-link" && -x "$dir/llvm-lib" ]]; then
      export PATH="$PATH:$dir"
      have_llvm_tools && break
    fi
  done
fi

if [[ -z "${DXC:-}" ]]; then
  if command -v dxc >/dev/null 2>&1; then
    DXC="$(command -v dxc)"
  else
    DXC="$( (compgen -G "$HOME/.local/opt/dxc*/bin/dxc" 2>/dev/null || true) | sort -Vr | head -n 1)"
  fi
fi

missing=()
for tool in rustup cargo-xwin "${llvm_tools[@]}"; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if [[ -z "${DXC:-}" || ! -x "$DXC" ]]; then
  missing+=(dxc)
fi

# The launcher: pnpm itself, else through corepack or npx (which fetch it).
PNPM=()
if [[ "$LAUNCHER" -eq 1 ]]; then
  if command -v pnpm >/dev/null 2>&1; then
    PNPM=(pnpm)
  elif command -v corepack >/dev/null 2>&1; then
    PNPM=(corepack pnpm)
  elif command -v npx >/dev/null 2>&1; then
    PNPM=(npx --yes pnpm@10)
  fi
  command -v node >/dev/null 2>&1 || missing+=(node)
  [[ "${#PNPM[@]}" -gt 0 ]] || missing+=(pnpm)
  if ! pkg-config --exists webkit2gtk-4.1 librsvg-2.0 2>/dev/null; then
    missing+=("webkit2gtk-4.1/librsvg development files")
  fi
fi
if [[ "${#missing[@]}" -gt 0 ]]; then
  printf 'error: missing build tool(s): %s\n\n' "${missing[*]}" >&2
  cat >&2 <<EOF
  rustup:      https://rustup.rs (then: $0 --install-toolchain)
  cargo-xwin:  cargo install --locked cargo-xwin   (or your distribution's package)
  clang-cl, lld-link, llvm-lib:
    Fedora:        sudo dnf install clang lld llvm
    Arch:          sudo pacman -S clang lld llvm
    Debian/Ubuntu: sudo apt install clang lld llvm
  dxc:         https://github.com/microsoft/DirectXShaderCompiler/releases
               (linux_dxc_*.tar.gz; unpack to ~/.local/opt/dxc-<version>, or set DXC=/path/to/dxc)
EOF
  if [[ "$LAUNCHER" -eq 1 ]]; then
    cat >&2 <<EOF
  launcher (--launcher): Node.js and pnpm (https://pnpm.io), and
    Fedora:        sudo dnf install webkit2gtk4.1-devel librsvg2-devel
    Arch:          sudo pacman -S webkit2gtk-4.1 librsvg
    Debian/Ubuntu: sudo apt install libwebkit2gtk-4.1-dev librsvg2-dev
EOF
  fi
  exit 1
fi
export DXC

if ! rustup target list --installed --toolchain "$TOOLCHAIN" 2>/dev/null | grep -qx "$TARGET"; then
  if [[ "$INSTALL_TOOLCHAIN" -eq 1 ]]; then
    printf 'Installing Rust %s with target %s...\n' "$TOOLCHAIN" "$TARGET"
    rustup toolchain install "$TOOLCHAIN" --profile minimal --target "$TARGET" --component rustfmt,clippy
  else
    printf 'error: Rust %s with target %s is not installed.\n' "$TOOLCHAIN" "$TARGET" >&2
    printf 'Run: %s --install-toolchain\n' "$0" >&2
    exit 1
  fi
fi

if [[ "$CHECK_DEPS" -eq 1 ]]; then
  printf 'OK: Rust %s (%s), cargo-xwin %s, %s, %s, %s, dxc %s\n' "$TOOLCHAIN" "$TARGET" \
    "$(cargo-xwin --version 2>/dev/null | awk '{print $2}')" \
    "$(command -v clang-cl)" "$(command -v lld-link)" "$(command -v llvm-lib)" "$DXC"
  exit 0
fi

export RUSTUP_TOOLCHAIN="$TOOLCHAIN"
# The Windows release build's CPU baseline (scripts/build-release.ps1).
RUSTFLAGS="${RUSTFLAGS:--C target-cpu=x86-64-v3}"
# Keep this machine's folders out of the binaries (the source paths of panic
# messages): home, Cargo's registry and this checkout become /build, /cargo
# and /vodka. rustc gives the last matching prefix precedence, so the most
# specific comes last. RUSTFLAGS is split at spaces: a folder with a space in
# its path keeps its name.
for remap in "$HOME=/build" "${CARGO_HOME:-$HOME/.cargo}=/cargo" "$REPO_ROOT=/vodka"; do
  if [[ "$remap" != *[[:space:]]* ]]; then
    RUSTFLAGS+=" --remap-path-prefix=$remap"
  fi
done
export RUSTFLAGS
if [[ -z "${VODKA_BUILD_ID:-}" ]] && command -v git >/dev/null 2>&1; then
  if commit="$(git -C "$REPO_ROOT" rev-parse --short=12 HEAD 2>/dev/null)"; then
    export VODKA_BUILD_ID="linux-$commit"
  fi
fi

build_cmd=(cargo xwin build --profile "$PROFILE" -p larp --target "$TARGET" --xwin-arch x86_64)
if [[ "${#FEATURES[@]}" -gt 0 ]]; then
  build_cmd+=(--features "$(IFS=,; printf '%s' "${FEATURES[*]}")")
fi
build_cmd+=("${CARGO_ARGS[@]}")

cd "$REPO_ROOT"
"${build_cmd[@]}"

exe="$REPO_ROOT/target/$TARGET/$PROFILE/vodka.exe"
if [[ ! -f "$exe" ]]; then
  printf 'error: the build finished but %s was not produced.\n' "$exe" >&2
  exit 1
fi
shaders="$REPO_ROOT/target/shader-replace"
dxil_count="$(find "$shaders" -maxdepth 1 -type f -name '*.dxil' 2>/dev/null | wc -l)"
printf 'Built: %s (%s compiled replacement shaders in %s)\n' "$exe" "$dxil_count" "$shaders"

launcher_bin=""
if [[ "$LAUNCHER" -eq 1 ]]; then
  # The frontend first (tauri.conf.json's own beforeBuildCommand calls a bare
  # `pnpm`, which may not be on PATH), then the Rust side for this host.
  (
    cd "$REPO_ROOT/launcher"
    "${PNPM[@]}" install --frozen-lockfile
    "${PNPM[@]}" build
    "${PNPM[@]}" tauri build --no-bundle -c '{"build":{"beforeBuildCommand":""}}'
  )
  launcher_bin="$REPO_ROOT/launcher/src-tauri/target/release/larp-launcher"
  if [[ ! -x "$launcher_bin" ]]; then
    printf 'error: the launcher build finished but %s was not produced.\n' "$launcher_bin" >&2
    exit 1
  fi
  printf 'Built: %s\n' "$launcher_bin"
fi

if [[ "$PACKAGE" -eq 0 ]]; then
  exit 0
fi

# A folder laid out like vodka-win64 (vodka.exe at its root, shader-replace/
# beside it) plus this linux/ folder, so linux/run.sh finds ../vodka.exe.
dist="$REPO_ROOT/dist"
name="vodka-linux-x64"
stage="$dist/.$name.part"
rm -rf "$stage"
mkdir -p "$stage/shader-replace" "$stage/linux/tests" "$stage/docs" "$stage/licenses"
cp "$exe" "$stage/vodka.exe"
if [[ -n "$launcher_bin" ]]; then
  cp "$launcher_bin" "$stage/vodka-launcher"
  # The menu entry's icon (linux/desktop-entry.sh).
  cp "$REPO_ROOT/launcher/src-tauri/icons/icon.png" "$stage/linux/vodka.png"
fi
find "$shaders" -maxdepth 1 -type f -regextype posix-extended \
  -regex '.*/[0-9a-f]{16}\.(compute|pixel|vertex|mesh)\.(dxil|views|interface)' \
  -exec cp -t "$stage/shader-replace" {} +
cp "$SCRIPT_DIR"/*.sh "$SCRIPT_DIR/config.example.env" "$stage/linux/"
cp "$SCRIPT_DIR"/tests/*.sh "$stage/linux/tests/"
cp "$REPO_ROOT/docs/linux.md" "$stage/docs/"
cp "$REPO_ROOT/LICENSE" "$REPO_ROOT/README.md" "$REPO_ROOT/CHANGELOG.md" "$stage/"
cp "$REPO_ROOT/crates/larp-gpu/d3d12ma/LICENSE.txt" "$stage/licenses/D3D12MA-LICENSE.txt"
cp "$REPO_ROOT/crates/larp-gpu/d3d12ma/NOTICES.txt" "$stage/licenses/D3D12MA-NOTICES.txt"
cp "$REPO_ROOT/crates/larp-ultrawide/CREDITS.txt" "$stage/licenses/VI-Ultrawide-CREDITS.txt"
rm -rf "${dist:?}/$name"
mv "$stage" "$dist/$name"
tar -C "$dist" -czf "$dist/$name.tar.gz" "$name"
(cd "$dist" && sha256sum "$name.tar.gz" > "$name.tar.gz.sha256")
printf 'Packed: %s (and .tar.gz, .sha256)\n' "$dist/$name"
