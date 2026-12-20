# The backend

`kambrc` checks types and lane coverage before it selects instructions. For
native builds, `kambrc` also checks register allocation and the assembled
object against the [language guarantees](GOALS.md).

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

The type checker fills in each global tine's arguments. Then it uses a binary
decision diagram to prove that a partial `through` result is only read under
its own mask, and that every sweep covers all the lanes. It treats each
comparison as a separate Boolean, so `gaps` still works when a value is NaN.
Operations that move values between lanes need every lane to be defined.

Native lowering turns a scratch or comb into typed SSA and inlines any
scratches and combs it calls. The IR verifier checks that every value is
defined once, before it's used, that operand types match, that fused regions
are pure and unbroken, and that each block ends in exactly one terminator. On
profiles with floating-point exceptions, it also checks that any masked
operation that could raise one has had its inactive operands replaced.
`--emit-native-ir` prints the IR after optimisation. This is the `advance`
scratch from [fused bindings](spec/04_fused_bindings.md) on `x86-avx2`:

```text
func @advance(%0 : rack<f32> positions, %1 : rack<f32> velocities) -> rack<f32> {
  %2 : rack<f32> = rack.splat f32:0x3f000000
  %4 : rack<f32> = rack.fma %1, %2, %0 {fused=0}
  return %4
}
```

Constants are printed as their bits. `{fused=0}` is the fused region an
instruction belongs to, and `{through=%3}` is its mask. On `wasm-simd128` the
same function keeps its `mul` and `add`, because that profile has no fused
multiply-add.

For every operation in a function, Kambr has to find vector instructions on
the chip that will do it. When it can't, the build stops and you're told which
operation it was. It never puts scalar code there and it never calls a helper
function. It's just as strict about registers on x86 and AArch64. Each rack
that's in use has one to itself, and so does each temporary. If that comes to
more registers than the profile has, or some of the arguments would have to go
on the stack, the function is rejected.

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

A runtime `u32` shift count is taken modulo 32 in a temporary register: x86
shifts the count's 64-bit word left and then right by 59, and NEON shifts its
broadcast word left and right by 27. The verifier accepts a runtime shift only
as that complete sequence.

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

On native targets, the same tier IR becomes one C unit:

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
YMM register on AVX2 or one ZMM register on AVX-512F. The three profiles share
one selection and allocation pipeline, and each object verifier checks only
its profile's ISA. SSE2 reserves `xmm15` for instruction-local temporaries,
AVX2 also needs FMA3, and AVX-512 uses `k1` for masks without needing
AVX-512DQ, BW or VL. Rack, mask and `f32` arguments follow the System V
convention in eight SSE-class registers.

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

Kambr does all of a stack run itself. It chooses the loop, the addresses, the
moves for full racks, the tail and the compaction, and it puts the whole thing
in the C unit as assembly. The C compiler doesn't look inside. It only deals
with the slow code and the ABI.

Each time round the loop, one rack's worth of records is loaded, given its new
values and written back. The new values all come out of one SSA function, so
that if two columns need the same sum it's only done once. When it's a
compaction, the choice of records comes out of that function too. The last
rack may be only part full, and it's worked out under a mask so that the lanes
past the end can't raise an exception.

Each stack descriptor comes in through an integer register, and the pointer to
each column is loaded once. Full racks are moved with unaligned vector
instructions, and a narrow column is widened as it's loaded. When the last
rack is only part full, the lanes past the end mustn't touch memory, and every
chip has its own way of doing that. SSE2 and NEON move one lane at a time up
to the count, AVX2 uses `vmaskmovps`, and AVX-512F masks each load and store
with `k2`.

Compaction writes into the same columns that it reads, a little way behind
itself. The write cursor never gets past the records that have been read
already, and so a full rack stored there won't overwrite one that hasn't. In
the tail only the chosen lanes are written.

