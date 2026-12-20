#!/usr/bin/env bash
# Compile the same Kambr program twice and compare its schedules.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kambrc="${KAMBRC:-$here/../../_build/default/src/bin/main.exe}"
kambrc="$(realpath "$kambrc")"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT

start="$PWD"
if [[ ${1:-} == -* && ( $1 != --check || $# != 1 ) ]]; then
  echo "usage: $0 [--check | FILE ...]" >&2
  exit 2
fi
runner=()
args=()
if [[ -n ${HAESHR_DIR:-} ]]; then
  haeshr="$(realpath "${HAESHR_DIR}")"
  if [[ ! -d $haeshr || ${haeshr##*/} != haeshr ]]; then
    echo "HAESHR_DIR should point to the haeshr checkout" >&2
    exit 1
  fi
  args+=("-collection:vendor=${haeshr%/*}")
fi
for flag in sha_ni ssse3 pclmulqdq bmi1; do
  if ! grep -qw "$flag" /proc/cpuinfo; then
    if [[ ${1:-} == --check && -n ${KAMBR_SDE:-} ]]; then
      runner=("$KAMBR_SDE" -tgl --)
      break
    fi
    echo "Hæshr requires $flag on this CPU" >&2
    exit 1
  fi
done

features=(--target x86-sse2 --x86-features "sha,ssse3,pclmul,bmi1")
cd "${tmp:?}"
for order in source balanced; do
  "$kambrc" "${features[@]}" \
    --schedule "$order" --verify-native "$here/haeshr.kambr" \
    -o "$order.o"
  # Compare actual instructions up to ret. For RIP-relative
  # loads, compare the resolved address in objdump's comment.
  objdump -d -M intel --no-show-raw-insn --disassemble=compress \
    "$order.o" > "$order.asm"
  awk -F '\t' '
    NF >= 2 && !done {
      s = $2
      sub(/\[rip[+-]0x[0-9a-f]+\] *# /, "", s)
      print s
      if (s == "ret") done = 1
    }
    END { if (!done) exit 1 }
  ' "$order.asm" > "$order.instructions"
  LC_ALL=C sort "$order.instructions" > "$order.sorted"
  objcopy --redefine-sym "kambr_sum=$order" \
    --keep-global-symbol="$order" "$order.o"
done
cmp source.sorted balanced.sorted
if cmp -s source.instructions balanced.instructions; then
  echo "both instruction orders are identical" >&2
  exit 1
fi
ar rcs kernels.a source.o balanced.o
if [[ ${1:-} == --check ]]; then
  # Exercise the interpreter's independent word operations
  # on the same multi-block state as the native kernel.
  cp "$here/haeshr.kambr" check.kambr
  cat >> check.kambr <<'KAMBR'

slow main() -> i32:
  data: [48]u32 := [0; 48]
  state_words: [24]u32 := [0; 24]
  v: u32 := 877
  for i from 0 up to 48:
    v <- wrap_add(wrap_mul(v, 1664525), 1013904223)
    data[i] <- v
    if i < 24:
      state_words[i] <- bit_not(v)
  compress(data, state_words, rounds)
  reduce_crc(state_words, reduction)
  for i from 0 up to 24:
    v <- bit_xor(rotate_bits_left(v, 11), state_words[i])
  return bitcast(i32, v)
KAMBR
  reference="$("$kambrc" --interpret --target x86-sse2 check.kambr)"
  "$kambrc" "${features[@]}" --verify-native check.kambr -o check.o
  objcopy --redefine-sym main=probe check.o
  cat > probe.c <<'C'
#include <stdio.h>
int probe(void);
int main(void) {
    printf("%d\n", probe());
    return 0;
}
C
  gcc -O2 -Wall -Wextra -Werror probe.c check.o -o probe
  actual="$("${runner[@]}" ./probe)"
  if [[ "$actual" != "$reference" ]]; then
    echo "interpreter $reference, native $actual" >&2
    exit 1
  fi
fi
cp "$here/benchmark.odin" .
if [[ -n ${HAESHR_DIR:-} ]]; then
  cat > stock.odin <<'ODIN'
package main

import "base:runtime"
import h "vendor:haeshr"

@(init)
register :: proc "contextless" () {
	stock = sum
}

sum :: proc "c" (p: rawptr, n: i32, out: ^Digests) {
	context = runtime.default_context()
	bytes := ([^]u8)(p)[:n]
	out^ = transmute(Digests)h.sum(bytes).hashes
}
ODIN
fi
odin build . -o:speed "${args[@]}" -out:measure
if [[ $# == 0 || $1 == --check ]]; then
  "${runner[@]}" ./measure "$@"
else
  cd "$start"
  for file in "$@"; do
    printf '%s\n' "$file"
    "$tmp/measure" --stdin < "$file"
  done
fi
