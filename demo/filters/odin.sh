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
awk -v package="${1:-filters}" '
BEGIN {
    print "// Generated from Kambr demo/filters/filters.kambr by odin.sh.\npackage " package
    sizes = "(BYTE|WORD|DWORD|QWORD|XMMWORD|YMMWORD) PTR "
    head["match_words"] = "column: [^]u16, count: i32, within, value: u32, bits: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, column\n\tmov %esi, count\n\tmov %edx, within\n\tmov %ecx, value\n\tmov %r8, bits"
    head["match_bytes"] = "column: [^]u8, count: i32, within, value: u32, bits: [^]u32,\n) [#volatile, #clobber memory] {\n\tmov %rdi, column\n\tmov %esi, count\n\tmov %edx, within\n\tmov %ecx, value\n\tmov %r8, bits"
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
    gsub(sizes, "")
    if (match($0, /\.L[A-Za-z0-9_]+/)) $0 = substr($0, 1, RSTART-1) at(substr($0, RSTART, RLENGTH))
    # -4[rsi] and [rsi+4] are the same kind of operand.
    if (match($0, /-?[0-9]+\[[^\]]*\]/)) {
        part = substr($0, RSTART, RLENGTH); split(part, piece, "[")
        $0 = substr($0, 1, RSTART-1) "[" substr(piece[2], 1, length(piece[2])-1) sign(piece[1]) "]" substr($0, RSTART+RLENGTH)
    }
    $0 = gensub(/\<(r[a-d]x|e[a-d]x|[re]?[sd]i|r(8|9|1[0-5])d?|[xy]mm[0-9]+)\>/, "%\\1", "g")
    jump()
    print "\t" $0
}
function jump() { if (pending) { print "\tjmp .end"; returns++; pending = 0 } }
function sign(n) { return n < 0 ? " - " substr(n, 2) : " + " n }
function at(l) { if (!(l in label)) label[l] = "." (++labels == 1 ? "a" : labels == 2 ? "b" : labels == 3 ? "c" : labels == 4 ? "d" : "e" labels); return label[l] }
END { if (found != 4) exit 1 }
' "$tmp/filters.s"
