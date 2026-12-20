# Rust versions

This crate has the Rust side of the [comparison](../README.md): the particle
update, the sine loop and the two register examples.

```text
output_x[i] = position_x[i] + velocity_x[i] * dt
```

There's a scalar version, a four-lane SSE2 version and an eight-lane AVX2
version. They move 400 particles by default. With 403 there are a few left
over, so the scalar loop at the end of each SIMD version runs too.

```sh
cargo run --release --manifest-path demo/soa-proof/rust/Cargo.toml -- 400
cargo run --release --manifest-path demo/soa-proof/rust/Cargo.toml -- 403
```

The intrinsics multiply and then add, which rounds twice. Kambr can fuse the
two on AVX2 and NEON and round once, so the last bit can differ.

You don't need any `RUSTFLAGS`. Each function turns on the features it needs,
and the program checks the processor with `is_x86_feature_detected!`. To get
the assembly:

```sh
cargo rustc --release --manifest-path demo/soa-proof/rust/Cargo.toml \
  --lib -- --emit=asm
```

It goes in `demo/soa-proof/rust/target/release/deps/`. Look for `advance_x_*`
and `pressure20_avx2`. If you build with `-C target-cpu=native`, LLVM may
vectorise the scalar version as well.

## What rustc 1.96.0 does

`pressure20_avx2` wants 20 `__m256` values at the same time and AVX2 has 16
registers. It compiles without a warning. If you read the assembly you'll find
that LLVM has put some of them on the stack and loads them again later.

Kambr won't compile `reject_register_pressure_avx2`. Rust will, because LLVM
can see that `a + b` is the same sum all nine times, whatever we've called it.
It works it out once, so the registers never fill up.

`sin_array_scalar` calls `f32::sin` for every number in a column. Rust hasn't
got a vector sine for x86, so that's a call to `sinf` each time. The loop has
been unrolled, so there are four of them in a row.