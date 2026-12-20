# Kambr sources

These are the four Kambr files for the [comparison](../README.md).

- `particles_400_run.kambr` moves a whole stack of particles. It replaces the
  position column, using a `dt` passed in when it runs. The script only
  type-checks it.
- `advance_rack.kambr` does the same calculation on one rack. On AVX2 it
  compiles to one fused multiply-add. `displacement` is just a name for part
  of the calculation, so it doesn't get its own instruction.
- `reject_sin.kambr` takes the sine of a rack. It type-checks, but AVX2 and
  NEON don't have a vector sine, so neither will compile it.
- `reject_register_pressure.kambr` needs 17 registers at once. AVX2 has 16,
  and Kambr won't spill.

From the root of the repository, in `nix develop`:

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

The first four work. The next two fail because there's no vector sine, and the
last fails with `17 simultaneously live YMM registers`. None of those three
writes any assembly.
