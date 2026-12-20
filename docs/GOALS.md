# Goals

Kambr is a language for SIMD programs. It lets a programmer state the vector
structure of an algorithm, its registers, masks and data layout, without
writing intrinsics or assembly. This page defines the language's compilation
rules. When a program can't be compiled under them, the compiler rejects it,
and it never keeps a program by weakening a rack, a fused region or a comb
into scalar code. Each section ends with what the compiler does today.

## Racks are vector values

A rack is one vector register of a physical CPU profile, or one vector
value in a virtual machine profile. The profile fixes its width, and the
element type gives the lane count: on a 256-bit profile an `f32s` rack has
eight lanes. A rack is never split, narrowed, held in source-visible memory
or computed lane by lane. A scalar target is a separate, explicit profile,
and a build for another machine chooses its profile instead of taking the
host machine's features.

Today: the x86 and AArch64 profiles keep each rack in one physical register,
and the object verifier checks it. The `wasm-simd128` profile keeps each rack
as one `v128` value and leaves physical register allocation to the
WebAssembly runtime.

## Scalars are marked

Rack types such as `f32s` are plural. Angle brackets indicate a uniform scalar when declared and used. Thus all broadcasts from scalar to rack are visible. When a kernel is full of angle brackets you wonder whether the values should vary by lane. An implicit conversion from scalar to rack is not permitted by the type checker. lanes, the number of lanes, and @, the lane index, are reserved for later.

## Lane choices are masks

Tines describe lane masks, locally or as reusable typed global predicates. A
through block computes under one, and without `else` its result is defined
only under that mask. A sweep picks each lane's result in priority order, and
the checker proves that its arms cover every lane. A vector backend keeps
these choices as vector predication, with masked instructions or benign
operands, and never turns them into branches for each lane. An inactive lane
raises no floating-point exception, touches no memory and has no other
effect.

Today: combs compile on `x86-sse2`, `x86-avx2`, `x86-avx512`,
`aarch64-neon` and `wasm-simd128`.

## Fused regions are pure data flow

Consecutive `| name <| expression` bindings describe one pure graph of vector
operations, with no calls, spills or reloads. Its identifiers are aliases
that impose no evaluation order, storage, instruction or rounding boundary,
so the backend may rewrite the whole region to the cheapest graph for the
profile, and different profiles may round its intermediates differently.
`fma(a, b, c)` means one rounding, for programs that depend on it.

Today: the compiler substitutes identifiers and forms fused multiply-adds on
`x86-avx2`, `x86-avx512` and `aarch64-neon`, and [fused
bindings](spec/04_fused_bindings.md) describes the planned rewrites.

## A complete vector vocabulary

Kambr's vector operations will cover:

- arithmetic, comparisons, masks and mathematical functions,
- the lane count and lane indices, and extracting and inserting lanes,
- reductions and scans,
- shuffles, interleaving, and shifts and rotations of lanes,
- fused multiply-add, chosen by the compiler or required by the source,
- gather, scatter, compression and expansion, and
- layouts of columns and of single records.

Each operation has a type rule, a rule for inactive lanes, a set of
supporting profiles and a verified lowering. A profile without a native form
of an operation rejects it before generating code.

Today: [primitives, operations, and targets](spec/01_primitives_operations_and_targets.md)
lists what each profile compiles.

## Data layout is explicit

A pack is the description of one record. A stack is a collection of them in structure-of-arrays format and a stack run is the execution of computations over their entire columns as the compiler sees them rack by rack. Memory and format conversions are specified in the source or by documented calling conventions. The tail of a stack run does not read or write beyond the count.

Stacks are moved to the run that returns them and thus updates are always in place and copying is done only where the source code calls for it. A run may select records by masking, with where, or compaction, with compact, and the kernel report indicates which was used on which targets.

[Stack runs](spec/02_packs_and_run.md#stack-runs) compile on SSE2,
AVX2, AVX-512, NEON and WebAssembly. WebAssembly also compiles general
runs over views. The [x86 subset](spec/02_packs_and_run.md#x86-view-runs)
covers counted loops over integer racks.

## Scalar code stays scalar

A program's scalar work, its records, state, control flow and calls to C, is
slow code, marked `slow`. A run enters it explicitly with `slow { ... }` and
resumes vector mode at `}`. Slow code can't hold a rack, and reaches vector
work only through calls with marked uniform arguments.

A block marks which instructions may be scalar. In an x86 view run,
the compiler can schedule those instructions alongside independent
vector work while preserving data dependencies, visible stores and
the order of checks that can trap.

Today: whole programs compile on `wasm-simd128`, as [the slow
tier](spec/08_slow_tier.md) describes. The development compiler also builds
native objects in which slow code calls register kernels, passing and
receiving uniform `f32`, `bool`, `i32` and `u32` values.

## Compilation is predictable

On physical CPU profiles the compiler owns rack instruction selection,
register allocation, instruction sequencing and assembly, and the assembler
only encodes what it's given. On WebAssembly, Kambr selects the virtual
machine instructions and the shape of its `v128` values, while the runtime
chooses physical registers. Every compiler stage can be inspected. When the
compiler can't prove a profile's properties for a program, it fails with the
source construct, profile and obligation involved. A benchmark result is
reported with its source, profile, compiler version, command, input size and
baseline.

Today: on SSE2, AVX2, AVX-512 and NEON the compiler selects instructions,
allocates registers without spills and writes the assembly, and
`--emit-native-ir` and `--emit-asm` show its work. On `wasm-simd128`,
`--emit-c` writes each selected instruction as one intrinsic, clang encodes
them, and `--verify-native` checks the result.

## GPU work keeps its parallel structure

For a GPU rack, the lanes will be mapped to a given warp, wave or subgroup, so per-invocation arithmetic is the parallel work, and you are not allowed to have a hidden loop over the rack per invocation. Uniformity of values, lane masks, collective participation, memory address patterns and synchronisation scopes will be explicit parts of the profile, and you will be able to check that the declared lane mapping and control flow allowed by the profile are respected at compile time.

On NVIDIA GPUs, a matrix product will require tensor core instructions
unless you explicitly choose CUDA cores with `slow { ... }`. If the
profile lacks an instruction for the declared number format, compilation
will fail. The compiler will warn if a narrower format runs at the same
speed. A fused region will compile to one kernel, with intermediate values
in registers and shared memory.

The initial NVIDIA PTX route postpones final register allocation and instruction scheduling to NVIDIA, and then checks the exact cubin. You can check register count, memory address structure, absence of forbidden lowering, but you need to measure occupancy, cache behaviour, elapsed time, etc. Every resource policy has its own explicit profile, and your program will be rejected if it requires a different one.

Today: GPU support is a design. [GPU profiles](GPU.md) introduces the first proposed NVIDIA profile, its artifact verifier and runtime boundary.
