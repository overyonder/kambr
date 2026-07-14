# Rake

**Rake** is a language and compiler that does for speed what Rust does for
safety. It guarantees that vector operations compile to SIMD instructions or
the build fails. You mark scalar code with
[`slow`](docs/spec/08_slow_tier.md#slow-blocks).

[Try Rake in your browser](https://rake-lang.org/docs/playground/) or
[build the compiler](#using-the-compiler).

A rack holds one vector register on a CPU or one `v128` value in WebAssembly.
If your target can't perform a rack operation, Rake rejects it at compile
time.

## Vector operations

<!-- rake-check: verify x86-avx2 aarch64-neon wasm-simd128 -->
```rake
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
lane's result. `| name <| expression` binds a stage of a fused computation: on
AVX2 and NEON, `advance` compiles to one fused multiply-add.

## Targets

| Profile | Rack | What compiles |
| --- | --- | --- |
| `x86-sse2` | one 128-bit XMM register, 4 32-bit lanes | float racks, stack runs and integer view runs |
| `x86-avx2` | one 256-bit YMM register, 8 32-bit lanes | float racks, stack runs and integer view runs |
| `x86-avx512` | one 512-bit ZMM register, 16 32-bit lanes | float racks, stack runs and integer view runs |
| `aarch64-neon` | one 128-bit vector register, 4 32-bit lanes | float racks, a 32-bit integer subset and stack runs, as assembly |
| `wasm-simd128` | one `v128`, 4 `f32` lanes | scratches and combs over float and integer racks, runs over memory, and whole programs with scalar `slow` code, as C |
| `wasm-simd128-relaxed` | as `wasm-simd128` | adds the relaxed SIMD operations, by opt-in |

The [operation reference](docs/spec/01_primitives_operations_and_targets.md)
lists the types and instructions for each target. Rake embeds assembly in C
for native builds and emits C with WebAssembly SIMD intrinsics for the
browser.

## Mixing scalar and vector code

In [counted x86 loops](docs/spec/02_packs_and_run.md#x86-view-runs), Rake can
interleave independent scalar and vector instructions.
[Hæshr](https://github.com/overyonder/haeshr) uses this schedule on supported
x86-64 CPUs to compute four checksums while
[Archivist](https://archivist.over-yonder.tech/?utm_source=github&utm_medium=organic-social&utm_campaign=archivist-tools&utm_content=rake-readme) unpacks game files.
[Compare the schedules](https://rake-lang.org/docs/playground/#lesson-13) or
[run the benchmark](demo/hashr/README.md).

To process an array of records, define a `pack` and store each field in its
own column in a `stack`. A `run` processes the columns in racks and handles
the last partial rack. The scalar `main` function owns the data and calls the
vector code.

<!-- rake-check: run 33 -->
```rake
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
compiler checkout. The portable tests run without cross-compilers. To create
and verify objects, install the tools for your target listed in the
[compiler reference](docs/RAKEC.md#tools-and-environment).

The compiler is `rakec`, written in OCaml. The Nix development shell has
everything you need to build it:

```sh
nix develop --command dune build
nix develop --command dune exec rakec -- --interpret program.rk
nix develop --command dune exec rakec -- --emit-c --target x86-avx2 -o program.c program.rk
nix develop --command dune exec rakec -- --emit-asm --target x86-avx2 -o kernels.s kernels.rk
nix develop --command dune exec rakec -- --verify-native --target wasm-simd128 -o program.o program.rk
```

- `--interpret` runs `main` directly.
- `--emit-c` writes C for a program or a set of vector kernels. On native
  targets Rake embeds its assembly and the platform C compiler handles `slow`
  functions.
- `--emit-asm` writes native assembly for register kernels.
- `--verify-native` compiles an object, disassembles it and checks the vector
  code against the target profile. A native register kernel fails verification
  if it calls a function or spills a register.

On x86 and Arm64, each rack occupies one physical register. On WebAssembly,
Rake emits `v128` SIMD instructions and the runtime allocates physical
registers.

Run `rakec --help` for all modes, `rakec --print-targets` for profiles and
`rakec --print-capabilities` for feature support by target.

## Upgrading from Rake

Release: 0.3.0-alpha.1</strong>

To move from Rake 0.7 to Rake 0.8.0, rename `.rk` files to `.rk`, change
`rake` declarations to `comb` and invoke `rakec`. See
[what changed](CHANGELOG.md) for build and editor settings.

## Documentation

[Language reference](docs/spec/00_syntax.md) · [Tutorial](docs/PLAYGROUND.md)
· [Glossary](docs/GLOSSARY.md) · [Compiler options](docs/RAKEC.md)

[Design goals](docs/GOALS.md) · [Backend](docs/BACKEND.md) ·
[Benchmarks](docs/COMPARISONS.md) · [Tests](test/README.md) ·
[Roadmap](docs/ROADMAP.md) · [Proposed GPU support](docs/GPU.md) ·
[Releases](CHANGELOG.md)

## Licence

[MIT-SLOP](LICENSE).
