# Safe roots over a million floats

This benchmark compares a Kambr AVX2 stack run with three C implementations of the same calculation on a million floats. One C build uses scalar instructions, one lets the compiler vectorise the loop and one uses AVX2 intrinsics.

`safe_root.kambr` declares a `Samples` pack, a `safe_root` comb and a `roots` run over an `f32` column. The C loop in `safe_root.c` makes the same choice for each value. It takes the square root of a non-negative input and returns zero otherwise.

Run all four builds in the development shell.

```sh
nix develop --command dune build -j 1 src/bin/main.exe
nix develop --command bash demo/safe-root/run.sh
```

The Kambr profile is AVX2 256-bit 8 floats. The compiler emits the whole loop, increment 8 items each iteration. One million elements requires 125,000 full racks. There's a correctness pass using 1,000,003 elements (with a trailing 3-lane rack). Kambr's native object verifier is a full function test of the selected assembly. C, objects, disassemblies and `timings.tsv` are written to `.build/safe-root/`.

The standalone C harness tests equality of all bits, empty counts and all tail remainders, exact in-place test, and also allocation to guard pages. It also deals with negative zero, quiet NaNs, infinities, and normal signed values. All four kernels have identical result bits, including exact in-place updates. Neither Kambr nor the intrinsic throw arithmetic exceptions on the unused lanes. A normal C comparison can throw `FE_INVALID` on a quiet NaN. The 2-column fixture runs the native vs Kambr's selected-profile interpreter, with an unused byte column and 1-lane remainder.

The timing input is one million pseudo-random finite floats (approx half negative). These are seeded with `0x31415926` using xorshift32. There are 31 timed samples (4 warmups before that) in round robin execution order for the four kernels. Each sample is an average of 4 full runs, and median is reported. The input data is shared across the arrays. No LTO.

Three C builds are reported. The normal optimized build uses GCC `-O3 -mavx2 -ffp-contract=off -fno-fast-math -fno-math-errno`. The autovectorizer is enabled. For explicit scalar comparisons, `-fno-tree-vectorize` is used. `safe_root_avx2.c` uses explicit 8-lane AVX2 instructions with masked memory access to handle the remainder. The fourth kernel is a full Kambr stack run. All samples, median, source and artifact hashes, flags, GCC version and processor are included in the report.

The [5 October measurement](measurement-20261005.tsv) predates the rename from Rake to Kambr. It records the original filenames and checksums. The Ryzen 7 5800X3D ran GCC 14.3 while other work kept its 16 threads busy (load average 15). The table gives the median per million-element pass.

| Kernel | Milliseconds |
| --- | ---: |
| C, vectoriser disabled | 4.00 |
| C, automatic vectorisation | 0.147 |
| C, AVX2 intrinsics | 0.146 |
| Rake, verified AVX2 stack run | 0.147 |

The three vector implementations have similar times. Kambr verifies the
selected vector instructions and the complete run.

## Rejection and algorithm change

The runner also includes the current strict sine comparison from `demo/soa-proof`. Its elementwise `sinf` calls are accepted by GCC. Kambr rejects the native rack sine with `call to 'sin' is not supported by native scratch lowering`.

`bounded_sine.c` and `bounded_sine.kambr` substitute that general computation with a 9th order polynomial over the domain `[-0.5, 0.5]` radians. GCC vectorizes the inlined C polynomial and Kambr's AVX2 object passes verification. An independent `sinf` look-up table for 8000 equally spaced inputs is used to check accuracy. Maximum absolute error is `2.98023224e-8` for both versions. This is included in `bounded-sine.tsv` by the runner and the code that is accepted is disassembled. The accuracy and range of the polynomial are part of the algorithm contract for this example.
