#!/usr/bin/env bash
# Downloads and verifies the Windows x64 runtimes vodka.exe loads under Proton,
# from their publishers, with the same pinned SHA-256 digests as
# scripts/get-runtimes.ps1. Each component goes into its own folder of the
# runtimes folder (LARP_LINUX_RUNTIMES, by default ~/.local/share/vodka/runtimes),
# laid out as the PowerShell script lays them out beside vodka.exe; linux/run.sh
# points vodka.exe at them.
#
# Authenticode signatures are not checked on Linux: the digests are.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=/dev/null
source "$SCRIPT_DIR/common.sh"

REPO_ROOT="$(larp_repo_root)"
larp_load_config "$REPO_ROOT"

ALL_COMPONENTS=(D3D12 DLSS DLSSRR DLSSINT8 Streamline MFG FSR XeSS SDL3)
# The Agility SDK (D3D12) is left out by default: vkd3d-proton, Proton's D3D12,
# reads neither D3D12SDKVersion nor D3D12SDKPath.
DEFAULT_COMPONENTS=(DLSS Streamline MFG FSR XeSS SDL3)

usage() {
  cat <<EOF
Usage: linux/get-runtimes.sh [options]

Download and verify the runtimes vodka.exe uses (pinned SHA-256 digests) into
$LARP_LINUX_RUNTIMES.

Options:
  --components <list>  Comma-separated: ${ALL_COMPONENTS[*]}
                       (default: ${DEFAULT_COMPONENTS[*]})
  --dest <dir>         Install into <dir> instead (e.g. a vodka-win64 folder)
  --from <dir>         Take files whose SHA-256 matches from <dir> (searched
                       recursively, e.g. an older LarpCity or vodka folder)
                       before downloading anything
  --offline            Download nothing: install only what --from has (files
                       still missing are reported, the rest installed)
  --check              Report what is installed and verified, change nothing
  -n, --dry-run        Say what would be fetched, change nothing
  -h, --help           Show this help message
EOF
}

DEST="$LARP_LINUX_RUNTIMES"
FROM=""
CHECK_ONLY=0
DRY_RUN=0
OFFLINE=0
COMPONENTS=("${DEFAULT_COMPONENTS[@]}")

