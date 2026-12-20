# Kambr fixtures

These are the Kambr side of the 400-element structure of arrays proof. The workload's stack has 400 elements at run time (it doesn't hard-code 400 into the kernel). For `f32s`, the number of lanes in any one rack is determined by the chosen target so no SSE, AVX2 or AVX-512 vector types are declared in these sources.

## Status

- `particles_400_run.kambr` is the classic example of the `advance_x` SoA problem. It has two columns and uses the scalar `dt` at runtime to replace the position column of a stack with a runtime count. The compiler iterates the records with its target native rack. This is type-checked by the harness.
- `advance_rack.kambr` is a semantically equivalent arithmetic body to that of a straight-line `scratch`, compiled as an object using the current AVX2 backend and verified to ensure the rack operations are restricted to YMM registers without any calls, spills, stack use or scalar lane arithmetic. The named `displacement` is a transparent fused alias (the optimizer replaces this and deletes the dead multiply for a single FMA) as opposed to the contraction-disabled C example from the demo or the explicit multiply/add variants in Rust. This demonstrates the current backend slice which only uses registers (not stack runs).
- `reject_sin.kambr` is the primary fail-closed rejection test. Rack-level `sin(values)` is a legal operation at the frontend but there is no current native profile with a compliant inlined implementation of vector sine, so it is rejected at native SSA lowering for AVX2 and NEON rather than being delegated to a library helper or scalarized along lanes. No assembly is emitted for either target.
- `reject_register_pressure.kambr` is secondary and compiler-specific. This passes frontend checking but is rejected at native register allocation for AVX2 as it would require 17 simultaneously live YMM registers whereas the profile only has 16. There is no spill alternative.

## Verification

From the root of the repository in `nix develop`:

```sh
dune exec kambrc -- demo/soa-proof/kambr/particles_400_run.kambr
dune exec kambrc -- --target x86-avx2 --verify-native \
  demo/soa-proof/kambr/advance_rack.kambr \
  -o /tmp/kambr-soa-proof-advance.o
dune exec kambrc -- demo/soa-proof/kambr/reject_register_pressure.kambr
dune exec kambrc -- demo/soa-proof/kambr/reject_sin.kambr
dune exec kambrc -- --target x86-avx2 --emit-asm \
  demo/soa-proof/kambr/reject_sin.kambr \
  -o /tmp/kambr-soa-proof-sin-avx2.s
dune exec kambrc -- --target aarch64-neon --emit-asm \
  demo/soa-proof/kambr/reject_sin.kambr \
  -o /tmp/kambr-soa-proof-sin-neon.s
dune exec kambrc -- --target x86-avx2 --emit-asm \
  demo/soa-proof/kambr/reject_register_pressure.kambr \
  -o /tmp/kambr-soa-proof-pressure.s
```

These first four commands should work. The next two should fail when lowering to native SSA (there is no lowering of sin that will work, and they should not produce assembly). The last command should fail at native register allocation (it will complain that it has 17 YMM registers simultaneously live, and that it doesn't allow spill fallback), but should not produce assembly.

At 400 elements, a stack run does 25 racks with 16-lane AVX-512 racks, 50 with 8-lane AVX2 racks, or 100 with 4-lane 128-bit racks. The number of SoA fields stays at 2 on all of these targets; the number of lanes per rack varies with SIMD width, not the number of stacks.
