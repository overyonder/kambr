# Rust SoA comparison kernels

This crate implements the particle update for the [SoA comparison](../README.md) in Rust. It also includes the register pressure and sine cases so you can see the instructions LLVM emits for them.

```text
output_x[i] = position_x[i] + velocity_x[i] * dt
```

The scalar, four-lane SSE2 and eight-lane AVX2 versions all update 400 particles by default. Pass `403` on the command line to exercise the scalar tail of each SIMD loop.

The Rust intrinsics perform separate multiplication and addition, rounding twice. Kambr can fuse the two operations on AVX2 and NEON, rounding once. That difference can affect the result.

To compile and sanity-check on the host:

```sh
cargo run --release --manifest-path demo/soa-proof/rust/Cargo.toml -- 400
cargo run --release --manifest-path demo/soa-proof/rust/Cargo.toml -- 403
```

Note there is no global target feature necessary. The per-function features are:

```text
advance_x_sse2:  #[target_feature(enable = "sse2")]
advance_x_avx2:  #[target_feature(enable = "avx2")]
pressure20_avx2: #[target_feature(enable = "avx2")]
reject_register_pressure_avx2: #[target_feature(enable = "avx2")]
RUSTFLAGS:       unset
```

The runtime dispatch is done with `is_x86_feature_detected!`. To get assembly for inspection without changing the feature assumptions:

```sh
cargo rustc --release --manifest-path demo/soa-proof/rust/Cargo.toml \
  --lib -- --emit=asm
```

The `.s` files are under `demo/soa-proof/rust/target/release/deps/`. Note the exported `advance_x_*` and `pressure20_avx2` symbols. To build a host-specific comparison version, use `RUSTFLAGS='-C target-cpu=native'` (optional, might autovectorize scalar baseline as well, not the reference build).

`pressure20_avx2` creates 20 distinct `__m256` column values that are live at once, without ever being stored as part of an output. There are only 16 architectural YMM registers in AVX2. Rust allows the function to compile, and leaves the spilling/reloading to LLVM; there is no language prohibition on a SIMD intrinsic program if you can't keep all the desired vector values in registers.

`reject_register_pressure_avx2` is a verbatim translation of the negative Kambr DAG: eight input racks, nine distinct named `a + b` temporaries, followed by a left-associative sum of `t0..t8` and `a..h`. It's exported and not inlined, but there is no use of volatile access, assembly, `black_box`, or optimizer barrier. Because the nine adds have identical observed values, Rust does not guarantee that the nine temporaries will survive optimization. See the assembly and check if the test compiler eliminates them, recomputes them, or spills them.

The canonical build on `rustc 1.96.0` removes the 9 source additions that are common expressions thanks to common-subexpression elimination in LLVM. It calculates `a + b` once, holds on to this value, and keeps adding it in the desired sequence. It fuses `c..h` into memory operands and does not spill a vector in this function. So Rust is able to accept the source by optimizing away the source-level register pressure, and does not recognize the 9 rack identities or that maintaining them would violate the desired register contract. The `pressure20_avx2` case is left as an uncollapsible stress test; the canonical build for this case does spill/reload vectors.

The second negative example is `sin_array_scalar`, which has strict `f32::sin` over a column of runtime length without fast-math and without any custom approximation. Stable Rust on x86 has no packed sine intrinsic; any packed call to a math library or a scalar loop over sinf is an optimizer/backend artifact rather than an intrinsic that this program can supply.

The canonical assembly for `sin_array_scalar` on `rustc 1.96.0` unrolls in groups of 4 but still makes 4 calls to scalar sinf. LLVM is shuffling scalar results through XMM/stack temporary storage, and does not generate either a packed sine instruction or a packed call to a vector math library.
