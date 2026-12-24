#!/usr/bin/env bash
# Compare the filters with plain loops, then time them against
# the same filters written with intrinsics. --check only compares.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kambrc="${KAMBRC:-$here/../../_build/default/src/bin/main.exe}"
grep -qw avx2 /proc/cpuinfo || { echo "This demo needs AVX2" >&2; exit 0; }
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT
"$kambrc" --no-report --target x86-avx2 --schedule source --emit-c \
  "$here/filters.kambr" -o "$tmp/filters.c"
gcc -std=gnu11 -O2 -march=x86-64-v3 "$here/compare.c" "$tmp/filters.c" -o "$tmp/compare"
"$tmp/compare" "$@"
