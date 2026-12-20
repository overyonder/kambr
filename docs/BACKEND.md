# The backend

`kambrc` checks types and lane coverage before it selects instructions. For native builds, `kambrc` also checks register allocation and the assembled object against the [language guarantees](GOALS.md).

## Scratches and combs

```text
source
  -> layout check, lexer and layout tokens, parser       the AST
  -> type checker                                        types, capabilities and lane coverage
  -> native lowering                                     typed native IR
  -> native IR verifier
  -> optimiser                                           identifiers substituted, fused multiply-adds formed, dead code removed
  -> instruction selection for the profile
       x86-sse2      shared x86 IR -> no-spill XMM allocation -> GNU assembly -> as
       x86-avx2      shared x86 IR -> no-spill YMM allocation -> GNU assembly -> as
       x86-avx512    shared x86 IR -> no-spill ZMM allocation -> GNU assembly -> as
       aarch64-neon  machine IR -> no-spill vector allocation -> GNU assembly -> as
       wasm-simd128  WebAssembly instructions -> C with one intrinsic each -> clang
  -> object verifier                                     the disassembled object
```

The checker requires a type rule and support on the selected profile.
For example, it rejects `fma` on SSE2. `kambrc --print-capabilities`
lists partial support too, including which profiles compile integer
view runs. `test/capability_profile_test.sh` compares that report
with the fixtures compiled for each profile.

The type checker instantiates global tines with typed arguments. It uses a Boolean decision diagram to prove that partial through result values are always used within their mask, and that the sweep covers all lanes. Comparison is considered as independent Boolean atoms, so there is no need to assume numeric identities (which would not hold for NaNs) to complement a mask with gaps. Cross-lane operations require fully defined operands.

Native lowering compiles a scratch or comb to typed SSA, inlining its calls to other scratches and combs. The IR verifier ensures that all values are defined once before use, that types of operands match, that all fused regions are contiguous and pure, and that there is always exactly one terminator per basic block. When floating-point exceptions are present on the profile, it verifies that all exceptionable operations under a mask have substituted inactive operands. The command `--emit-native-ir` outputs the IR after optimisation. For the advance scratch of [fused bindings](spec/04_fused_bindings.md), on `x86-avx2`:

```text
func @advance(%0 : rack<f32> positions, %1 : rack<f32> velocities) -> rack<f32> {
  %2 : rack<f32> = rack.splat f32:0x3f000000
  %4 : rack<f32> = rack.fma %1, %2, %0 {fused=0}
  return %4
}
```

Constants are represented by their bits. `{fused=0}` identifies the instruction's fused region. `{through=%3}` identifies its mask. On `wasm-simd128` the same function keeps its mul and add, as this profile does not support fused multiply-adds.

Instruction selection either succeeds in finding a native code for every operation or else fails for the function (and then it reports that to the operation). There is no such thing as falling back to scalar code or to a helper function. On x86 and AArch64 the allocators manage to put all live racks and all temporaries of a sequence into their own registers, and will fail to allocate if they require more registers than the profile has or else if they need stack arguments.

## Instruction selection

Every operation works on full-width registers of 32-bit lanes, and integer
racks share the float racks' registers and C argument slots:

| Operation | SSE2 | AVX2 | AVX-512F | NEON |
| --- | --- | --- | --- | --- |
| `abs` on `f32s` | `andps` with a magnitude mask | `vandps` with a magnitude mask | `vpandd` | `and` with a literal rack |
| Float `min`, `max` | comparison and selection | comparison and selection | comparison and selection | `fmin`, `fmax` |
| Integral rounding | conversions and masks | `vroundps` | `vrndscaleps` | `frintm`, `frintp`, `frintz`, `frintn` |
| Lane extraction | `shufps` | `vperm2f128`, then `vpermilps` | `vshuff32x4`, then `vpermilps` | `dup` |
| Lane insertion | broadcast and masked merge | `vbroadcastss`, `vblendps` | `vbroadcastss`, `vmovaps` under `k1` | `ins` |
| Static shuffle | `shufps` | `vpermps` | `vpermps` | `dup` and `ins` |
| `bit_andnot` (`left & ~right`) | `andnps` | `vandnps` | `vpandnd` | `bic .16b` |
| Signed integer `abs` | sign mask, then `(input xor sign) - sign` | `vpabsd` | `vpabsd` | `abs .4s` |
| Integer multiply | `pmuludq` on even and odd lanes | `vpmulld` | `vpmulld` | `mul .4s` |
| Signed `min`, `max` | `pcmpgtd` and selection | `vpminsd`, `vpmaxsd` | `vpminsd`, `vpmaxsd` | `smin`, `smax` |
| Unsigned `min`, `max` | sign-bit XOR, `pcmpgtd` and selection | `vpminud`, `vpmaxud` | `vpminud`, `vpmaxud` | `umin`, `umax` |
| Signed comparisons | `pcmpeqd`, `pcmpgtd` | `pcmpeqd`, `pcmpgtd` | `vpcmpd` | `cmeq`, `cmgt`, `cmge` |
| Unsigned comparisons | sign-bit XOR, then signed | sign-bit XOR, then signed | `vpcmpud` | `cmhi`, `cmhs` |
| `i32s` to `f32s` | `cvtdq2ps` | `vcvtdq2ps` | `vcvtdq2ps` | `scvtf .4s` |
| `u32s` to `f32s` | two 16-bit halves | two 16-bit halves | `vcvtudq2ps` | `ucvtf .4s` |
| `to_i32` | `cvtps2dq` | `vcvtps2dq` | `vcvtps2dq` | `fcvtns .4s` |
| `to_u32` | range split at 2³¹ | range split at 2³¹ | `vcvtps2udq` | `fcvtnu .4s` |

