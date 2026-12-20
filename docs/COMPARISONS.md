# Kambr and other languages

Kambr and ISPC both let you program parallel lanes directly. Kambr also checks
how the compiler implements the work on the selected target. Bend 2 expresses
parallelism through independent tasks.

## Ways to write SIMD code

| Approach | Left to the programmer |
| --- | --- |
| A C or Rust scalar loop | confirming that autovectorisation happened at the intended width, without helper calls, and still happens after the next change to the source or compiler |
| SIMD libraries for C++ and Rust | portable vector types remove some target-specific syntax, but compiling doesn't require one register per value, no spills, no calls and no scalar replacement |
| C or Rust intrinsics | writing and dispatching an implementation for each width, while the compiler still allocates registers and may spill vectors |
| A Kambr profile | choosing the profile. The compiler proves the profile's rules or rejects the program |

`demo/soa-proof` in the compiler repository runs
`output_x[i] = position_x[i] + velocity_x[i] * dt` over 400 particles in
Kambr, C and Rust, then takes the sine of every lane. None of the three has a
vector sine. With the strict flags we use, C and Rust call `sinf` once for
each value. Kambr stops with
`call to 'sin' is not supported by native scratch lowering`.

## Kambr and ISPC

ISPC is the closest thing there is to Kambr. In both of them you can share one
value between all the lanes, switch lanes off with a mask, and keep each field
in a column of its own. ISPC runs on CPUs and Intel's Xe GPUs. Kambr runs on
CPUs and in WebAssembly.

Here's the same particle update in ISPC:

```c
export void advance_x(
    uniform float position_x[],
    uniform float velocity_x[],
    uniform float output_x[],
    uniform int count,
    uniform float dt) {
  foreach (i = 0 ... count)
    output_x[i] = position_x[i]
                + velocity_x[i] * dt;
}
```

and in Kambr:

```kambr
pack Particles {
  f32: position_x, velocity_x;
}

run advance_x(particles: stack Particles, <dt: f32>) -> stack Particles:
  particles with { position_x: particles.position_x + particles.velocity_x * <dt> }
```

With ISPC you still think in terms of a loop. You write `foreach`, it gives
you an `i`, and you say what happens to particle `i`. The compiler does that
for a whole gang of particles at once. There's no `i` in the Kambr version.
You add the columns up as if each one were a single number, and the compiler
divides them into racks. `dt` is the same for every particle, so ISPC wants
you to call it `uniform` and Kambr wants it in angle brackets.

