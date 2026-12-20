#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kambrc="${KAMBRC:-$here/../../_build/default/src/bin/main.exe}"
all=false
if [[ ${1:-} == --all ]]; then
  all=true
  shift
fi
if (( $# < 1 || $# > 2 )) || [[ $all == true && $# != 2 ]]; then
  echo "usage: $0 [--all] languages/levenshtein [comparison.mk]" >&2
  exit 2
fi
src="$(realpath "$1")"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT

"$kambrc" --target x86-avx2 --verify-native "$here/distance.kambr" \
  -o "$tmp/distance.o"
flags=(-std=gnu11 -O3 -march=native -Wall -Wextra -Werror)
gcc "${flags[@]}" -Dmain=legacy_main -c "$src/c/legacy/code.c" \
  -o "$tmp/c.o"
link_driver() {
  local impl="$1"
  shift
  gcc "${flags[@]}" "$here/compare.c" "$tmp/c.o" "$@" \
    -o "$tmp/$impl"
}
link_driver kambr "$tmp/distance.o"

variants=(c kambr)
if [[ -n ${2:-} ]]; then
  {
    echo 'import std.time'
    cat "$2"
    echo
    cat "$here/driver.mk"
  } > "$tmp/main.mk"
  mk build --release --cpu native -o "$tmp/mkbench" "$tmp/main.mk"
  variants+=(simd scalar)
fi
if "$all"; then
  # Use each project's distance routine with the same two pair
  # orders as the C and Kambr programs.
  mkdir "$tmp/odin-src"
  sed '/^main :: proc/,$d' "$src/odin/code.odin" > "$tmp/odin-src/pair.odin"
  cp "$here/driver.odin" "$tmp/odin-src/"
  odin build "$tmp/odin-src" -no-entry-point -reloc-mode:pic \
    -build-mode:obj -microarch:native -o:speed -out:"$tmp/odin.o"
  link_driver odin "$tmp/odin.o" -lm -pthread

  cp "$here/driver.zig" "$src/zig/levenshtein.zig" "$tmp/"
  zig build-obj -fPIC -O ReleaseFast -mcpu native \
    "$tmp/driver.zig" -femit-bin="$tmp/zig.o"
  link_driver zig "$tmp/zig.o"

  cp "$here/driver.rs" "$tmp/"
  cat > "$tmp/Cargo.toml" <<TOML
[package]
name = "pair_driver"
edition = "2021"
[lib]
path = "driver.rs"
crate-type = ["staticlib"]
[dependencies]
levenshtein = { path = '$src/rust' }
[profile.release]
lto = true
codegen-units = 1
panic = "abort"
TOML
  RUSTFLAGS='-C target-cpu=native' cargo build --release \
    --target-dir "$tmp/target" --manifest-path "$tmp/Cargo.toml"
  link_driver rust "$tmp/target/release/libpair_driver.a" -ldl -lm -pthread
  variants=(c kambr simd rust zig scalar odin)
fi
for set in current legacy; do
  if [[ $set == current ]]; then
    mapfile -t words < "$src/levenshtein-words.txt"
  else
    tr -s '[:space:]' '\n' < "$src/input.txt" > "$tmp/words"
    mapfile -t words < "$tmp/words"
  fi
  for round in {0..6}; do
    for i in "${!variants[@]}"; do
      index=$(((i+round)%${#variants[@]}))
      impl="${variants[index]}"
      case "$impl" in
        c|kambr) program="$tmp/kambr" ;;
        simd|scalar) program="$tmp/mkbench" ;;
        *) program="$tmp/$impl" ;;
      esac
      "$program" "$set" "$impl" "${words[@]}" > "$tmp/result"
      # Compare all four result arrays, including the warm-up.
      awk '$1 != "trial"' "$tmp/result" > "$tmp/pairs"
      if [[ $round == 0 && $impl == c ]]; then
        cp "$tmp/pairs" "$tmp/reference"
      fi
      cmp "$tmp/reference" "$tmp/pairs"
      awk '/^trial [1-3] / {print $3}' "$tmp/result" \
        >> "$tmp/$set.$impl"
    done
  done
  for impl in "${variants[@]}"; do
    sort -n "$tmp/$set.$impl" | awk -v s="$set" -v b="$impl" '
      NR == 11 {printf "%s %s %.3f ms\n", s, b, $1/1e6}
      END {if (NR != 21) exit 1}'
  done
done
