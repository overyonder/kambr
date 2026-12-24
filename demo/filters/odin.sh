#!/usr/bin/env bash
# odin.sh [PACKAGE] > filters_amd64.odin : the filters as Odin procedures. Each one moves
# its parameters into the registers of the System V ABI, where Kambr's code expects them,
# so that the calling convention stays Odin's own business.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
kambrc="${KAMBRC:-$here/../../_build/default/src/bin/main.exe}"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp:?}"' EXIT
"$kambrc" --no-report --target x86-avx2 --schedule source --emit-c \
  "$here/filters.kambr" -o "$tmp/filters.c"
gcc -S -std=gnu11 -O2 -march=x86-64-v3 -mtune=znver3 -masm=intel -fcf-protection=none \
  -fno-asynchronous-unwind-tables -fomit-frame-pointer "$tmp/filters.c" -o "$tmp/filters.s"
cat <<ODIN
// Generated from Kambr demo/filters/filters.kambr by odin.sh.
package ${1:-filters}

import "base:intrinsics"

@(private)
Byte_Sets :: struct #align(32) {
	low, high, single: [2][16]u8,
}

// Row b has the places of the set bits of byte b.
@(private)
set_places: [256][8]u32

@(init)
@(private)
prepare_places :: proc "contextless" () {
	for &row, b in set_places {
		n := 0
		for bit in 0 ..< 8 do if b>>uint(bit)&1 != 0 {
			row[n] = u32(bit)
			n += 1
		}
	}
}

// One bit for each element whose value is one of the wanted 256. The count is a multiple of 64.
@(private)
match_any :: proc "contextless" (column: [^]u8, count: i32, wanted: ^[32]u8, bits: [^]u32) {
	sets: Byte_Sets
	for i in 0 ..< 32 do sets.single[i/16][i%16] = 1 << uint(i%8)
	for v in 0 ..< 256 do if wanted[v>>3]>>uint(v&7)&1 != 0 {
		half := v < 128 ? &sets.low : &sets.high
		for &entries in half do entries[v&15] |= 1 << uint(v>>4&7)
	}
	match_set(column, count, &sets, bits)
}

// The same as list, in the same time however many there are. Out needs room for 8 more.
@(private)
list_many :: proc "contextless" (bits: [^]u32, words: i32, out: [^]u32) -> i32 {
	list_eight(bits, words, &set_places, out)
	n := i32(out[0])
	for i in 0 ..< words do if bits[i] != 0 {
		out[0] = u32(i)*32 + intrinsics.count_trailing_zeros(bits[i])
		break
	}
	return n
}
ODIN
awk '
BEGIN {
    sizes = "(BYTE|WORD|DWORD|QWORD|XMMWORD|YMMWORD) PTR "
    head["match_words"] = "column: [^]u16, count: i32, within, value: u32, bits: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, column\n\tmov %esi, count\n\tmov %edx, within\n\tmov %ecx, value\n\tmov %r8, bits"
    head["match_bytes"] = "column: [^]u8, count: i32, within, value: u32, bits: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, column\n\tmov %esi, count\n\tmov %edx, within\n\tmov %ecx, value\n\tmov %r8, bits"
    head["match_set"] = "column: [^]u8, count: i32, sets: ^Byte_Sets, bits: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, column\n\tmov %esi, count\n\tmov %rdx, sets\n\tmov %r8, bits"
    head["list_eight"] = "bits: [^]u32, words: i32, places: ^[256][8]u32, out: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, bits\n\tmov %esi, words\n\tmov %rdx, places\n\tmov %r8, out"
    head["keep"] = "bits: [^]u32, words: i32, other: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, bits\n\tmov %esi, words\n\tmov %rdx, other"
    head["list"] = "bits: [^]u64, words: i32, out: [^]u32,\n) -> (n: i32) [#volatile, #clobber memory] {\n\tmov %rdi, bits\n\tmov %esi, words\n\tmov %rdx, out"
}
/^[a-z_]+:$/ {
    name = substr($1, 1, length($1)-1)
    if (!(name in head)) { print "unknown function " name > "/dev/stderr"; exit 1 }
    print "\n@(private)\n" name " :: asm(\n\t" head[name]
    returns = 0; delete label; labels = 0; found++
    next
}
!name { next }
# Odin saves what the caller needs, and keeps the frame pointer for itself.
$1 == "push" || $1 == "pop" { next }
# A return in the middle becomes a jump to the end.
$1 == "ret" { pending = 1; next }
$1 == ".size" {
    if (returns) print ".end:"
    print name == "list" ? "\tmov n, %eax\n}" : returns ? "\tnop\n}" : "}"
    name = ""; pending = 0
    next
}
/^\.L.*:$/ { jump(); sub(/:$/, "", $1); print at($1) ":"; next }
/^[ \t]*[.#]/ || /^\.L/ { next }
{
    sub(/^[ \t]+/, ""); gsub(/\t/, " ")
    # Odin takes the size of a store from its register.
    if (match($0, /^mov DWORD PTR .*, [0-9]+$/)) {
        print "\tmov %r11d, " $NF
        sub(/[0-9]+$/, "r11d")
    }
    gsub(sizes, "")
    if (match($0, /\.L[A-Za-z0-9_]+/)) $0 = substr($0, 1, RSTART-1) at(substr($0, RSTART, RLENGTH))
    # -4[rsi] and [rsi+4] are the same kind of operand.
    if (match($0, /-?[0-9]+\[[^\]]*\]/)) {
        part = substr($0, RSTART, RLENGTH); split(part, piece, "[")
        $0 = substr($0, 1, RSTART-1) "[" substr(piece[2], 1, length(piece[2])-1) sign(piece[1]) "]" substr($0, RSTART+RLENGTH)
    }
    gsub(/\<ebp\>/, "r11d"); gsub(/\<rbp\>/, "r11")
    $0 = gensub(/\<(r[a-d]x|e[a-d]x|[re]?[sd]i|r(8|9|1[0-5])d?|[xy]mm[0-9]+)\>/, "%\\1", "g")
    jump()
    print "\t" $0
}
function jump() { if (pending) { print "\tjmp .end"; returns++; pending = 0 } }
function sign(n) { return n < 0 ? " - " substr(n, 2) : " + " n }
function at(l) { if (!(l in label)) label[l] = "." (++labels == 1 ? "a" : labels == 2 ? "b" : labels == 3 ? "c" : labels == 4 ? "d" : "e" labels); return label[l] }
END { if (found != 6) exit 1 }
' "$tmp/filters.s"
