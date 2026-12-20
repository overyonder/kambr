# Goals

If you ask Kambr for vector code, you get vector code or an error. A loop that
has quietly gone slow still gives the right answers, so it can be a long time
before anybody notices, and Kambr is for people who would rather know straight
away. You say what goes in registers, which lanes are masked and how the data
is laid out, and you don't have to write intrinsics or assembly to do it. If
the compiler can't honour those choices, it rejects the program. It can't
silently replace a rack, a fused region or a comb with scalar code. Most of the
goals below have a paragraph that starts with Today, and that's how far the
compiler has got.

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

Rack types are plural, like `f32s`. Angle brackets mark a uniform scalar, both
where you declare it and where you use it, so you can see every broadcast from
a scalar to a rack. If a kernel is full of angle brackets, some of those
values probably ought to vary by lane. The type checker won't convert a scalar
to a rack for you. `lanes`, the number of lanes, and `@`, the lane index, are
reserved for later.

## Lane choices are masks

Tines describe lane masks, locally or as reusable typed global predicates. A
through block computes under one, and without `else` its result is defined
only under that mask. A sweep picks each lane's result in priority order, and
the checker proves that its arms cover every lane. A vector backend keeps
these choices as vector predication, with masked instructions or benign
operands, and never turns them into branches for each lane. An inactive lane
raises no floating-point exception, touches no memory and has no other
effect.

Today: combs compile on `x86-sse2`, `x86-avx2`, `x86-avx512`, `aarch64-neon`
and `wasm-simd128`.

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

Today:
[primitives, operations, and targets](spec/01_primitives_operations_and_targets.md)
lists what each profile compiles.

## Data layout is explicit

A particle with a position and a velocity is a `pack`. A few thousand of them
together are a `stack`, and a stack keeps all the positions in one column and
all the velocities in another. A stack run does its sums on whole columns. The
compiler goes down them a rack at a time and never reads or writes past the
last particle. If anything is converted on its way to or from memory, you'll
find that in the source or in a documented calling convention.

Nothing gets copied unless you write `copy`. A stack can be big, and you'd
want to know if the compiler was making a second one behind your back. So when
you pass a stack to a run, the run takes it over, updates it where it is and
hands it back. If you only want to keep some of the records, `where` leaves
the others where they are and masks them, and `compact` takes them out and
closes the gaps. The kernel report says how each target did it.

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

A GPU rack will put one lane in each invocation of a warp, wave or subgroup. A
loop over the whole rack inside one invocation will be an error. The profile
will say which values are uniform, which lanes are active, who takes part in
each collective, how memory is addressed and what each synchronisation covers.
The compiler will check the lane mapping and control flow against it.

Nobody should get slow maths by accident. NVIDIA's chips have tensor cores for
multiplying matrices, and a matrix product in Kambr will have to use them. If
you'd rather have it done on the CUDA cores, you'll need to ask, with
`slow { ... }`. If the profile has no instruction for the number format you
declared, the program won't compile, and you'll get a warning when a narrower
format would run at the same speed. A fused region will compile to one kernel
that keeps its intermediate values in registers and shared memory.

NVIDIA's own tools will hand out the registers and schedule the instructions,
so Kambr will have to wait and look at the finished cubin. From that it can
tell how many registers were used, how memory is addressed and whether
anything got in that shouldn't have. It can't tell how fast the kernel will
be. You have to run it for that. If you want different limits you'll pick a
different profile, and a program that doesn't fit the one you picked won't
compile.

Today: GPU support is only a design. [GPU profiles](GPU.md) describes the
first NVIDIA profile, how its output will be checked and how you'll launch it.
