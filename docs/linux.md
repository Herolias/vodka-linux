# VODKA on Linux

VODKA builds and runs on Linux. `vodka.exe` is compiled on Linux (cross-compiled for `x86_64-pc-windows-msvc` with `cargo-xwin`) and runs the title inside Proton, whose `vkd3d-proton` turns Direct3D 12 into Vulkan. Everything you touch is native: building, setup, runtime downloads and launching are shell scripts in [`linux/`](../linux), and the launcher builds as a Linux program ([The launcher](#the-launcher)).

Why Proton and not a Linux executable: the title is Windows x86-64 code, and besides the console APIs VODKA implements (`crates/larp-hle`), it calls the host's own `kernel32`, `ntdll`, the C and C++ runtimes, `ws2_32`, XAudio2 and more ([`crates/larp-hle/src/host.rs`](../crates/larp-hle/src/host.rs)). Wine implements those on Linux. A build without it would have to implement them all over again.

The scripts are adapted from LarpCity's Linux build ([larpcity/larp](https://github.com/larpcity/larp), `v1.3.1-linux-rc.4`, GPL-3.0-or-later). VODKA keeps its own prefix, caches and saves (`~/.local/share/vodka`, `~/.cache/vodka`), apart from LarpCity's.

## Requirements

- An NVIDIA RTX card with a recent driver (tested: RTX 4090, 620.85.02). As on Windows, VODKA targets NVIDIA. AMD cards run through RADV (the scripts handle them as LarpCity's do), but AMD is untested here.
- [`umu-launcher`](https://github.com/Open-Wine-Components/umu-launcher) and a Proton: **GE-Proton 11-16 or newer** (tested: GE-Proton11-17) or Proton Experimental. Stable Proton 11.0 and older GE-Proton builds ship a shader converter that some of the title's shaders fail on.
- `winetricks` (for Microsoft's `d3dcompiler_47.dll`; host ray tracing needs it), `curl`, `unzip`, `sha256sum`.
- To build from source as well: `rustup`, `cargo-xwin`, `clang-cl`, `lld-link`, `llvm-lib` and Microsoft's `dxc` (see [Building](#building)).

## Quick start (release package)

Extract `vodka-linux-x64.tar.gz` to a folder outside your game directory:

```bash
cd vodka-linux-x64
./linux/setup.sh
./linux/run.sh "/path/to/your/game"
```

`setup.sh` makes the Proton prefix, installs `d3dcompiler_47.dll`, and downloads the runtimes (DLSS, Streamline, MFG-Unlocker, FSR, XeSS, SDL3) from their publishers, checking each against the same pinned SHA-256 as `scripts/get-runtimes.ps1`. `run.sh` takes the game's folder or its `game_scarlett_master.exe`. Add `--console series-s` after the game path for 6 to 12 GB cards.

Coming from LarpCity or a Windows VODKA folder? Reuse the DLLs you already have instead of downloading them:

```bash
./linux/setup.sh --runtimes-from ~/Downloads/Larp
```

Any file whose SHA-256 matches a pinned one is copied; the rest is downloaded (add `--offline` to download nothing).

To start with no arguments, put your game path (and anything else) in `~/.config/vodka/linux.env`. Copy [`linux/config.example.env`](../linux/config.example.env) to get started:

```bash
LARP_GAME_EXE="$HOME/Games/Grand Theft Auto VI/game/game_scarlett_master.exe"
PROTONPATH="$HOME/.local/share/Steam/compatibilitytools.d/GE-Proton11-17-x86_64"
```

## Where things are

| What | Where |
| --- | --- |
| Proton prefix | `~/.local/share/vodka/pfx` |
| Saves, `settings.ini` | `~/.local/share/vodka/data` |
| Log of the last run | `~/.local/share/vodka/play.log` |
| Runtimes (DLSS, Streamline, …) | `~/.local/share/vodka/runtimes` |
| Shader, pipeline and storage caches | `~/.cache/vodka` |
| Settings for the scripts | `~/.config/vodka/linux.env` |

`LARP_HOME` puts the data and the caches under one folder; `LARP_LINUX_DATA`, `LARP_LINUX_CACHE` and `LARP_LINUX_RUNTIMES` move them one by one. All of them must be outside the source checkout (`.larp-root`).

## Settings

Graphics settings (upscaler, frame generation, Reflex, frame-rate cap, post-processing) live in `settings.ini` in the data folder, as on Windows: change them in the game's **F10** menu or in the launcher. `run.sh` does not set them, because a `LARP_*` variable wins over the file at every start. Set one in `linux.env` only to pin it.

What `run.sh` sets: the Wine paths of the data, cache, shader and runtime folders, `PROTON_FORCE_NVAPI=1` (DLSS, Reflex and Streamline through dxvk-nvapi), vkd3d-proton's pipeline cache inside VODKA's own, and the NVIDIA driver's shader cache under `~/.cache/vodka/gl-shader-cache`. `./linux/run.sh --print-env` shows everything it would use, without starting anything.

While the game runs, `run.sh` keeps the screen from blanking (gamepad input does not count as activity): `LARP_LINUX_INHIBIT_IDLE=0` turns that off.

## What works under Proton

Tested on an RTX 4090 (driver 620.85.02) with GE-Proton11-17, from the start to the title's menus (Legal Notices), from `run.sh` and from the launcher. Started and working, by the log and the captured frames:

- the D3D12 device and the D3D12.X layer on vkd3d-proton, with buffer views by byte offset (`ID3D12Device15`)
- host ray tracing (with `d3dcompiler_47.dll` from `setup.sh`)
- the replacement shaders, the pipeline warm-up and Prepare Shaders
- a steady 30 fps on the landing screen and menus, gamepad prompts
- loading DLSS (preset K) and Ray Reconstruction through Proton's NGX, FSR 3.1 with its frame generation, and Streamline (DLSS frame generation, Reflex)

Not part of that test: gameplay in the world, so DLSS, FSR and frame generation at work, mouse and keyboard, and the F9/F10 overlays. Report what you find there.

**The first start takes minutes:** the title's first pipelines are made before the landing screen (about 57,000, the banner counts them down); later starts reuse `~/.cache/vodka`. Prepare Shaders in the launcher (or `run.sh --exec -- prepare-shaders "Z:\path\to\game" --pipelines`) does the same ahead of play.

Not the same as on Windows:

- **SDL3 gamepads:** `SDL3.dll` from `get-runtimes.sh` gives DualSense/DualShock 4 support; without it, pads come through XInput (Proton maps most pads to it).
- **Streamline's Reflex sync for frame generation** is not in dxvk-nvapi (`NvAPI_D3D_SetReflexSync`). Streamline reports it at every present; VODKA logs the message once and then at its 10th, 100th, … repeat.
- **The NVIDIA shader profile** (`vodka.exe nvprofile`, the launcher's PC Setup) is Windows-only: the Linux driver has no such profile. `run.sh` turns the driver's own shader disk cache on instead.
- **The Direct3D 12 Agility SDK** is not used: vkd3d-proton is the Direct3D 12. Neither `get-runtimes.sh` nor the launcher installs it.

## The launcher

The launcher builds for Linux as well (`./linux/build.sh --launcher`, packed as `vodka-launcher` beside `vodka.exe` with `--package`). Start it from the package folder, or from a checkout at `launcher/src-tauri/target/release/larp-launcher`; it finds `vodka.exe` beside it or in the checkout's `target/`.

To start it from the application menu, run `./linux/desktop-entry.sh` once in the package folder: it adds **VODKA** (under Games) with its icon, for your user only. Run it again after moving the folder; `--remove` takes the entry out.

On Linux it works through the same scripts:

- **Play** and **Prepare Shaders** run `vodka.exe` through `linux/run.sh --exec`: the same Proton, prefix, `linux.env` and NVIDIA settings as a start from a terminal. The game's log comes into the Console tab. **Stop** ends `vodka.exe` inside Proton and waits for Proton to close (a second Stop ends the script at once).
- It uses the scripts' folders unless you choose others: saves and `settings.ini` in `~/.local/share/vodka/data`, caches in `~/.cache/vodka`, runtimes in `~/.local/share/vodka/runtimes`. What the launcher decides (runtimes, frame generation, ray tracing, …) wins over `linux.env`. Its own settings are in `~/.config/app.skuza.vodka`.
- **PC Setup** checks the graphics card and driver (`nvidia-smi`), Proton, the prefix and `d3dcompiler_47.dll` (**Set up Proton** runs `setup.sh`), the game files, the shaders, controller remappers, RAM and disk. The Windows-only checks (pagefile, NVIDIA profile, GPU preference, GPU scheduling) are not shown. Its LarpCity import also looks in `~/.local/share/larp` and in Proton prefixes.
- **Runtimes** installs into `~/.local/share/vodka/runtimes`, where `run.sh` looks too.
- **Updates** are checked, but installed by hand: the release archive is the Windows build. `git pull` and `./linux/build.sh` in a checkout, or extract `vodka.exe` and `shader-replace/` from the new `vodka-win64.zip` over your folder.

To build it you need, besides the tools in [Building](#building): Node.js, [pnpm](https://pnpm.io) (`build.sh` falls back to `corepack` or `npx`), and WebKitGTK 4.1 with librsvg: `sudo dnf install webkit2gtk4.1-devel librsvg2-devel` (Fedora), `sudo pacman -S webkit2gtk-4.1 librsvg` (Arch), `sudo apt install libwebkit2gtk-4.1-dev librsvg2-dev` (Debian/Ubuntu).

## Building

```bash
./linux/build.sh --install-toolchain   # once: Rust 1.98.1 and its Windows MSVC target
./linux/build.sh                       # vodka.exe and target/shader-replace
./linux/build.sh --package             # and dist/vodka-linux-x64(.tar.gz)
./linux/build.sh --launcher --package  # with the launcher in the package
```

`--diag` and `--tracy` build the diagnostics and profiling builds. `./linux/build.sh --check-deps` lists what is missing. Tools:

- **Rust:** [rustup](https://rustup.rs); the toolchain comes from `rust-toolchain.toml`. `build.sh` puts rustup's `cargo` and `rustc` first for the build, so a distribution's own Rust elsewhere on `PATH` does not get in the way.
- **cargo-xwin:** `cargo install --locked cargo-xwin`. On first use it downloads Microsoft's MSVC CRT and Windows SDK headers and libraries into `~/.cache/cargo-xwin`, accepting Microsoft's license for them.
- **clang-cl, lld-link, llvm-lib:** `sudo dnf install clang lld llvm` (Fedora), `sudo pacman -S clang lld llvm` (Arch), `sudo apt install clang lld llvm` (Debian/Ubuntu). `build.sh` also finds them in `llvm-config --bindir`, `/usr/lib/llvm-*/bin`, `/usr/lib64/llvm*/bin` and ROCm's LLVM (`/usr/lib64/rocm/llvm/bin`).
- **dxc:** the Linux release from [DirectXShaderCompiler](https://github.com/microsoft/DirectXShaderCompiler/releases) (`linux_dxc_*.tar.gz`). Unpack it to `~/.local/opt/dxc-<version>`, put `dxc` on `PATH`, or set `DXC=/path/to/dxc`.

`linux/run.sh` runs `target/x86_64-pc-windows-msvc/<profile>/vodka.exe` of the checkout (`--profile diag` for the diagnostics build), or `vodka.exe` beside `linux/` in a package. `--exe <path>` picks another; `--exec -- <args>` passes arguments to `vodka.exe` as they are (the launcher starts it this way).

## Troubleshooting

- **`play.log`** in `~/.local/share/vodka` has the whole run. Look for `swap chain: presenting` (the first picture), `host ray tracing: on`, and `stall:` lines. Read it before sharing it: it contains your user name in paths.
- **No picture, then a crash after 20 to 30 s:** try another Proton (`PROTONPATH=...GE-Proton11-17... ./linux/run.sh`). `run.sh` says so after such a run and names an installed GE-Proton.
- **Host ray tracing off / shader compile errors:** run `./linux/setup.sh` again (`--force-d3dcompiler` reinstalls the DLL).
- **The same long stalls every session (NVIDIA):** quit, move `~/.cache/vodka/gl-shader-cache` aside, start again; the driver rebuilds its cache.
- **Saves from LarpCity:** the launcher's PC Setup imports them (it backs up VODKA's own first). By hand: copy the profile folder (e.g. `7952987A`) from LarpCity's data folder into `~/.local/share/vodka/data`, after backing up VODKA's own.
- **Tests of the scripts:** `bash linux/tests/proton-selection.sh`, `bash linux/tests/inhibit-idle.sh` and `bash linux/tests/launcher-exec.sh` and `bash linux/tests/desktop-entry.sh` (no Steam, GPU or game needed).