Under a participation mask, native lowering sanitises an operation's inactive
operands first, including in a stack run's partial rack, so a signalling NaN
raises invalid only when its lane participates. Float `abs` is bitwise and
raises nothing. On x86, float `min` and `max` propagate NaNs and order −0
below +0. SSE2 has no round-to-float instruction, so it converts magnitudes
below 2²³, which are the only ones that can be fractional. Those conversions
may raise inexact, as the language allows, and the non-NaN result bits
match the other profiles. The
[Intel](https://cdrdv2-public.intel.com/835757/325383-sdm-vol-2abcd.pdf) and
[Arm](https://documentation-service.arm.com/static/67e40f3398aa3c3b6eea6a85)
instruction references describe the conversion and rounding instructions.

SSE2 lacks several integer instructions, so Kambr builds them from older ones.
Unsigned extrema and comparisons XOR bit 31 into copies of both inputs and
compare those as signed, and AVX2 does the same for unsigned comparisons.
Unsigned racks keep a distinct IR element through selection, so unsigned
ordering never depends on signed predicates. The verifier keeps SSE4.1's
`pminsd` and `pmaxsd` and SSSE3's `pabsd` out of the SSE2 profile.

A runtime
`u32` shift count is taken modulo 32 in a temporary register: x86 shifts the
count's 64-bit word left and then right by 59, and NEON shifts its broadcast
word left and right by 27. The verifier accepts a runtime shift only as that
complete sequence.

For `u32s` to `f32s`, SSE2 and AVX2 convert the two 16-bit halves separately
and compute `high × 65,536 + low`. The conversions and the multiplication are
exact, so the addition is the only rounding. `to_i32` zeroes NaNs, and
`to_u32` zeroes NaNs and negative values. Both then convert and restore the
saturated endpoints with vector selections. For `to_u32`, SSE2 and AVX2
subtract 2³¹ from the upper half, which is exact in binary32, convert as
signed and restore the high bit with an XOR.

Extraction, insertion and shuffles take literal indices and move lane bits
without numerical conversion, scalar arithmetic or memory temporaries. An
extracted float returns through the scalar floating-point ABI, and an integer
moves into `eax` on x86-64 or `w0` on AArch64 at the return boundary. Mask
reductions combine lane groups with permutations and AND or OR, and a `bool`
or `u32` result ends with the same kind of terminal transfer. The verifier
allows that one transfer and rejects any scalar lane work before it. NEON
reductions and scans keep a left-to-right prefix in a full register, in the
order set out in [reductions and scans](spec/06_reductions_and_scans.md).

A uniform condition broadcasts its operands and compares them as vectors, so
its mask selects the same arm in every participating lane, and the common
masked lowering gives untaken arithmetic benign operands. A Boolean uniform
becomes a mask by shifting its broadcast low word left by 31 and
arithmetically right by 31. Short-circuit `and` and `or` limit the right-hand
comparison to the lanes that need its result. No scalar comparison or branch
enters a register kernel.

## Whole programs

```text
source
  -> parser and type checker
  -> tier checker                  runs and slow code in tier IR; each pure rack
                                   expression in a run goes through the scratch
                                   pipeline above
  -> C emitter                     one C file with a C entry point
  -> clang for wasm32 with SIMD128
  -> object verifier               scratches, combs and runs in the object
```

The tier checker enforces the [slow tier](spec/08_slow_tier.md)
rules. A slow block can use the run's uniforms and views but can't
hold a rack. WebAssembly extracts each block into a scalar helper.
The [x86 scheduler](#scheduling-x86-view-runs) keeps the block in
the run. Both forms use the same interpreter semantics.

The same tier IR is compiled into one C unit on native targets:

```text
register kernels -> Kambr selection and allocation -> opaque GNU assembly ─┐
explicit slow code -> scalar C and C ABI declarations ────────────────────┤
                                                                        v
                                                              one native C unit
                                                                        |
                                                              platform C compiler
                                                                        |
                                                               one native object
                                                                        |
                                                              register-kernel verifier
```

The platform compiler lowers ordinary slow functions and provides the
System V AMD64 or AAPCS64 C ABI. Kambr selects the instructions for
register kernels, stack runs and x86 integer view runs. The platform
compiler treats the assembly as opaque. Kambr checks it in the final
object. Slow callers can pass uniform `f32`, `i32`, `u32` and bool
arguments to register kernels and receive results of the same types.
For a process entry with parameters, Kambr generates an adapter to
`int main(int argc, char **argv)`.

## Profiles

On x86, an `f32s` rack and its mask each occupy one XMM register on SSE2, one
YMM register on AVX2 or one ZMM register on AVX-512F. The three profiles
share one selection and allocation pipeline, and each object verifier checks
only its profile's ISA. SSE2 reserves `xmm15` for instruction-local
temporaries, AVX2 also needs FMA3, and AVX-512 uses `k1` for masks without
needing AVX-512DQ, BW or VL. Rack, mask and `f32` arguments follow the System V convention
in eight SSE-class registers.

Integer and Boolean uniforms arrive through the C integer argument registers,
up to six on x86 and eight on AArch64. At entry, Kambr moves them into vector
registers, which is the only added scalar instruction, and a Boolean keeps
only its value bit so that unspecified upper bits can't leak in. The verifier
checks this entry sequence against the declared register mapping.

On `aarch64-neon`, an `f32s` rack is one 128-bit vector register. SIMD
arguments arrive in `v0` to `v7`, and rack and `f32` results return in `v0`.
The allocator uses the 24 caller-saved registers, `v0` to `v7` and `v16` to
`v31`.

On `wasm-simd128`, a rack is one `v128` in the WebAssembly virtual machine.
Kambr selects virtual SIMD instructions and locals and leaves physical register
allocation to the runtime. The output is C with one `wasm_simd128.h` intrinsic
per selected instruction, because some wasm32 toolchains accept only C and
reject `v128` operands to inline assembly. A partial store hides its scalar
remainder from clang with an empty `asm` operand, because otherwise clang can
pull integer arithmetic past a lane extraction. The final-object verifier
rejects extra lane extractions or scalar lowering introduced by the C
compiler.

Clang can also rewrite packed code, for example by comparing a compact column
before widening it, or by forming an extending multiply. The verifier accepts
these substitutions only when source-derived bounds on both operands justify
them. Other rewrites, such as folding `(x << n) >> n` into a mask, can't be
proved across separate bindings yet, so the verifier rejects those objects.

Outside a `slow` block, rack work uses vector instructions wherever the
selected profile implements the operation. A run may also contain its
source's uniform address, loop and bounds work, but it never replaces rack
work with scalar lane loops.

## Native stack runs

Kambr picks the stack run's loop, addresses, full-rack moves, tail, and compaction. Descending passes back all of a rack's replacements, or the compaction's choice and all columns, from a single SSA computation, for re-use and to keep every output in a register until the loop writes it. The tail is descended under its participation mask to avoid arithmetic exceptions by disabled operands. The whole run is a black-box assembly within the native C module; C provides only slow coordination and its ABI.

Each stack descriptor is an integer register input; each column input or output gets a single loaded pointer. Full rack moves are unaligned vector moves; compact columns are widened by packed extension. SSE2 and NEON tail use count-guarded lane moves; AVX2 uses vmaskmovps; AVX-512F masks each move with `k2`.

Compaction maintains a write cursor that never moves past already-read records, so a full rack can be written whole at the cursor without stomping an unread record. A tail only writes chosen lanes.

| Profile | Selection | Moving the selected lanes | Compact columns |
| --- | --- | --- | --- |
| AVX-512F | `vptestmd` into `k3`, combined with `k2` in the tail | `vcompressps` to memory | `vcompressps` in a register, then `vpmovdb` or `vpmovdw` under a prefix mask |
| AVX2 | `vmovmskps` bits | `vpermps` by a 256-entry table of lane orders | `vpshufb` and `vpermd` truncation |
| SSE2 | `movmskps` bits | a jump to one of 16 fixed `pshufd` permutations | sign-extending shifts and saturating packs |
| NEON | lane weights summed by `addv` | `tbl` by a 16-entry byte table | `xtn` |

A run maintains up to twenty columns in vector registers (six for SSE2, seven for AVX2 and NEON); up to eight uniform arguments are copied into vector registers that are allocated across iterations. Compilation fails if there are not enough argument registers, vector registers, or space in the allocator.

The verifier checks that the assembled final run's entire bytes, including its branches, address operands, and literal inclusions, match a separately assembled choice. Unresolved relocations cause verification failure; unverified helpers or external constants cannot alter the run. [The C boundary](spec/02_packs_and_run.md#the-c-boundary) specifies the callers' responsibilities.

## Scheduling x86 view runs

For an integer [view run](spec/02_packs_and_run.md#x86-view-runs),
`X86_view` gives each assignment a fresh value and records which
values feed the next iteration. A loop carries rack state in vector
registers. The allocator resolves a cycle of assignments with a
scratch register so that one transfer can't overwrite another input.

The compiler can carry a scalar value in a register too. Suppose each
iteration reads a word and writes its replacement to the same address.
The first read can move just past the loop's entry check if no earlier
operation could trap or write memory. A later store through a different
view can alias the word and prevent forwarding. The original store
stays in the loop so other reads can still observe it.

`X86_view_asm` allocates the scalar and vector registers first.
`X86_schedule` then merges the two instruction sequences. Each keeps
its own order. The next instruction comes from the sequence with the
smaller fraction of its work already emitted. This spreads the shorter
sequence across the longer one while keeping register reuse intact.

In a window both sequences may read memory through stable address
registers. Scalar instructions own the flags. Stores, bounds checks,
possible traps, branches, transfers between register classes and
fused boundaries end a window. The compiler assumes no separation
between two views, even when their parameter names differ.

`--schedule source` skips the merge. The [Hæshr benchmark](https://github.com/overyonder/kambr/tree/main/demo/haeshr)
compares the instructions in the two objects before timing them.

## Object verification

`--verify-native` disassembles the object, and checks the register kernels against their profile's list of instructions. For a native stack run or x86 view run it checks the entire function,
including the loop, any saves of callee-saved registers and literal data.

- In an SSE2, AVX2, AVX-512 or NEON register kernel, no calls, no stack, each rack in a single register, no scalar arithmetic on the lanes, only the cross-lane instructions in the select reductions, scans, extractions, insertions, and shuffles, and only the ones selected by the compiler for fused multiply-adds. One checked terminal transfer into eax or `w0` for integer results.
- On a `wasm-simd128` scratch or comb, only local, constant and register instructions, no calls, memory or branches.
- On a `wasm-simd128` run, only direct calls to the helper objects for the explicitly slow blocks, as verified by their object relocations, no C stack, only the selected vector instructions from its source or their documented equivalents, and no more lane operations or loops than declared in the source.

See [primitives, operations, and targets](spec/01_primitives_operations_and_targets.md#verification) and [the slow tier](spec/08_slow_tier.md#verification) for details.

## Ownership

Kambr owns the IR, its rewrites and instruction selection on every profile,
and register allocation and assembly on x86 and AArch64. For WebAssembly,
clang encodes the selected virtual instructions and the runtime assigns
physical registers. The system toolchain owns object formats, relocations,
linking and start-up. Kambr produces no debug information or exception
unwinding.

## Planned GPU pipeline

GPU profiles will have lane -> invocation mappings, uniformity and collective participation information as well as existing checked lowering. They will maintain good parallelism with explicit memory and sync effects and not hide a per-thread lane loop like a rack emulator.

```text
Physical CPU: Kambr selection + allocation -> assembly -> object verification
WebAssembly: Kambr virtual SIMD selection -> object verification -> runtime
NVIDIA (planned): Kambr SIMT mapping -> PTX -> pinned ptxas -> cubin verification
Vulkan (later): Kambr subgroup mapping -> SPIR-V -> driver -> device verification
```

The proposed `nvidia-ptx-sm120a` profile supports PTX 8.7 with a 32-lane warp and lowers matrix products to tensor-core `mma` instructions and compiles a fused region to one kernel. NVIDIA will choose final allocation and instruction scheduling. Kambr will check the resulting cubin instructions, control and data flow, and resource usage, failing if it can't recognize them or has insufficient evidence. It will be possible to certify these exact bytes of the resulting artifact. The runtime will only load the verified cubin, and it won't accept an unverified PTX JIT fallback. [The GPU design](GPU.md) separates proof obligations from measurements and lists [verification tests](GPU.md#verification-tests).
