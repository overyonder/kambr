# Rake and other languages

Rake's closest relative in existing languages is Intel's ISPC, since both allow the programmer to directly describe parallel lanes, while Bend 2 allows the programmer to describe parallel tasks.

## Ways to write SIMD code

| Approach | Left to the programmer |
| --- | --- |
| A C or Rust scalar loop | confirming that autovectorisation happened at the intended width, without helper calls, and still happens after the next change to the source or compiler |
| SIMD libraries for C++ and Rust | portable vector types remove some target-specific syntax, but compiling doesn't require one register per value, no spills, no calls and no scalar replacement |
| C or Rust intrinsics | writing and dispatching an implementation for each width, while the compiler still allocates registers and may spill vectors |
| A Rake profile | choosing the profile. The compiler proves the profile's rules or rejects the program |

The `demo/soa-proof` harness in the compiler repo does `output_x[i] = position_x[i] + velocity_x[i] * dt` for 400 particles, in Rake, strict C and Rust. Then it does `sin()` of all lanes. No build has a vector sin so with the strict flags of the harness the C and Rust builds call scalar `sinf()` for each value, while the Rake build stops because `call to 'sin' is not supported by native scratch lowering`.

## Rake and ISPC

ISPC is a C-like programming language for expressing a single program for multiple CPU vector lanes. It takes a similar approach to Rake, where the source code describes multiple lanes rather than relying on an optimiser to discover SIMD within a scalar loop, and the target controls the number of lanes. Both languages have a distinction between values shared between the lanes and values local to lanes, the ability to execute different code depending on an execution mask, special syntax and types for columnar data layouts, and the ability to target both CPU and GPU architectures.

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

and in Rake:

```rake
pack Particles {
  f32: position_x, velocity_x;
}

run advance_x(particles: stack Particles, <dt: f32>) -> stack Particles:
  particles with { position_x: particles.position_x + particles.velocity_x * <dt> }
```

ISPC maintains familiar imperative loop constructs, indices, assignments and pointers. Values held in the gang vary by lane unless marked uniform. Rake uses a pure expression without any explicit loop or index. The program is then executed over entire columns of a stack. These are decomposed into racks by the compiler. Shared values are marked, with angle brackets.

| | ISPC | Rake |
| --- | --- | --- |
| Parallel unit | a gang of program instances, which may be wider than one CPU vector | a rack: one physical CPU vector register or one WebAssembly `v128` |
| Columns | `soa<n>` makes an `n`-wide structure of arrays | a `pack` describes a record, and a `stack` holds its columns |
| Divergence | `if`, loops and calls become uniform or varying from their operands | tines define masks, through blocks compute under them, and a sweep picks each lane's result |
| Back end | LLVM selects instructions and allocates registers, for CPUs and Intel Xe GPUs | Rake's own selection and allocation for SSE2, AVX2, AVX-512F and NEON, and C intrinsics for WebAssembly |
| Machine rules | gang semantics are preserved | the compiler also rejects split racks, scalar lane loops, spills and helper calls wherever the profile forbids them |
| Maturity | an established production compiler, used in renderers such as [OSPRay](https://www.ospray.org/index.html) and [Embree](https://github.com/RenderKit/embree) | native stack runs compile on four CPU profiles and WebAssembly, while native general runs and GPU targets are in progress |

The ISPC [performance guide](https://ispc.github.io/perfguide.html) and its [Xe guide](https://ispc.github.io/ispc_for_xe.html) explain the penalties for irregular accesses which must become gathers, scatters or serialised loads. Or for register pressure which leads to spills. Rake takes these penalties as hard rules, which it will reject your program for violating. It also includes diagnostics identifying the offending operation. The [ISPC guide](https://ispc.github.io/ispc.html) describes the language.

## GPU execution: Rake, ISPC and Bend

On an NVIDIA GPU, a warp is a set of 32 threads which all share the same values for each lane and all perform the same operation on those values, except in cases of divergence where some lanes may not be used. The program controls which work to do on which lanes, and the hardware controls which warps are scheduled at any given time. (NVIDIA's [SIMT description](https://docs.nvidia.com/cuda/cuda-programming-guide/03-advanced/advanced-kernel-programming.html#simt-execution-model))

| | Rake GPU design | ISPC | Bend 2 |
| --- | --- | --- | --- |
| Parallel work | rack lanes mapped onto a specified warp or subgroup | SPMD program instances in a gang | independent parallel calls, arranged as binary fork–join tasks |
| Lowering | Rake checks the lane mapping, and NVIDIA allocates and schedules | LLVM and the Intel GPU compiler lower gangs for Xe | the runtime distributes tasks across CPU or GPU workers |
| Guarantee | rejection of hidden serial lane work and forbidden spills or helpers | defined gang, mask and uniform/varying semantics | none for balance, which stays the programmer's job |
| Still needs measurement | lane activity, occupancy, memory transactions and elapsed time | branch coherence, spills, memory costs and elapsed time | task balance, divergence, scheduling costs and elapsed time |
| Availability | [design only](GPU.md) | CPU and Intel Xe GPU targets | CPU and GPU parallel-call paths |

Bend 2's API requires the programmer to provide independent work that all takes approximately the same amount of time. There is a fork/join scheduler that splits this work up once, and a ! operator which allows a call and any nested calls to be submitted to the GPU. This comparison uses the [Bend 2 guide as of revision 75cc360](https://github.com/bendlang/bend/blob/75cc36027d1ead249c6f8a2e6d22dfe75b261c17/guide/GUIDE.md#parallelism), and the ISPC guides as of [documentation revision c22f07f](https://github.com/ispc/ispc.github.com/tree/c22f07f9f626e32393741ccb5f3c7e145db40bbd).

## Other languages for parallel kernels

| Language | Provides | Difference from Rake |
| --- | --- | --- |
| [Halide](https://halide-lang.org/docs/) | image and stencil pipelines in C++, with the algorithm separate from its schedule | a programmer or autoscheduler chooses widths, tiling and placement, and nothing checks them as register rules |
| [Futhark](https://futhark-lang.org/) | a purely functional array language for CUDA, OpenCL or multithreaded CPUs | bulk and nested array parallelism, where Rake keeps each rack one profile-sized vector |
| CUDA, HIP, shader languages and [Slang](https://docs.shader-slang.org/en/stable/external/slang/docs/user-guide/08-compiling.html) | GPU programming over threads, warps, waves and subgroups | Rake's proposed GPU profile would also prove its lowering and resource rules or reject the artifact |
| [Taichi](https://docs.taichi-lang.org/docs/hello_world) | parallel kernels for CPUs and GPUs, embedded in Python | portable parallel iteration and data layout, with no proof of a fixed SIMD representation |
| [Mojo](https://mojolang.org/docs/manual/types/#simd-and-dtype) | a systems language with parameterised SIMD values and CPU and GPU facilities | the width is a `SIMD` type parameter, whereas a Rake profile fixes it and rejects a rack too wide for one register |
| Research languages | Impala and AnyDSL, Lift and Shine, Accelerate and Dex | staged compilation, rewrite systems and functional data parallelism |
