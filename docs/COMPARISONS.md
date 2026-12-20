# Kambr and other languages

Kambr and ISPC both let you program parallel lanes directly. Kambr also checks how the compiler implements the work on the selected target. Bend 2 expresses parallelism through independent tasks.

## Ways to write SIMD code

| Approach | Left to the programmer |
| --- | --- |
| A C or Rust scalar loop | confirming that autovectorisation happened at the intended width, without helper calls, and still happens after the next change to the source or compiler |
| SIMD libraries for C++ and Rust | portable vector types remove some target-specific syntax, but compiling doesn't require one register per value, no spills, no calls and no scalar replacement |
| C or Rust intrinsics | writing and dispatching an implementation for each width, while the compiler still allocates registers and may spill vectors |
| A Kambr profile | choosing the profile. The compiler proves the profile's rules or rejects the program |

The `demo/soa-proof` harness in the compiler repo does `output_x[i] = position_x[i] + velocity_x[i] * dt` for 400 particles, in Kambr, strict C and Rust. Then it does `sin()` of all lanes. No build has a vector sin so with the strict flags of the harness the C and Rust builds call scalar `sinf()` for each value, while the Kambr build stops because `call to 'sin' is not supported by native scratch lowering`.

## Kambr and ISPC

Both ISPC and Kambr let you share values across lanes, mask off parts of a calculation and store fields in columns. The target sets the vector width. ISPC supports CPUs and Intel Xe GPUs. Kambr currently targets CPUs and WebAssembly.

The same update-all-particles operation on a structure of arrays in ISPC:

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

ISPC uses a `foreach` loop and indices. Values can vary by lane or stay uniform across the group. Kambr applies a single expression to entire columns. The compiler divides them into racks, and the angle brackets mark shared values.

