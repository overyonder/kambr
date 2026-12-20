# [![Kambr, an eight-toothed comb and a longship under the aurora](.github/kambr.svg)](https://kambr.over-yonder.tech/)

Kambr is a programming language for SIMD kernels. Its values are racks, one
vector register each on a physical CPU target and one `v128` value in the
WebAssembly virtual machine. Outside `slow` code, the compiler uses vector
instructions wherever the selected profile supports the source operation, or
it refuses the program. It never replaces rack work with hidden scalar loops
or helper calls. The language and its documentation are at
[kambr.over-yonder.tech](https://kambr.over-yonder.tech/).

What Rust does for safety with `unsafe {}`, Kambr does for speed with
`slow {}`. Mark the scalar part of a calculation with a
[slow block](docs/spec/08_slow_tier.md#slow-blocks). In a counted x86
loop, Kambr can interleave the scalar instructions with independent
rack work. Try changing the order in
[lesson 13](https://kambr.over-yonder.tech/docs/playground/#lesson-13) or
[run the four-checksum benchmark](demo/hashr/README.md).

Release: 0.8.0. Upgrading from Rake 0.7? Rename `.rk` files to `.kambr`,
change `rake` declarations to `comb` and invoke `kambrc`.
See [what changed](CHANGELOG.md) for build and editor settings.

We built Kambr while optimising [Archivist](https://archivist.over-yonder.tech/?utm_source=github&utm_medium=organic-social&utm_campaign=archivist-tools&utm_content=kambr-readme),
our game launcher. [Skjár](https://skjar.dev/) draws the collection.
[Hashr](https://archivist.over-yonder.tech/hashing) identifies the files.

<!-- kambr-check: verify x86-avx2 aarch64-neon wasm-simd128 -->
```kambr
scratch advance(positions: f32s, velocities: f32s) -> f32s:
  | scaled <| velocities * <0.5>
  | moved  <| positions + scaled
  moved

tine #valid(values: f32s) means values >= <0.0>

comb safe_root(values: f32s) -> f32s:
  through #valid(values) into rooted:
    sqrt(values)

  sweep:
    | #valid(values) => rooted
    | #valid(values) gaps => <0.0>
```

`<0.5>` is a uniform, one scalar shared by every lane. `#valid` is a reusable
tine predicate, and `through` computes roots only in its selected lanes.
`gaps` selects the complementary lanes, including NaNs. The sweep picks each
lane's result. `| name <| expression` binds a stage of a
fused computation: on AVX2 and NEON, `advance` compiles to one fused
multiply-add.

## Targets

| Profile | Rack | What compiles |
| --- | --- | --- |
| `x86-sse2` | one 128-bit XMM register, 4 32-bit lanes | float racks, stack runs and integer view runs |
| `x86-avx2` | one 256-bit YMM register, 8 32-bit lanes | float racks, stack runs and integer view runs |
| `x86-avx512` | one 512-bit ZMM register, 16 32-bit lanes | float racks, stack runs and integer view runs |
| `aarch64-neon` | one 128-bit vector register, 4 32-bit lanes | float racks, a 32-bit integer subset and stack runs, as assembly |
| `wasm-simd128` | one `v128`, 4 `f32` lanes | scratches and combs over float and integer racks, runs over memory, and whole programs with scalar `slow` code, as C |
| `wasm-simd128-relaxed` | as `wasm-simd128` | adds the relaxed SIMD operations, by opt-in |

The scalar fallback remains WIP (work in progress), and the compiler rejects
code for it. Kambr 0.8.0
compiles slow orchestration with register kernels as native C and
objects. It embeds Kambr's selected assembly, checks the kernels in the final
object, and supports uniform `f32`, `i32`, `u32` and `bool` parameters and `f32`,
`bool`, `i32` or `u32` results at the boundary from slow code. Other native
scalar kernel boundaries remain WIP. Platform C
imports and exports, header-backed unions, typed C callbacks and process
arguments are supported too. SSE2, AVX2, AVX-512 and NEON also compile stack
runs: calculations applied to whole stacks, which replace columns of the
result's stack in place, mask them with `where`, or keep only the selected
records with `compact`, with checked partial racks. Explicit `widen` reads
signed or unsigned byte and 16-bit columns into 32-bit working racks. Stored
columns stay compact, and the tail reads only existing records. Native `bitcast` between `i32s`
and `u32s` preserves every lane's bits. `to_f32` converts either integer type
numerically, and `to_i32` or `to_u32` rounds and saturates floats to the
corresponding integer range. These conversions also compile in native stack
runs.
The physical profiles also compile direct uniform
`f32` comparisons as vector selections, including within through masks and
stack run tails. Native `i32s` and `u32s` support wrapping add/subtract and
bitwise AND/OR/XOR. Signed `i32s` comparisons produce masks for selection
and mask reductions. `sum`, `product`, `minimum` and `maximum` reduce an
`i32s` or `u32s` rack to one result of the matching scalar type.
The corresponding `scan_` operations keep every inclusive prefix in a rack.
The [operation reference](docs/spec/01_primitives_operations_and_targets.md#integer-racks)
lists the implemented subset and remaining work.
The 32-bit integer and C ABI additions are included in 0.8.0, and the current
development branch adds stack runs and
[counted x86 loops](docs/spec/02_packs_and_run.md#x86-view-runs). On
`wasm-simd128`, a whole program becomes one C file
with a C entry point, and every selected instruction is written as one
`wasm_simd128.h` intrinsic.

A whole program has vector runs and scalar slow code. Slow code never holds a
rack, and a scalar becomes a rack only where it is marked:

<!-- kambr-check: run 33 -->
```kambr
pack Samples {
  f32: value;
  u8: quality;
}

run weigh(samples: stack Samples, <scale: f32>) -> stack Samples:
  let quality = to_f32(widen(samples.quality))
  samples with { value: samples.value * <scale> + quality }

run running_sum(x: []f32, out: mut []f32, <n: i32>):
  total := <0.0>
  for <i: i32> from <0> up to <n> by <4>:
    total <- total + x[<i>]
    out[<i>] <- total

state calls: i32 := 0

slow main() -> i32:
  values: [8]f32 := [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
  qualities: [8]u8 := [0, 1, 0, 1, 0, 1, 0, 1]
  let weighed = weigh(stack Samples { value: values, quality: qualities }, <0.5>)
  sums: [8]f32 := [0.0; 8]
  running_sum(weighed.value, sums, <8>)
  calls <- calls + 1
  return i32(sums[7] * 4.0) + calls
```

## Using the compiler

With [opam](https://opam.ocaml.org/) installed, run `opam install .` from the
compiler checkout. The portable tests run without cross-compilers. To create and
verify objects, install the tools for your target listed in the
[compiler reference](docs/KAMBRC.md#tools-and-environment).

The compiler is `kambrc`, an OCaml program. It is self-contained in the Nix development shell:

```sh
nix develop --command dune build
nix develop --command dune exec kambrc -- --interpret program.kambr
nix develop --command dune exec kambrc -- --emit-c --target x86-avx2 -o program.c program.kambr
nix develop --command dune exec kambrc -- --emit-asm --target x86-avx2 -o kernels.s kernels.kambr
nix develop --command dune exec kambrc -- --verify-native --target wasm-simd128 -o program.o program.kambr
```

`--interpret` runs main in the semantics of the Kambr executable. `--emit-c` creates a C unit corresponding to an entire program or to register kernels. On physical targets the C unit includes Kambr's assembly for kernels and runs. The platform C compiler lowers ordinary slow functions. `--emit-asm` produces register-kernel assembly for a physical target. `--verify-native` creates an object and then disassembles it and verifies the vector functions against the rules in the profile. A scratch or a comb contains only register work from the instruction list of the profile: no calls and no stack. On x86 and AArch64, each rack is an entire physical register and the object contains exactly the fused multiply-adds chosen by the compiler. In WebAssembly, Kambr adheres to the `v128` values and SIMD instructions of the virtual machine, and does not attempt to override the physical register allocation of the runtime. A wasm run also includes the uniform address/loop/bounds work which is expressed in the source, but never scalarises the rack work. See `kambrc --help` for all the modes, `--print-targets` for the profiles and `--print-capabilities` for the status of each language feature in the frontend and on each profile.

## Documentation

The [syntax reference](docs/spec/00_syntax.md) lists each form and links
to its definition. [Goals](docs/GOALS.md) states the
language's promises, [the backend](docs/BACKEND.md) how the compiler keeps
them, and [the roadmap](docs/ROADMAP.md) what comes next. [The
playground](docs/PLAYGROUND.md) is an interactive tutorial in thirteen lessons,
[the glossary](docs/GLOSSARY.md) defines the terms, and [Kambr and other
languages](docs/COMPARISONS.md) and [GPU profiles](docs/GPU.md) set Kambr
beside ISPC and Bend 2. The GPU contract is a design, not an implemented
backend. Its first proposed profile maps racks across NVIDIA warp lanes,
emits PTX and verifies the ahead-of-time cubin, including that matrix
products run on the tensor cores in their declared formats and that each
fused region is one kernel. It separates checked
execution properties from occupancy, memory costs and elapsed time, which
still need measurement.
[The kambrc command](docs/KAMBRC.md) lists its modes and options,
[`test/README.md`](test/README.md) describes the tests, and
[`CHANGELOG.md`](CHANGELOG.md) the releases.

## Licence

MIT, in [`LICENSE`](LICENSE).
