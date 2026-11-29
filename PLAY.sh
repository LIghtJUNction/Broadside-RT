#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: PLAY.sh [--precompile | --precompile-all] <title folder or executable> [victory options]

Runs Broadside-RT under Proton using umu-run. With --precompile it translates
shaders. With --precompile-all it also attempts every known host pipeline.
Both modes keep the title closed.
Full warm-up uses 4 workers unless --jobs is supplied.

D3DCOMPILER_47    Path to a 64-bit Microsoft d3dcompiler_47.dll, version 10.x
VICTORY_EXE       Path to victory.exe (defaults to the file next to PLAY.sh)
PROTONPATH        Proton installation (defaults to Steam's Proton Experimental)
WINEPREFIX        Optional override for the dedicated Proton prefix
BROADSIDE_STATE_DIR  Directory for the launcher, caches and default prefix
__GL_SHADER_DISK_CACHE_SIZE  NVIDIA disk cache limit in bytes (default: 16 GiB)

If supplied, victory options replace the default 1080p/30 FPS preset.
EOF
}

die() { printf '%s\n' "$*" >&2; exit 1; }

action=play
precompile_options=()
case ${1:-} in
  -h|--help) usage; exit 0 ;;
  --precompile) action=precompile; precompile_options=(--shaders-only); shift ;;
  --precompile-all)
    action=precompile
    precompile_options=(--every-pipeline --set VICTORY_WARM_LIBRARY=1 --set VICTORY_WARM_BAD=0)
    shift
    ;;
esac
if (( $# == 0 )); then usage >&2; exit 2; fi

title=$1
shift
if [[ -d $title ]]; then title=$title/game_scarlett_master.exe; fi
[[ -f $title ]] || die "Title executable not found at $title"
title=$(realpath -- "$title")

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
exe=${VICTORY_EXE:-$here/victory.exe}
[[ -f $exe ]] || die 'Put victory.exe beside PLAY.sh or set VICTORY_EXE to its path.'
command -v umu-run >/dev/null || die 'Install umu-launcher and make umu-run available on PATH.'
export PROTONPATH=${PROTONPATH:-$HOME/.local/share/Steam/steamapps/common/Proton - Experimental}

outside_checkout() {
  local path
  path=$(realpath -m -- "$1")
  if [[ -f $here/.victory-root && ( $path == "$here" || $path == "$here/"* ) ]]; then
    die "Use a path outside the source checkout: $path"
  fi
  printf '%s\n' "$path"
}

title=$(outside_checkout "$title")
state=$(outside_checkout "${BROADSIDE_STATE_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/broadside-rt}")
WINEPREFIX=$(outside_checkout "${WINEPREFIX:-$state/prefix}")
__GL_SHADER_DISK_CACHE_PATH=$(outside_checkout "${__GL_SHADER_DISK_CACHE_PATH:-$state/nvidia-cache}")
VKD3D_SHADER_CACHE_PATH=$(outside_checkout "${VKD3D_SHADER_CACHE_PATH:-$state/vkd3d-cache}")

mkdir -p -- "$state"
exec 9>"$state/launch.lock"
flock -n 9 || die 'Broadside-RT or its precompile is already running in this directory.'

runner=$state/runner
mkdir -p -- "$runner"
compiler=${D3DCOMPILER_47:-$runner/d3dcompiler_47.dll}
[[ -f $compiler ]] || die 'Set D3DCOMPILER_47 to the 64-bit Windows 10 or later SDK compiler.'

# Wine's built-in compiler and the Windows 8.1 SDK version cannot build
# cs_5_1 helpers used by indirect draws.
python3 -I - "$compiler" <<'PY'
from pathlib import Path
from struct import unpack_from
import sys

data = Path(sys.argv[1]).read_bytes()
if len(data) < 64 or data[:2] != b"MZ":
    sys.exit("D3DCOMPILER_47 needs a Windows 10 or later x64 SDK DLL.")
pe = unpack_from("<I", data, 60)[0]
fixed_info = data.find(bytes.fromhex("bd 04 ef fe 00 00 01 00"), pe + 24)
if (pe + 24 > len(data) or data[pe:pe + 6] != b"PE\0\0\x64\x86"
        or not unpack_from("<H", data, pe + 22)[0] & 0x2000
        or fixed_info < 0 or fixed_info + 12 > len(data)
        or unpack_from("<I", data, fixed_info + 8)[0] >> 16 < 10):
    sys.exit("D3DCOMPILER_47 needs a Windows 10 or later x64 SDK DLL.")
PY

install_if_changed() {
  local temporary
  if cmp -s -- "$1" "$2"; then return; fi
  temporary=$(mktemp "$2.XXXXXX")
  if ! install -m 644 -- "$1" "$temporary" || ! mv -T -- "$temporary" "$2"; then
    rm -- "$temporary"
    die "Could not install $2"
  fi
}

install_if_changed "$exe" "$runner/victory.exe"
install_if_changed "$compiler" "$runner/d3dcompiler_47.dll"

export WINEPREFIX __GL_SHADER_DISK_CACHE_PATH VKD3D_SHADER_CACHE_PATH
export WINEDLLOVERRIDES="${WINEDLLOVERRIDES:+$WINEDLLOVERRIDES;}d3dcompiler_47=n"
# Warm-up children reopen the executable by its Windows path. Keep the same
# Z: path in play and precompile, even if Proton remaps its optional S: drive.
export PROTON_SET_GAME_DRIVE=0
export NO_COLOR=1
export __GL_SHADER_DISK_CACHE=${__GL_SHADER_DISK_CACHE:-1}
export __GL_SHADER_DISK_CACHE_SIZE=${__GL_SHADER_DISK_CACHE_SIZE:-17179869184}
mkdir -p -- "$WINEPREFIX" "$__GL_SHADER_DISK_CACHE_PATH" "$VKD3D_SHADER_CACHE_PATH"

if (( $# == 0 )); then
  set -- --res 1080to1440 --dlss off --no-framegen-ready --fps 30 --set VICTORY_FULLSCREEN=1
fi
if [[ ${precompile_options[0]:-} == --every-pipeline ]]; then
  worker_options=(--jobs 4)
  for option in "$@"; do
    case $option in
      --jobs|--jobs=*) worker_options=(); break ;;
    esac
  done
  precompile_options+=("${worker_options[@]}")
fi
cd -- "$state"
exec umu-run "$runner/victory.exe" "$action" "Z:${title//\//\\}" "${precompile_options[@]}" \
  --set VICTORY_RETRY_PATCHED_INSN=1 "$@"