| | ISPC | Kambr |
| --- | --- | --- |
| Parallel unit | a gang of program instances, which may be wider than one CPU vector | a rack: one physical CPU vector register or one WebAssembly `v128` |
| Columns | `soa<n>` makes an `n`-wide structure of arrays | a `pack` describes a record, and a `stack` holds its columns |
| Divergence | `if`, loops and calls become uniform or varying from their operands | tines define masks, through blocks compute under them, and a sweep picks each lane's result |
| Back end | LLVM selects instructions and allocates registers, for CPUs and Intel Xe GPUs | Kambr's own selection and allocation for SSE2, AVX2, AVX-512F and NEON, and C intrinsics for WebAssembly |
| Machine rules | gang semantics are preserved | the compiler also rejects split racks, scalar lane loops, spills and helper calls wherever the profile forbids them |
| Maturity | an established production compiler, used in renderers such as [OSPRay](https://www.ospray.org/index.html) and [Embree](https://github.com/RenderKit/embree) | stack runs on four CPU profiles and WebAssembly, integer view runs on x86 and general view runs on WebAssembly |

Things get slow when your numbers are scattered about in memory and have to be
loaded one by one. They also get slow when you need more values than there are
registers, and some have to go out to memory and come back. ISPC lets you do
both, and its [performance guide](https://ispc.github.io/perfguide.html) and
[Xe guide](https://ispc.github.io/ispc_for_xe.html) tell you how to avoid it.
In Kambr a spill is an error, and so is anything else your profile doesn't
allow, and you're told which operation was the trouble. If you want to learn
ISPC itself, start with [its own guide](https://ispc.github.io/ispc.html).

## GPU execution: Kambr, ISPC and Bend

An
[NVIDIA warp](https://docs.nvidia.com/cuda/cuda-programming-guide/03-advanced/advanced-kernel-programming.html#simt-execution-model)
groups 32 threads. Each thread has its own values. The program controls which
lanes take part in an operation, and the hardware schedules warps.

| | Kambr GPU design | ISPC | Bend 2 |
| --- | --- | --- | --- |
| Parallel work | rack lanes mapped onto a specified warp or subgroup | SPMD program instances in a gang | independent parallel calls, arranged as binary fork–join tasks |
| Lowering | Kambr checks the lane mapping, and NVIDIA allocates and schedules | LLVM and the Intel GPU compiler lower gangs for Xe | the runtime distributes tasks across CPU or GPU workers |
| Guarantee | rejection of hidden serial lane work and forbidden spills or helpers | defined gang, mask and uniform/varying semantics | none for balance, which stays the programmer's job |
| Still needs measurement | lane activity, occupancy, memory transactions and elapsed time | branch coherence, spills, memory costs and elapsed time | task balance, divergence, scheduling costs and elapsed time |
| Availability | [design only](GPU.md) | CPU and Intel Xe GPU targets | CPU and GPU parallel-call paths |

In Bend 2 you write independent calls that take about the same time. Its
scheduler splits them up once, and a `!` after a call sends it and everything
inside it to the GPU. We used the
[Bend 2 guide at revision 75cc360](https://github.com/bendlang/bend/blob/75cc36027d1ead249c6f8a2e6d22dfe75b261c17/guide/GUIDE.md#parallelism)
and the ISPC guides at
[revision c22f07f](https://github.com/ispc/ispc.github.com/tree/c22f07f9f626e32393741ccb5f3c7e145db40bbd).

## Other languages for parallel kernels

| Language | Provides | Difference from Kambr |
| --- | --- | --- |
| [Halide](https://halide-lang.org/docs/) | image and stencil pipelines in C++, with the algorithm separate from its schedule | a programmer or autoscheduler chooses widths, tiling and placement, and nothing checks them as register rules |
| [Futhark](https://futhark-lang.org/) | a purely functional array language for CUDA, OpenCL or multithreaded CPUs | bulk and nested array parallelism, where Kambr keeps each rack one profile-sized vector |
| CUDA, HIP, shader languages and [Slang](https://docs.shader-slang.org/en/stable/external/slang/docs/user-guide/08-compiling.html) | GPU programming over threads, warps, waves and subgroups | Kambr's proposed GPU profile would also prove its lowering and resource rules or reject the artifact |
| [Taichi](https://docs.taichi-lang.org/docs/hello_world) | parallel kernels for CPUs and GPUs, embedded in Python | portable parallel iteration and data layout, with no proof of a fixed SIMD representation |
| [Mojo](https://mojolang.org/docs/manual/types/#simd-and-dtype) | a systems language with parameterised SIMD values and CPU and GPU facilities | the width is a `SIMD` type parameter, whereas a Kambr profile fixes it and rejects a rack too wide for one register |
| Research languages | Impala and AnyDSL, Lift and Shine, Accelerate and Dex | staged compilation, rewrite systems and functional data parallelism |

## Four checksums in one pass

[Hæshr](https://github.com/overyonder/haeshr) uses
[Kambr's interleaved loop](https://github.com/overyonder/kambr/tree/main/demo/haeshr)
on supported x86-64 CPUs to compute CRC-32, MD5, SHA-1 and SHA-256 in one
pass. Reordering the same instructions cut CPU time by **22%** compared with
source order and **16%** compared with Hæshr's earlier Odin implementation.

MD5 is the awkward one of the four. Each step needs the result of the one
before it, so there's nothing to share out between lanes, and most of the
processor would have nothing to do while it waited. In Kambr you put MD5
inside a `slow` block, and the
[x86 scheduler](BACKEND.md#scheduling-x86-view-runs) fits the SIMD
instructions for the other checksums in between its steps.

| Implementation | CPU time for 64 MiB |
| --- | ---: |
| Kambr, interleaved | 76.0 ms |
| Hand-scheduled assembly | 78.9 ms |
| Hæshr, earlier Odin build | 90.5 ms |
| Kambr, source order | 97.1 ms |
| RustCrypto with assembly MD5 | 161.3 ms |
| RustCrypto | 166.2 ms |

To see how close Kambr gets to a careful person, we took the loop from Hæshr's
earlier Odin build and put its instructions in order by hand. That's the
assembly row, and it came second. The two Rust rows work through each chunk
four times, with one call to `crc32fast` and one to each of the three
RustCrypto hash functions.

These are medians of 21 runs per implementation on one logical CPU
of a Ryzen 7 5800X3D under Linux. Each run read one buffer in 32 KiB
chunks and wrote all four checksums, including padding and final byte
order. We rotated the order of the implementations and compared all
72 output bytes with the Odin standard library after every run.

[Try the two schedules in the tutorial](PLAYGROUND.md#13-scalar-and-vector-instructions).

## Levenshtein distance

The
[edit distance benchmark](https://github.com/bddicken/languages/tree/main/levenshtein)
asks how many insertions, deletions and substitutions turn one word into
another. To find out, you put one word along the top of a table and the other
down the side, and fill in the cells. With CAT and COT, the cell where C meets
O and the one where A meets C are on the same slanting line. Neither needs the
other. Each only needs cells from the lines before, so a whole line can be
done together, and that's how Kambr goes through the table. With two AVX2
racks of 16-bit scores it does 32 cells each time round the loop.

| Implementation | 2,556 pairs | 7,656 ordered pairs |
| --- | ---: | ---: |
| Kambr, AVX2 | 4.685 ms | 38.607 ms |
| Mk, SIMD | 11.717 ms | 101.585 ms |
| Mk, scalar | 35.323 ms | 385.788 ms |
| C | 57.083 ms | 601.725 ms |
| Rust | 68.283 ms | 858.211 ms |
| Odin | 68.959 ms | 754.728 ms |
| Zig | 83.237 ms | 972.897 ms |

The two columns are for two different word lists. The benchmark has a list of
72 words now, and each pair in it is counted once. Before that it had 88 words
and counted both orders. Every distance matched the benchmark's C
implementation.

These are median elapsed times over 21 runs on the same Ryzen,
including allocation of the results and excluding file I/O and
validation. We used [Rezo Bolkvadze's Mk code](https://pastebin.com/8mRh8GDp)
and the benchmark's C, Odin, Rust and Zig distance functions.
[Run the comparison](https://github.com/overyonder/kambr/tree/main/demo/levenshtein).
