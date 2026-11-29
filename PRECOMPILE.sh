#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: PRECOMPILE.sh [--shaders-only] <title folder or executable> [victory options]

Precompiles shaders and every known host pipeline under Proton with 4 workers
by default. Pass --jobs N after the title path to change the worker count.
With --shaders-only, only shaders are translated. The title stays closed.
Uses the same compiler, Proton prefix, and caches as PLAY.sh.
EOF
}

mode=--precompile-all
case ${1:-} in
  -h|--help) usage; exit 0 ;;
  --shaders-only) mode=--precompile; shift ;;
esac
if (( $# == 0 )); then usage >&2; exit 2; fi

here=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
exec "$here/PLAY.sh" "$mode" "$@"
