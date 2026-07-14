# Rake sources

These are the four Rake files for the [comparison](../README.md).

- `particles_400_run.rk` moves a whole stack of particles. It replaces the
  position column, using a `dt` passed in when it runs. The script only
  type-checks it.
- `advance_rack.rk` does the same calculation on one rack. On AVX2 it
  compiles to one fused multiply-add. `displacement` is just a name for part
  of the calculation, so it doesn't get its own instruction.
- `reject_sin.rk` takes the sine of a rack. It type-checks, but AVX2 and
  NEON don't have a vector sine, so neither will compile it.
- `reject_register_pressure.rk` needs 17 registers at once. AVX2 has 16,
  and Rake won't spill.

From the root of the repository, in `nix develop`:

```sh
dune exec rakec -- demo/soa-proof/rake/particles_400_run.rk
dune exec rakec -- --target x86-avx2 --verify-native \
  demo/soa-proof/rake/advance_rack.rk \
  -o /tmp/rake-soa-proof-advance.o
dune exec rakec -- demo/soa-proof/rake/reject_register_pressure.rk
dune exec rakec -- demo/soa-proof/rake/reject_sin.rk
dune exec rakec -- --target x86-avx2 --emit-asm \
  demo/soa-proof/rake/reject_sin.rk \
  -o /tmp/rake-soa-proof-sin-avx2.s
dune exec rakec -- --target aarch64-neon --emit-asm \
  demo/soa-proof/rake/reject_sin.rk \
  -o /tmp/rake-soa-proof-sin-neon.s
dune exec rakec -- --target x86-avx2 --emit-asm \
  demo/soa-proof/rake/reject_register_pressure.rk \
  -o /tmp/rake-soa-proof-pressure.s
```

The first four work. The next two fail because there's no vector sine, and the
last fails with `17 simultaneously live YMM registers`. None of those three
writes any assembly.