while [[ $# -gt 0 ]]; do
  case "$1" in
    --components)
      [[ $# -ge 2 ]] || { printf 'error: --components needs a list.\n' >&2; exit 1; }
      IFS=',' read -r -a COMPONENTS <<< "$2"
      shift 2
      ;;
    --dest)
      [[ $# -ge 2 ]] || { printf 'error: --dest needs a folder.\n' >&2; exit 1; }
      DEST="$(larp_abspath "$2")"
      shift 2
      ;;
    --from)
      [[ $# -ge 2 ]] || { printf 'error: --from needs a folder.\n' >&2; exit 1; }
      FROM="$(larp_abspath "$2")"
      [[ -d "$FROM" ]] || { printf 'error: --from %s is not a folder.\n' "$FROM" >&2; exit 1; }
      shift 2
      ;;
    --offline)
      OFFLINE=1
      shift
      ;;
    --check)
      CHECK_ONLY=1
      shift
      ;;
    -n|--dry-run)
      DRY_RUN=1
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

DLSS_BASE='https://github.com/NVIDIA/DLSS/raw/9981c6350dc58c0ce21f024fd65e31e851c31689'
FSR_BASE='https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/raw/7539ae8b6568ad29ed78a753404351daf3b5cca7/Kits/FidelityFX'

# Per component: its label, its folder under the destination ("" = the
# destination itself), either an archive (URL and SHA-256) or a base URL, and
# its files as "name sha256 [source inside the archive or below the base]".
runtime_info() {
  LABEL="" FOLDER="" ARCHIVE="" ARCHIVE_SHA="" BASE="" FILES=()
  case "$1" in
    D3D12)
      LABEL='Microsoft Direct3D 12 Agility SDK 1.620.2'
      FOLDER='D3D12'
      ARCHIVE='https://api.nuget.org/v3-flatcontainer/microsoft.direct3d.d3d12/1.620.2/microsoft.direct3d.d3d12.1.620.2.nupkg'
      ARCHIVE_SHA='70489669C2BBEAF318B62D72B0AC3E753D521387BFC848C9763791C4E920BFCC'
      FILES=(
        'D3D12Core.dll 70A6D47D335B4A15180544C01A35B84474522A369DC582D85FE057313A3AEAA0 build/native/bin/x64/D3D12Core.dll'
        'LICENSE.txt C30B054818F141F016901BBB6260069BED3BDB0EE30BBAD52F389258EC1A50AF'
        'LICENSE-CODE.txt 903DF5512F7D02609FED0C780A9B704F5A3EEB6E4D84EBE42A29845C81899A3C'
      )
      ;;
    DLSS)
      LABEL='NVIDIA DLSS 310.9.16'
      FOLDER='dlss'
      BASE="$DLSS_BASE"
      FILES=(
        'nvngx_dlss.dll D00B5B0AB29C3CA101B70C3A5ECB3A01B7EF33766A3383A28A18623083E6123E lib/Windows_x86_64/rel/nvngx_dlss.dll'
        'LICENSE.txt D4216E39EBEF5F9B50A6712EBB37BEEB5379862A67733A9999C651F21592AAF0'
      )
      ;;
    DLSSRR)
      LABEL='NVIDIA DLSS Ray Reconstruction 310.9.16'
      FOLDER='dlss'
      BASE="$DLSS_BASE/lib/Windows_x86_64/rel"
      FILES=(
        'nvngx_dlssd.dll b49435ae346f227feafe7bbe937d88277ea0ee7323975ec06488f377fdb46cee'
      )
      ;;
    DLSSINT8)
      LABEL='DLSS INT8 Accelerator 0.4.3-bugfix2'
      FOLDER='dlss-int8'
      ARCHIVE='https://github.com/sdli1995/dlssg_for_sm86/releases/download/0.4.3-bugfix2/dlssg-release-0.4.3-bugfix2-x64.zip'
      ARCHIVE_SHA='032735c063d372d52961ca4583d449fa2f800be74d5d6373da3ee9b574bc0860'
      FILES=(
        'dlssg_sm86.dll 898190fe1521027cd6b3a2a881a2558a993be7dbf9c94ec90c6128e36f634a56 version.dll'
        'dlssg_sm86/backend/sm86_backend.dll 2e73ff16db16cf75bd9aecfdbe918520c112db4595572602bab0be311e472fdb'
        'dlssg_sm86/kernels/fg_kernels.dll 1b98a185873edefbfac0fbc2874b1da85289b84c963d340f87c7cc5e7eaff7b3'
        'dlssg_sm86/runtime/nvngx_dlssg.dll cadee1aa6db3907babdc3285da2aebc4553d92b89c38ba3eae8abd8bba1bea72'
        'dlssg_sm86/sr/nvngx_dlss.dll 858ccff96360c3098db9264cd6f13d04a027e09b6ce7ad5bbc297570e824b4f2'
        'dlssg_sm86/sr/sr_kernels.dll da77fb2ee39137145545511b68a179c85942b32615ddc615dcc4807a9c48801c'
        'dlssg_sm86/rr/nvngx_dlssd.dll 8be37e0da7a04852a84e45315f7d231ca59a3c3c71f6b4ea9680e883966b3cbf'
        'dlssg_sm86/rr/rr_kernels.dll 66450c1e516c8341323adb95eb4b872b8165ee6bec0edc0c7919368c94d4cc7a'
        'THIRD_PARTY_NOTICES.txt 4963071aad4988b4b2323a35eb36ae0fbb23faba3d50be03cf0d85313f5206b9'
      )
      ;;
    Streamline)
      LABEL='NVIDIA Streamline 2.14.16'
      FOLDER='streamline'
      ARCHIVE='https://github.com/NVIDIA-RTX/Streamline/releases/download/v2.14.16/streamline-sdk-v2.14.16.zip'
      ARCHIVE_SHA='32041E51DB0CAB709A271B72A352281B690C2ABBD669A827809401A5DD23956B'
      FILES=(
        'sl.interposer.dll B1D7395AEBD7B9722841D64DCF7433680020B6A8E421F851C16D5BA0C2182EDF bin/x64/sl.interposer.dll'
        'sl.common.dll 38EEA3B4209AFC455636EA372B5933D65FCC13BECEC6C84D101DCFC4D8648F75 bin/x64/sl.common.dll'
        'sl.dlss_g.dll 3ED9538DF724993BEA8A050195A6A78B9C8C8A566D5B05ADE477AAB3C390E90F bin/x64/sl.dlss_g.dll'
        'sl.reflex.dll 443577E869352436FF7EC8F4D9C90418D3E95368436CE219261E0F4F07A38122 bin/x64/sl.reflex.dll'
        'sl.pcl.dll 5698C38E722318681F215C9FE68E45B9BEDD51378ACC699D8EEE26E961E57770 bin/x64/sl.pcl.dll'
        'nvngx_dlssg.dll 8D59D49B36410DD6B62FEF2503A5871D347415BD85D943FA0848563A95DD50C7 bin/x64/nvngx_dlssg.dll'
        'license.txt 7B6F23E7D6F3AD6292F9308D2B42CDC3D82AE4E9B2ABB55F230279D83BEDD43D'
        '3rd-party-licenses.md CB251639994465F31D2178C16ACEDF1FF4F9CEF1C370A09782ED36D4C86C1DCA'
        'nvngx_dlss.license.txt 3027F23CA5A46DD9CB8183FBD522983A86F64D7DAAC5982912BF9F214671F294 bin/x64/nvngx_dlss.license.txt'
        'reflex.license.txt EBF83C07FB3B2939908C3795D887AFDE3161C89A28BA391724EFC784CE1BDABE bin/x64/reflex.license.txt'
      )
      ;;
    MFG)
      LABEL='Universal MFG-Unlocker 1.7.3 (dashdogy/MFG-Unlocker)'
      FOLDER='mfg'
      ARCHIVE='https://github.com/dashdogy/MFG-Unlocker/releases/download/v1.7.3/MFGUnlocker-v1.7.3.zip'
      ARCHIVE_SHA='004A22747FD00AA0EA906B5D9A6F2F7EF35578631B7F3849DA73CBA811CD1222'
      FILES=(
        'MFGUnlocker.dll AE31D1D40AD47C017E7A61C94B40EE828475EBC544BF4A84711C70B7FA46DB7C'
      )
      ;;
    FSR)
      LABEL='AMD FidelityFX SDK 2.4.0'
      FOLDER='fsr'
      BASE="$FSR_BASE"
      FILES=(
        'amd_fidelityfx_loader_dx12.dll E2191D3C0828BE45EB8AFFD4E3EC0378F2293ADC345B772A7170EDCF3B021ECB signedbin/amd_fidelityfx_loader_dx12.dll'
        'amd_fidelityfx_upscaler_dx12.dll AAD4FCCCCB29084A655F9A4F9F613BD22C8C03FB4A0F8840148CC6543B4CCACE signedbin/amd_fidelityfx_upscaler_dx12.dll'
        'amd_fidelityfx_framegeneration_dx12.dll E6843252F58B0341A0D80F6A20BC0D840643EE95BC48C22CAC08745344577BB6 signedbin/amd_fidelityfx_framegeneration_dx12.dll'
        'LICENSE.md 32357259B965D6A8001E9E508BA60EDA6034027C5923A7D226FFBAFF813C2BFB docs/license.md'
      )
      ;;
    XeSS)
      LABEL='Intel XeSS SDK 3.0.2'
      FOLDER='xess'
      ARCHIVE='https://github.com/intel/xess/releases/download/v3.0.2/XeSS_SDK_3.0.2.zip'
      ARCHIVE_SHA='88B8A373F30E33F3558A77A93E634F11B8132FC3047EA1A8EDEEAD32B8471990'
      FILES=(
        'libxess.dll 251659DD84A3E84DE67C886A4186E01F3ECA49B00641906FE38BB6B807E5D5B7 bin/libxess.dll'
        'libxess_fg.dll EC5E0C65E075570C6EDE72618BB666D0BE0C2E10B2EA9762C0FE8CB8E375AB27 bin/libxess_fg.dll'
        'libxell.dll D2030DCD694FDA8F2EC7E044B13E6DB8F0B56D4BA9113A5EFAD334E3F3DED8C7 bin/libxell.dll'
        'LICENSE.txt 784BE42C39A4A4D03CF85D88E15E59D75828FCA773CE45B8DBFFFBD7EAF208DF LICENSE.txt'
      )
      ;;
    SDL3)
      LABEL='SDL3 3.4.20'
      FOLDER=''
      ARCHIVE='https://github.com/libsdl-org/SDL/releases/download/release-3.4.20/SDL3-3.4.20-win32-x64.zip'
      ARCHIVE_SHA='368BED8B24E44AD9EA372990814F2343FCFB9E468ABB7F8F4A3BC146C7304752'
      FILES=(
        'SDL3.dll 66844F10251CC1C10619ED5D8E4E3224F564900EE6D69BA87D63DE782ADDAE40'
        'sdl3-license.txt 1C040B8271B37E5076359F8FD54240E371114112924D2DF81EF87C7D6A1DFDFD LICENSE.txt'
      )
      ;;
    *)
      return 1
      ;;
  esac
}

