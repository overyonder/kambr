# Rust SoA comparison kernels

The reference implementation of a SoA operation is provided by this crate.

```text
output_x[i] = position_x[i] + velocity_x[i] * dt
```

There is a scalar version and hand-optimized SSE2 (4 lane) and AVX2 (8 lane) versions that use intrinsics. Each of the intrinsic versions has an accompanying scalar version of the tail. The default particle count is 400, and a command line number (e.g., `403`) will exercise a non-multiple tail.

The SIMD versions explicitly call the multiply and add intrinsics, holding onto two operations and two roundings. To activate FMA, one needs to use a separate width-specific intrinsic and target feature. In the Kambr source, there is a single fused data-flow region that the compiler can see; the current AVX2 and NEON backends use FMA without further incantation or user-selected slow path. The formula itself is a machine-contract comparison, not a bit-wise equality on rounding-sensitive inputs.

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

## AVX-512 limitation on stable Rust

As of the tested stable `rustc 1.96.0`, the `std::arch::x86_64` AVX-512 intrinsics and AVX-512 `target_feature` names are still unstable; thus this stable-only crate cannot honestly provide an intrinsic `advance_x_avx512` variant (that would require nightly feature gates or stable inline assembly or a non-Rust SIMD backend, and that's all part of the comparison - portable source does not magically choose 4 or 8 or 16 lanes, you wrote the 4- and 8-lane loops and now you want a 16-lane one).