| Profile | Selection | Moving the selected lanes | Compact columns |
| --- | --- | --- | --- |
| AVX-512F | `vptestmd` into `k3`, combined with `k2` in the tail | `vcompressps` to memory | `vcompressps` in a register, then `vpmovdb` or `vpmovdw` under a prefix mask |
| AVX2 | `vmovmskps` bits | `vpermps` by a 256-entry table of lane orders | `vpshufb` and `vpermd` truncation |
| SSE2 | `movmskps` bits | a jump to one of 16 fixed `pshufd` permutations | sign-extending shifts and saturating packs |
| NEON | lane weights summed by `addv` | `tbl` by a 16-entry byte table | `xtn` |

A run can hold six columns in registers on SSE2, seven on AVX2 and NEON, and
twenty on AVX-512. It can take up to eight uniform arguments, which stay in
vector registers for the whole loop. If it runs out of either kind of
register, it won't compile.

Every run is assembled twice. One copy goes through the C compiler with the
rest of the program and ends up in the final object. The other is assembled
separately, straight from the instructions Kambr chose. The verifier compares
the two byte by byte, with the branches, the addresses and any literals
included, and they have to agree. It also fails a run that has an unresolved
relocation in it, because that could bring in a helper or a constant that
nobody has checked. [The C boundary](spec/02_packs_and_run.md#the-c-boundary)
says what the caller is responsible for.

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

`--schedule source` skips the merge. The
[Hæshr benchmark](https://github.com/overyonder/kambr/tree/main/demo/haeshr)
compares the instructions in the two objects before timing them.

## Object verification

`--verify-native` disassembles the object and checks each register kernel
against its profile's list of instructions. For a native stack run or x86 view
run it checks the whole function, including the loop, the saved registers and
the literals.

- In an SSE2, AVX2, AVX-512 or NEON kernel there are no calls and no stack,
  each rack is in one register, and no scalar arithmetic touches a lane.
  Instructions that cross lanes appear only where the source has a reduction,
  scan, extract, insert or shuffle. The fused multiply-adds are exactly the
  ones the compiler selected. An integer result has one checked move into
  `eax` or `w0`.
- A `wasm-simd128` scratch or comb has only locals, constants and register
  instructions, with no calls, memory or branches.
- A `wasm-simd128` run can call only the helpers made from its own slow
  blocks, which the verifier checks by their relocations. It has no C stack,
  no vector instructions that didn't come from the source, and no more loops
  or lane operations than the source has.

There's more in
[primitives, operations, and targets](spec/01_primitives_operations_and_targets.md#verification)
and [the slow tier](spec/08_slow_tier.md#verification).

## Ownership

Kambr owns the IR, its rewrites and instruction selection on every profile,
and register allocation and assembly on x86 and AArch64. For WebAssembly,
clang encodes the selected virtual instructions and the runtime assigns
physical registers. The system toolchain owns object formats, relocations,
linking and start-up. Kambr produces no debug information or exception
unwinding.

## Planned GPU pipeline

GPU profiles will add three things to this: which invocation holds each lane,
which values are uniform, and which invocations take part in a collective.
Memory and synchronisation will be explicit. They'll never fake a rack by
looping over its lanes inside one thread.

```text
Physical CPU: Kambr selection + allocation -> assembly -> object verification
WebAssembly: Kambr virtual SIMD selection -> object verification -> runtime
NVIDIA (planned): Kambr SIMT mapping -> PTX -> pinned ptxas -> cubin verification
Vulkan (later): Kambr subgroup mapping -> SPIR-V -> driver -> device verification
```

The first proposed profile, `nvidia-ptx-sm120a`, targets PTX 8.7 and 32-thread
warps. Matrix products will use the tensor cores' `mma` instructions, and each
fused region will be one kernel. NVIDIA's tools will allocate the registers
and schedule the instructions. Kambr will then check the finished cubin's
instructions, control flow, data flow and resources, and reject anything it
doesn't recognise. The runtime will load only that exact file, and won't let
the driver compile the PTX instead. [The GPU design](GPU.md) covers what can
be proved, what has to be measured and
[how we'll test it](GPU.md#verification-tests).
