# Packs, stacks and runs

A run applies combs and scratches to whole stacks. The source chooses the
columns and the calculations, and the compiler splits the columns into racks,
handles the final partial rack, fuses the calculations and stores the results.
Stack runs compile for SSE2, AVX2, AVX-512, NEON and WebAssembly.
WebAssembly also compiles [general runs](#general-runs) over views.
The [x86 profiles](#x86-view-runs) compile a subset of integer view runs.

## Packs and stacks

A `pack` defines one record. A `stack` holds many of those records in
structure-of-arrays storage: one contiguous column for each field, and a
count of records.

```text
PACK: one record          { posx, posy, velx, vely, kill }

STACK: count records, one column per field
  posx: [p0 p1 p2 p3] [p4 p5 p6 p7] [p8 ...
  velx: [v0 v1 v2 v3] [v4 v5 v6 v7] [v8 ...
  kill: [k0 k1 k2 k3] [k4 k5 k6 k7] [k8 ...
         └── one rack: the target's lane count of records ──┘
```

Each column's stored type is scalar, such as `f32` or `u8`, and the run works
on its racks, whose plural types such as `f32s` have the target's lane count.

## Stack runs

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
pack Particle {
  f32: posx, posy, velx, vely;
  u8: kill;
}

scratch step(position: f32s, velocity: f32s, <dt: f32>) -> f32s:
  position + velocity * <dt>

run advance(particles: stack Particle, <dt: f32>) -> stack Particle:
  let kill = widen(particles.kill)
  tine #alive means kill = <0>
  particles with {
    posx: step(particles.posx, particles.velx, <dt>),
    posy: step(particles.posy, particles.vely, <dt>)
  } where #alive
```

For a stack run, `particles.posx` is the whole `posx` column. Expressions on columns are done for each record, and `step` is a rack operation so it is called once for each rack of records. The run is composed of these forms in source order:

| Form | Meaning |
| --- | --- |
| `let x = e`, `\| x <\| e` | a value for every record, typed as in a scratch |
| `let <x: T> = e` | a uniform: arithmetic of uniforms, `bool` only on native targets |
| `tine #name means p` | a predicate on every record, as in a comb |
| `x := e`, `x <- e`, `repeat <i: T> from <a> up to <b>:` | rack locations and unrolled loops, as in a [general run](#general-runs) |
| `s with { field: e, ... }` | the run's result: `s` with those fields replaced |
| `s with { ... } where p` | replace them only in the records where `p` holds |
| `compact s where p` | keep only the records where `p` holds |
| `compact s with { ... } where p` | replace the fields, then keep those records |

The last form names a stack parameter, `s`, with pack the same as the declared result, and any omitted fields are unchanged. The replacement type is the working rack type for the field, so for an `f32` field the replacement would be `f32s`. Replacement for byte or 16-bit fields is still a work in progress. `p` may be any predicate on a comb sweep, including local tines, `#alive(kill)` or `(#alive and #near) gaps`.

### Masking and compaction

`where` masks: All the records are updated to the new fields, and those not satisfying the predicate are left with the old values. Count is not changed, so all further operations still see the unselected records.

`compact` removes: The selected records are moved to the front of each column in order, and count is set to the number selected. Compaction affects all the columns, replaced or otherwise.

Compaction is roughly the same cost per record, but masking drags along all the unselected records for the whole ride, so which is faster depends on the number that survive, which the compiler doesn't know so it is determined at source level. All targets use vector instructions for compaction, such as `vcompressps` on AVX-512 and `i8x16.swizzle` using a table of selection bits on WebAssembly, and the [kernel report](#kernel-report) shows which is used for each build. Compacting a run with 8 bits in the widest column is still a work in progress on WebAssembly.

### Several stacks

A run can also read other stacks in addition to the result, in the same counts as the result stack:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
pack Samples {
  f32: value;
}
pack Roots {
  f32: root;
}

tine #valid(values: f32s) means values >= <0.0>

comb safe_root(values: f32s) -> f32s:
  through #valid(values) into rooted:
    sqrt(values)
  sweep:
    | #valid(values) => rooted
    | #valid(values) gaps => <0.0>

run roots(input: stack Samples, output: stack Roots) -> stack Roots:
  output with { root: safe_root(input.value) }
```

The result stack, `output`, is pulled into the run, and all the other stack parameters are read only. If the counts are different then the call traps before entering the run.

## Moves and copies

A stack is a value, and calling a run moves the result's stack into it. The
call returns the updated stack, so the source reads as a function from stack to
stack while the compiler updates the columns in place:

<!-- kambr-check: run 17 -->
```kambr
pack Samples {
  f32: value;
}

run doubled(samples: stack Samples) -> stack Samples:
  samples with { value: samples.value * <2.0> }

slow main() -> i32:
  values: [4]f32 := [1.0, 2.0, 3.0, 1.5]
  samples := stack Samples { value: values }
  samples <- doubled(samples)
  kept := copy(samples)
  twice := doubled(kept)
  return i32(twice.value[0] + samples.value[3] + twice.value[3]) + i32(count(samples))
```

After `doubled(samples)`, reading `samples` is a compile error until it is
assigned again, as `samples <- doubled(samples)` does. A stack moved in one
branch of an `if` counts as moved after it, and a stack moved inside a loop
needs to be assigned again before the next iteration.

`copy(samples)` creates a stack with its own columns and the same records,
and leaves `samples` usable. The copy's columns come from the slow function's
frame arena, so they last until that function returns, and a copy larger than
the arena's `KAMBR_FRAME_BYTES` (4 MiB unless defined) traps. A copy is the
only way to keep a stack after passing it to a run, because the compiler
never copies one implicitly.

Moving gives each run exclusive use of its result's columns, so its stores
can't change memory read through its other arguments, except through exactly
the same column. A call traps before the run starts if the result's columns
overlap another argument's memory in any other way.

A stack built from arrays, as `stack Samples { value: values }`, uses those
arrays as its columns, so they hold the new values after a run updates the
stack in place. Its count is their length, and a stack literal traps if its
columns have different lengths. A compaction leaves the records past the new
count unspecified. In slow code, `s.field` is a column as a view of `count(s)`
elements, and `count(s)` is the stack's count as an `i64`.

## Columns and domains

A run computes in one domain: the widest element type among its columns. Every rack in the run has that domain's lane count, so a run over
`f32` and `u8` columns visits four records at a time on SSE2 and NEON, eight on
AVX2 and sixteen on AVX-512.

A column as wide as the domain is a rack directly: in a 32-bit domain an `f32`
column is `f32s` and a `u32` column is `u32s`. A narrower column stays compact
in memory and has no rack value until `widen` converts it, so a byte column
can't turn into a hidden scalar loop. `widen` preserves the value, extending
by the stored type's sign:

| Stored column | 32-bit domains | 64-bit domains |
| --- | --- | --- |
| `u8`, `u16` | `u32s` | WIP* |
| `i8`, `i16` | `i32s` | WIP* |
| `u32` | the column itself | `u64s` |
| `i32` | the column itself | `i64s` |

*WIP: work in progress. Native targets implement 32-bit domains. WebAssembly
implements the domains above.*

The unsigned fields of this pack fit in a signed 32-bit lane, so their
bitcasts preserve their values:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
pack CompactReadings {
  i8: adjustment;
  i16: offset;
  u8: quality;
  u16: weight;
  i32: total;
}

run combine_readings(input: stack CompactReadings) -> stack CompactReadings:
  let adjustment = widen(input.adjustment)
  let offset = widen(input.offset)
  let quality = bitcast(i32s, widen(input.quality))
  let weight = bitcast(i32s, widen(input.weight))
  input with { total: ((adjustment + offset) + quality) + weight }
```

In general `bitcast` changes only the interpretation of bits, so an unsigned
32-bit value above 2³¹−1 becomes a negative signed value. `to_f32` converts
`i32s` or `u32s` to floats. `to_i32` and `to_u32` round floats to integers with
ties to even and saturation: NaNs become zero, values beyond the range saturate
to its endpoints, and for `to_u32` negative values become zero.

## Count and tail

A stack of zero records does nothing. A count not a multiple of the lane count ends in a tail rack masked with `lane < count mod lanes`, which does guarded/masked load/store operations on the native targets, lane-sized on WebAssembly, accessing only existing records. The tail sets all inactive lanes of a column to zero. Expressions are evaluated with the tail mask, with inactive operands being made benign prior to exception-raising arithmetic.

Racks load all of their input columns before storing their output, so a replacement sees the values in the record as they were.

## Kernel report

After a successful build the compiler reports each stack run on
standard error. The report lists the domain, lane count, column reads
and writes, in-place updates, selection method and memory transfers
in the tail. Here is the AVX2 report for the first example.

```text
kambrc: kernel report for x86-avx2
  run advance: 32-bit domain, 8 lanes
    reads kill, posx, velx, posy, vely; replaces posx, posy in place
    selection: masked by #alive
    tail: vmaskmovps for 32-bit columns, guarded lane transfers for compact columns
```

`--no-report` omits it.

## General runs

A general run indexes views with counted loops. Its parameters are views
(`[]T`, or `mut []T` to write), uniform scalars (`<name: T>`) and, from C
callers only, racks (`x: f32s`). Its body uses these forms:

| Form | Meaning |
| --- | --- |
| `let x = e`, `\| x <\| e` | a rack or mask, typed as in a scratch |
| `let <x: T> = e` | a uniform: arithmetic of uniforms, a reduction, `extract` or `bitmask` |
| `x := e`, `x <- e` | a mutable rack location, carried across iterations |
| `acc: [4]i32s := <0>`, `acc[<k>] <- e` | an array of rack locations, indexed by constants |
| `view[<i>]` | the rack of consecutive elements starting at element `i` |
| `<view[i]>` | one element, as a uniform |
| `view[indices]` | a gather by an `i32s` rack of indices, as [memory operations](07_memory_operations.md#gather) define |
| `view[<i>] <- e` | a rack store at a uniform index |
| `for <i: T> from <a> up to <b> by <s>:` | a counted loop with a uniform index |
| `repeat <i: T> from <a> up to <b>:` | a loop with constant bounds |
| `if <c>:` … `else:` | a branch on a uniform condition |

A stack run can also take views, for gathers such as `table[indices]` on
WebAssembly.

Every view access is checked, and a rack access traps unless all its
elements are in bounds. `view[unchecked <i>]` drops the check. A store's index
is uniform, so a run has no scatter.

Rack expressions in a run mean what they mean in a scratch. A scratch or comb
called from a run is inlined, and its tines combine with any mask around the
call. `repeat` is unrolled while its trips times its body's statements stay
within 4096, and otherwise stays a loop. A rack location or rack array stays
in registers across a loop.

<!-- kambr-check: run 14 -->
```kambr
run running_sum(x: []f32, out: mut []f32, <n: i32>):
  total := <0.0>
  for <i: i32> from <0> up to <n> by <4>:
    total <- total + x[<i>]
    out[<i>] <- total

slow main() -> i32:
  values: [8]f32 := [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
  sums: [8]f32 := [0.0; 8]
  running_sum(values, sums, <8>)
  return i32(sums[4] + sums[5])
```

A run may enter scalar code explicitly with a [slow block](08_slow_tier.md#slow-blocks),
which can't capture racks or scalarise the rack work around it. Outside slow
blocks, a run can't loop with `while`, `break` or `continue`, call slow code,
call C, or read module state.

## X86 view runs

A counted loop over integer views can keep scalar and rack work in the
same function. Each view takes two System V AMD64 argument registers,
one for its address and one for the element count. Each `i32` or `u32`
uniform takes one. A run can use up to six argument registers.

All racks in a run have the same element width. The three x86 profiles
support racks of 32-bit integers. SSE2 and AVX2 also support bytes and
16-bit integers. A 32-bit view beside a narrower one takes scalar loads
and stores in a slow block. Operations include wrapping rack addition and subtraction,
bitwise logic, constant shifts and contiguous loads and stores.
The exact instruction set depends on the profile. For example, AVX2
can take the signed maximum of two 16-bit racks. AVX-512F alone
has no 16-bit integer arithmetic.

A loop counts up from a nonnegative `i32` constant with a positive
constant stride. Use a constant index, the loop index or the loop
index plus a nonnegative constant. The compiler checks that the
addition fits even on the last iteration. An ordinary view access
then checks the full width at the access. With `unchecked` the caller
is responsible for every lane, including the final rack.

`bitmask` turns a comparison into a `u32` with one bit for each lane.
Given two masks, it puts the lanes of the second after those of the
first, up to 32 bits in all. This run marks the elements of a column
that hold one value:

<!-- kambr-check: verify x86-avx2 -->
```kambr
run marked(column: []u16, <value: u16>, bits: mut []u32):
  let <n: i32> = slow { count(column) }
  for <i: i32> from <0> up to <n> by <32>:
    let low = column[unchecked <i>] = <value>
    let high = column[unchecked <i> + <16>] = <value>
    let <word: u32> = bitmask(low, high)
    slow { bits[unchecked i / 32] <- word }
```

An index can also be the loop index divided by a constant, as in the last
line. The loop's start and stride have to be multiples of that constant,
and the access has to be `unchecked`. The compiler moves the view's own
pointer along, so the run can't use that view again after the loop.

A [slow block](08_slow_tier.md#slow-blocks) can compute with
`i32` and `u32` values and update 32-bit views. Keep the block
straight-line. The compiler rejects unsupported operations,
nested runtime loops and programs that need spills. A rack can
carry a value from one iteration to the next. If two locations
swap values, both reads see their old values before the swap.

[Lesson 13](../PLAYGROUND.md#13-scalar-and-vector-instructions)
shows both instruction orders for one loop.

## Addressing

On WebAssembly, all accesses with an affine index in any of the counted iterations share the same reduced strength pointers, one for each view, stride and invariant base, and the constant term of the index becomes an offset in the instruction. If a uniform is used only for such accesses, it is not recomputed on each iteration. A single check is made before the loop to cover all iterations of affine indices in the first and last iterations of the loop.

In clang, constant offsets are only folded into webassembly loads if the address is known not to wrap, which is not the case when the loop has had strength reduction applied. The default `--wasm-addressing barrier` inserts an empty asm statement at the start of each iteration to keep all pointers opaque, allowing the offsets to fold. The `--wasm-addressing plain` option removes these barriers.

## The C boundary

A run is an external C function named as in the source and returning `void`.
Its C parameters follow the source order:

| Kambr parameter | C parameters |
| --- | --- |
| the result's stack, `s: stack S` | `struct kambr_stack_S_v2 *s` |
| another stack, `s: stack S` | `const struct kambr_stack_S_v2 *s` |
| `x: []T` | `const T *p_x, int32_t p_x_count` |
| `x: mut []T` | `T *p_x, int32_t p_x_count` |
| `<n: T>` | the C type of `T` |
| `x: f32s`, or another rack, on WebAssembly | `v128_t x` |

A stack descriptor holds the count, then one pointer for each column in
declaration order. The runs in this page's first two examples have these
declarations:

```c
struct kambr_stack_Particle_v2 {
    int64_t count;
    float *posx; float *posy; float *velx; float *vely;
    uint8_t *kill;
};
void advance(struct kambr_stack_Particle_v2 *particles, float dt);

struct kambr_stack_Samples_v2 { int64_t count; float *value; };
struct kambr_stack_Roots_v2 { int64_t count; float *root; };
void roots(const struct kambr_stack_Samples_v2 *input,
    struct kambr_stack_Roots_v2 *output);
```

The caller owns all the storage, and a run never allocates, keeps or frees
it. A run reads each column pointer once and writes the result's count, which
changes only in a compaction. With a count of zero or less, the columns may be
null. Every column holds at least `count` elements, and every stack in a call
has the same count. Slow code calling a run checks these conditions and traps,
and a C caller needs to satisfy them too. On WebAssembly a positive count is at
most 2^32 - 1.

The result's columns may share storage with another argument only when an
element of one starts at exactly the same address as the corresponding element
of the other, for an in-place update. Otherwise their storage needs to be
disjoint. The C declaration has no `restrict`, because that exact aliasing is
allowed.

A stack run uses the System V ABI on x86-64 Linux and AAPCS64 on
AArch64 Linux. Stack descriptors take integer argument registers in source order, and
`f32` uniforms take the vector argument registers, `xmm0` to `xmm7` or `s0` to
`s7`. `i32`, `u32` and `bool` uniforms advance the integer register counter.
The run never spills an argument or accepts stack arguments, so a run with more
integer arguments than registers (six on x86, eight on AArch64) fails
compilation, as does one with more than eight uniforms. An `i32` uniform's
unspecified upper register bits can't change its value, and a `bool` keeps only
its value bit. The run calls nothing, and touches the stack only to save x86's
callee-saved registers when it has many columns. The AVX profiles execute
`vzeroupper` before returning.

Native stack runs keep their input columns in vector registers: up to six on
SSE2, seven on AVX2 and NEON, and twenty on AVX-512. Views, reductions, scans,
extraction, insertion and shuffles in native stack runs are work in progress
and fail compilation.

## Verification

The final-object verifier compares the separately assembled instructions (with branch offsets, memory operands and embedded literals) to each native run and fails on any difference or unresolved relocation. In the case of WebAssembly, every SIMD instruction in the run has to be selected from the source operations.
