# SoA machine-contract proof

This is a comparison of a single runtime-length SoA operation, in Kambr, strict C, and stable Rust. The arithmetic is identical, and we do not assume that the arithmetic contracts are identical:

```text
output_x[i] = position_x[i] + velocity_x[i] * dt
```

The top-level data is 400 particles. A rack of `f32s` has 4 lanes (SSE2 or NEON), 8 (AVX2), or 16 (AVX-512). So 400 elements needs 100, 50 or 25 full-rack iterations. There is a `stack` holding the SoA columns and their runtime count, passed in from the caller.

The single source for Kambr is compiled for each target profile. This is not run-time dispatch. Either scalar loops with autovectorization, or hand-coded/dispatched sets of intrinsic functions of varying widths, are available for both C and Rust. The unique contract for Kambr is that an accepted rack cannot be split, scalarized, spilled, or funneled through a helper call. If the target profile cannot honor the contract, it will not be compiled.

## What the harness proves today

The current production compiler can compile the rack-level positive case for AVX2 and NEON, considering the named intermediate to be a transparent fused alias and then generating one scalar broadcast and one packed FMA. The strict C build without contraction, and the hand-written Rust intrinsic functions which explicitly ask for separate multiply and add operations, prevent this case from producing one FMA. A different contract or an explicit FMA intrinsic would be needed for this. This is the point of the positive case: Kambr selects the faster legal graph without the source needing to spell out a width or optimization request.

This is a comparison of x86 register kernels, so the 400 stack run is not an end-to-end comparison of whole-stack runs; only type-checked here.

The major negative case is strict sine. C and Rust both allow a normal runtime-count sin loop, which emits scalar sinf calls instead of a packed sine implementation in the recorded strict builds. Kambr allows the semantics but forbids native emission since it doesn't have call-free rack sine lowering. This is an illustration of fail-closed compilation, not that C and Rust can never vectorize sine in other libraries or relaxed flags.

The identical register-pressure DAG provides another instructive result. C and Rust common-subexpression-eliminate the 9 equal `a + b` values, avoiding a spill. Kambr currently conservatively forbids this because of 17 live YMM values, which preserves the source fused graph. This is an indication of the contract, but not of better optimization. Other stress kernels at separate 20/24 streams show the other side, where Rust and C compile non-collapsible AVX2 pressure by emitting vector stack traffic instead of rejecting the program.

## Run

From the repository root:

```console
nix develop -c dune build
nix develop -c bash demo/soa-proof/run_demo.sh
```

The runner:

1. type-checks the source for the Kambr pack example;
2. verifies the current AVX2 rack object;
3. confirms that the sine and pressure examples of Kambr fail;
4. runs the C and Rust correctness checks at counts 400 and 403; and
5. runs `tools/soa_report.py` to produce `out/report.json`, `out/report.tsv`, `out/report.txt`, compiler logs and function-bounded disassembly.

This report includes information about instruction widths, packed/scalar op counts, calls, branches, stack accesses, symbol sizes, compiler versions, compiler flags, and code duplication. No effort has been made to collapse these into a subjective "better assembly" metric.

## Fairness and claims

- The positive sources express the same formula, but not the same rounding contract. Kambr allows and currently chooses FMA with one rounding. Canonical C is built with `-ffp-contract=off` and the Rust SIMD variants actually use separate multiply and add intrinsics. There is potential for discrepancies on inputs that show the difference between fused and separate rounding.
- This is a report on contract and machine code evidence, not a statement on numerical equivalence of these two policies.
- The canonical ABI allows for output that does not overlap any of the inputs, or exactly overlaps one entire input field. No partial overlap is allowed.
- The ISA limits are given per object, not per row. So an AVX2 row may not use AVX-512.
- Stable Rust 1.96 does not expose any stable AVX-512 intrinsics or target-feature annotations, so the Rust intrinsic comparison only goes up to AVX2.
- Assembly evidence is not a performance benchmark. No performance statement is being made here.
- The scalar, autovector, and hand-intrinsic rows for C and Rust are reported separately because they are at different levels of abstraction.

Counts 399 and 401 belong in the completed pack/tail gate. For the lane counts 4/8/16 the full-plus-tail decompositions are `99+3`, `49+7`, `24+15` and `100+1`, `50+1`, `25+1`.