# Whether file $1 exists and has SHA-256 $2 (either case).
verified() {
  [[ -f "$1" ]] || return 1
  local actual
  actual="$(sha256sum "$1" | cut -d ' ' -f 1)"
  [[ "${actual,,}" == "${2,,}" ]]
}

fetch() {
  curl --location --fail --silent --show-error --retry 2 \
    --proto '=https' --proto-redir '=https' --output "$2" "$1"
}

# SHA-256 -> path of every file below --from, filled on first use. Sets
# FOUND (not printed: a $(...) subshell would lose the index each time).
declare -A FROM_INDEX=()
FROM_INDEXED=0
FOUND=""
from_lookup() {
  local want="${1,,}" sum path
  FOUND=""
  [[ -n "$FROM" ]] || return 1
  if [[ "$FROM_INDEXED" -eq 0 ]]; then
    FROM_INDEXED=1
    printf 'Indexing %s for runtime files...\n' "$FROM"
    while IFS= read -r -d '' path; do
      sum="$(sha256sum "$path" | cut -d ' ' -f 1)"
      FROM_INDEX["$sum"]="$path"
    done < <(find "$FROM" -type f \( -iname '*.dll' -o -iname '*.txt' -o -iname '*.md' \) -size -200M -print0 2>/dev/null)
  fi
  [[ -n "${FROM_INDEX[$want]:-}" ]] || return 1
  FOUND="${FROM_INDEX[$want]}"
}