| | ISPC | Kambr |
| --- | --- | --- |
| Parallel unit | a gang of program instances, which may be wider than one CPU vector | a rack: one physical CPU vector register or one WebAssembly `v128` |
| Columns | `soa<n>` makes an `n`-wide structure of arrays | a `pack` describes a record, and a `stack` holds its columns |
| Divergence | `if`, loops and calls become uniform or varying from their operands | tines define masks, through blocks compute under them, and a sweep picks each lane's result |
| Back end | LLVM selects instructions and allocates registers, for CPUs and Intel Xe GPUs | Kambr's own selection and allocation for SSE2, AVX2, AVX-512F and NEON, and C intrinsics for WebAssembly |
| Machine rules | gang semantics are preserved | the compiler also rejects split racks, scalar lane loops, spills and helper calls wherever the profile forbids them |
| Maturity | an established production compiler, used in renderers such as [OSPRay](https://www.ospray.org/index.html) and [Embree](https://github.com/RenderKit/embree) | stack runs on four CPU profiles and WebAssembly, integer view runs on x86 and general view runs on WebAssembly |

The ISPC [performance guide](https://ispc.github.io/perfguide.html) and its [Xe guide](https://ispc.github.io/ispc_for_xe.html) explain the penalties for irregular accesses which must become gathers, scatters or serialised loads. Or for register pressure which leads to spills. Kambr takes these penalties as hard rules, which it will reject your program for violating. It also includes diagnostics identifying the offending operation. The [ISPC guide](https://ispc.github.io/ispc.html) describes the language.

## GPU execution: Kambr, ISPC and Bend

An [NVIDIA warp](https://docs.nvidia.com/cuda/cuda-programming-guide/03-advanced/advanced-kernel-programming.html#simt-execution-model) groups 32 threads. Each thread has its own values. The program controls which lanes take part in an operation, and the hardware schedules warps.

| | Kambr GPU design | ISPC | Bend 2 |
| --- | --- | --- | --- |
| Parallel work | rack lanes mapped onto a specified warp or subgroup | SPMD program instances in a gang | independent parallel calls, arranged as binary fork–join tasks |
| Lowering | Kambr checks the lane mapping, and NVIDIA allocates and schedules | LLVM and the Intel GPU compiler lower gangs for Xe | the runtime distributes tasks across CPU or GPU workers |
| Guarantee | rejection of hidden serial lane work and forbidden spills or helpers | defined gang, mask and uniform/varying semantics | none for balance, which stays the programmer's job |
| Still needs measurement | lane activity, occupancy, memory transactions and elapsed time | branch coherence, spills, memory costs and elapsed time | task balance, divergence, scheduling costs and elapsed time |
| Availability | [design only](GPU.md) | CPU and Intel Xe GPU targets | CPU and GPU parallel-call paths |

Bend 2's API requires the programmer to provide independent work that all takes approximately the same amount of time. There is a fork/join scheduler that splits this work up once, and a ! operator which allows a call and any nested calls to be submitted to the GPU. This comparison uses the [Bend 2 guide as of revision 75cc360](https://github.com/bendlang/bend/blob/75cc36027d1ead249c6f8a2e6d22dfe75b261c17/guide/GUIDE.md#parallelism), and the ISPC guides as of [documentation revision c22f07f](https://github.com/ispc/ispc.github.com/tree/c22f07f9f626e32393741ccb5f3c7e145db40bbd).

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

[Hæshr](https://github.com/overyonder/haeshr) uses [Kambr’s interleaved loop](https://github.com/overyonder/kambr/tree/main/demo/haeshr) on supported x86-64 CPUs to compute CRC-32, MD5, SHA-1 and SHA-256 in one pass. Reordering the same instructions cut CPU time by **22%** compared with source order and **16%** compared with Hæshr’s earlier Odin implementation.

Each MD5 step needs the result of the previous one. Putting MD5 inside a `slow` block lets the [x86 scheduler](BACKEND.md#scheduling-x86-view-runs) interleave independent SIMD instructions with that scalar work.

| Implementation | CPU time for 64 MiB |
| --- | ---: |
| Kambr, interleaved | 76.0 ms |
| Hand-scheduled assembly | 78.9 ms |
| Hæshr, earlier Odin build | 90.5 ms |
| Kambr, source order | 97.1 ms |
| RustCrypto with assembly MD5 | 161.3 ms |
| RustCrypto | 166.2 ms |

For the assembly comparison we reordered the loop from Hæshr’s earlier Odin build by hand. The Rust versions called `crc32fast` and the three RustCrypto hash functions once per chunk.

These are medians of 21 runs per implementation on one logical CPU
of a Ryzen 7 5800X3D under Linux. Each run read one buffer in 32 KiB
chunks and wrote all four checksums, including padding and final byte
order. We rotated the order of the implementations and compared all
72 output bytes with the Odin standard library after every run.

[Try the two schedules in the tutorial](PLAYGROUND.md#13-scalar-and-vector-instructions).

## Levenshtein distance

The [edit distance benchmark](https://github.com/bddicken/languages/tree/main/levenshtein)
asks how many insertions, deletions and substitutions turn one word
into another. Kambr computes cells along an anti-diagonal of the table.
Each cell on that line depends only on earlier lines. Two AVX2 racks
of 16-bit scores let one loop iteration update 32 cells.

| Implementation | 2,556 pairs | 7,656 ordered pairs |
| --- | ---: | ---: |
| Kambr, AVX2 | 4.685 ms | 38.607 ms |
| Mk, SIMD | 11.717 ms | 101.585 ms |
| Mk, scalar | 35.323 ms | 385.788 ms |
| C | 57.083 ms | 601.725 ms |
| Rust | 68.283 ms | 858.211 ms |
| Odin | 68.959 ms | 754.728 ms |
| Zig | 83.237 ms | 972.897 ms |

The current list has 72 words, with each pair counted once. The
older list has 88 words, with both orders counted. Every distance matched the benchmark’s C implementation.

These are median elapsed times over 21 runs on the same Ryzen,
including allocation of the results and excluding file I/O and
validation. We used [Rezo Bolkvadze's Mk code](https://pastebin.com/8mRh8GDp)
and the benchmark's C, Odin, Rust and Zig distance functions.
[Run the comparison](https://github.com/overyonder/kambr/tree/main/demo/levenshtein).
