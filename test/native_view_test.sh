#!/usr/bin/env bash
# The same C caller checks both orders, including overlapping
# views. The scalar model never sees the allocated registers.
set -euo pipefail
ulimit -c 0
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
kambrc="${KAMBRC:-$root/_build/default/src/bin/main.exe}"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT
declare compiler lanes
declare -a runner
# shellcheck source=test/profile.sh
source "$root/test/profile.sh"

for profile in x86-sse2 x86-avx2 x86-avx512; do
  use_profile "$profile"
  for order in source balanced; do
    "$kambrc" --target "$profile" --schedule "$order" \
      --verify-native "$root/test/abi/native_views.kambr" \
      -o "$tmp/run.o"
    "$compiler" -std=gnu11 -O2 -Wall -Wextra -Werror \
      -DLANES="$lanes" "$root/test/abi/native_views.c" \
      "$tmp/run.o" -o "$tmp/run"
    "${runner[@]}" "$tmp/run"
  done
done

# Comparisons as words of bits. AVX-512F has no racks of bytes
# or 16-bit integers, so it only takes the first two runs.
for profile in x86-sse2 x86-avx2 x86-avx512; do
  use_profile "$profile"
  "$kambrc" --target "$profile" --verify-native \
    "$root/test/abi/native_bits.kambr" -o "$tmp/bits.o"
  narrow=()
  if [[ "$profile" != x86-avx512 ]]; then
    features=()
    [[ "$profile" != x86-sse2 ]] || features=(--x86-features ssse3)
    "$kambrc" --target "$profile" "${features[@]}" --verify-native \
      "$root/test/abi/native_narrow_bits.kambr" -o "$tmp/narrow.o"
    narrow=(-DNARROW "$tmp/narrow.o")
  fi
  "$compiler" -std=gnu11 -O2 -Wall -Wextra -Werror \
    -DLANES="$lanes" "$root/test/abi/native_bits.c" \
    "$tmp/bits.o" "${narrow[@]}" -o "$tmp/bits"
  "${runner[@]}" "$tmp/bits"
done
"$root/demo/filters/run.sh" --check
"$root/demo/haeshr/run.sh" --check

# Exercise both halves of a 16-bit shuffle using the edit
# distance loop. Compare the whole band with the interpreter.
use_profile x86-avx2
cp "$root/demo/levenshtein/distance.kambr" "$tmp/band.kambr"
cat >> "$tmp/band.kambr" <<'KAMBR'

slow main() -> i32:
  text: [128]i16 := [0; 128]
  top: [128]i16 := [0; 128]
  edge: [80]i16 := [0; 80]
  for i from 0 up to 64:
    text[31 + i] <- i16(i % 5 + 1)
    top[i] <- i16((i * 2) % 7)
  for i from 0 up to 32:
    edge[i] <- i16((i * 3) % 5 + 1)
  double_band(text, top, edge)
  v := 0
  for i from 0 up to 80:
    v <- wrap_add(wrap_mul(v, 7), i32(edge[i]))
  return v
KAMBR
expected="$("$kambrc" --interpret --target x86-avx2 "$tmp/band.kambr")"
"$kambrc" --target x86-avx2 --verify-native "$tmp/band.kambr" -o "$tmp/band.o"
objcopy --redefine-sym main=band_result "$tmp/band.o"
cat > "$tmp/result.c" <<'C'
#include <stdio.h>
int band_result(void);
int main(void) {
    printf("%d\n", band_result());
    return 0;
}
C
"$compiler" -O2 -Wall -Wextra -Werror "$tmp/result.c" "$tmp/band.o" \
  -o "$tmp/band"
actual="$("${runner[@]}" "$tmp/band")"
if [[ "$actual" != "$expected" ]]; then
  echo "AVX2 band: interpreter $expected, native $actual" >&2
  exit 1
fi
echo "16-bit AVX2 band agrees with the interpreter"