for tool in curl sha256sum unzip; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    printf 'error: %s is required.\n' "$tool" >&2
    exit 1
  fi
done

failed=()
for component in "${COMPONENTS[@]}"; do
  component="${component// /}"
  [[ -n "$component" ]] || continue
  matched=""
  for known in "${ALL_COMPONENTS[@]}"; do
    if [[ "${known,,}" == "${component,,}" ]]; then
      matched="$known"
    fi
  done
  if [[ -z "$matched" ]]; then
    printf 'error: unknown component %s (known: %s).\n' "$component" "${ALL_COMPONENTS[*]}" >&2
    exit 1
  fi
  runtime_info "$matched"
  folder="$DEST${FOLDER:+/$FOLDER}"

  missing=()
  for entry in "${FILES[@]}"; do
    read -r name sum _ <<< "$entry"
    verified "$folder/$name" "$sum" || missing+=("$entry")
  done
  if [[ "${#missing[@]}" -eq 0 ]]; then
    printf '%s: verified in %s\n' "$LABEL" "$folder"
    continue
  fi
  if [[ "$CHECK_ONLY" -eq 1 ]]; then
    printf '%s: %d of %d files missing or changed in %s\n' "$LABEL" "${#missing[@]}" "${#FILES[@]}" "$folder"
    continue
  fi

  # Taken from --from first; whatever is still missing is downloaded.
  found=()
  still=()
  for entry in "${missing[@]}"; do
    read -r name sum _ <<< "$entry"
    if from_lookup "$sum"; then
      found+=("$name $FOUND")
    else
      still+=("$entry")
    fi
  done
  if [[ "$DRY_RUN" -eq 1 ]]; then
    for entry in "${found[@]}"; do
      printf '  %s: would be taken from %s\n' "${entry%% *}" "${entry#* }"
    done
    if [[ "${#still[@]}" -gt 0 && "$OFFLINE" -eq 0 ]]; then
      printf '%s: would download %d file(s) from %s\n' "$LABEL" "${#still[@]}" "${ARCHIVE:-$BASE}"
    fi
    printf '%s: would install %d of %d missing file(s) into %s\n' "$LABEL" \
      "$(( ${#found[@]} + (OFFLINE ? 0 : ${#still[@]}) ))" "${#missing[@]}" "$folder"
    continue
  fi

  # Staged beside the destination (same file system for the final rename,
  # and not /tmp, which is often RAM).
  mkdir -p "$DEST"
  stage="$(mktemp -d "$DEST/.stage.XXXXXX")"
  for entry in "${found[@]}"; do
    name="${entry%% *}"
    mkdir -p "$(dirname "$stage/$name")"
    cp -- "${entry#* }" "$stage/$name"
    printf '  %s: taken from %s\n' "$name" "${entry#* }"
  done

  if [[ "${#still[@]}" -gt 0 && "$OFFLINE" -eq 1 ]]; then
    for entry in "${still[@]}"; do
      read -r name _ <<< "$entry"
      printf '  %s: not in --from, left out (--offline)\n' "$name"
    done
  elif [[ "${#still[@]}" -gt 0 ]]; then
    printf 'Downloading %s...\n' "$LABEL"
    if ! (
      set -e
      if [[ -n "$ARCHIVE" ]]; then
        fetch "$ARCHIVE" "$stage/archive.part"
        if ! verified "$stage/archive.part" "$ARCHIVE_SHA"; then
          printf 'error: the %s archive failed verification.\n' "$LABEL" >&2
          exit 1
        fi
      fi
      for entry in "${still[@]}"; do
        read -r name sum source <<< "$entry"
        source="${source:-$name}"
        mkdir -p "$(dirname "$stage/$name")"
        if [[ -n "$ARCHIVE" ]]; then
          unzip -p "$stage/archive.part" "$source" > "$stage/$name"
        else
          fetch "$BASE/$source" "$stage/$name"
        fi
        if ! verified "$stage/$name" "$sum"; then
          printf 'error: %s failed verification (SHA-256 %s, expected %s).\n' \
            "$name" "$(sha256sum "$stage/$name" | cut -d ' ' -f 1)" "${sum,,}" >&2
          exit 1
        fi
      done
    ); then
      failed+=("$matched")
      rm -rf "$stage"
      continue
    fi
  fi

  installed=0
  for entry in "${missing[@]}"; do
    read -r name _ <<< "$entry"
    [[ -f "$stage/$name" ]] || continue
    installed=$((installed + 1))
    mkdir -p "$(dirname "$folder/$name")"
    mv -f -- "$stage/$name" "$folder/$name.part"
    mv -f -- "$folder/$name.part" "$folder/$name"
  done
  rm -rf "$stage"
  if [[ "$installed" -eq "${#missing[@]}" ]]; then
    printf '%s: verified files are in %s\n' "$LABEL" "$folder"
  else
    printf '%s: %d of %d missing file(s) installed in %s\n' "$LABEL" "$installed" "${#missing[@]}" "$folder"
  fi
done

if [[ "${#failed[@]}" -gt 0 ]]; then
  printf 'error: not installed: %s\n' "${failed[*]}" >&2
  exit 1
fi
