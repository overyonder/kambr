# Reductions and scans

A reduction reduces all lanes of a rack to a scalar, and a scan produces a rack with the reduction of lanes 0 through i in lane i. The names are identifiers, not operators, so they're easy to locate in code and say out loud.

| Form | Operand | Result | Each step |
| --- | --- | --- | --- |
| `sum(x)` | `f32s` | `f32` | binary32 addition |
| `product(x)` | `f32s` | `f32` | binary32 multiplication |
| `minimum(x)` | `f32s` | `f32` | strict minimum |
| `maximum(x)` | `f32s` | `f32` | strict maximum |
| `sum(x)` | `i32s` / `u32s` | matching `i32` / `u32` | wrapping 32-bit addition |
| `product(x)` | `i32s` / `u32s` | matching `i32` / `u32` | wrapping 32-bit multiplication |
| `minimum(x)` / `maximum(x)` | `i32s` / `u32s` | matching `i32` / `u32` | signed / unsigned extrema |
| `all(m)` | mask | `bool` | and |
| `any(m)` | mask | `bool` | or |
| `bitmask(m)` | mask | `u32` | one bit per lane |
| `scan_sum(x)` | `f32s` | `f32s` | binary32 addition |
| `scan_product(x)` | `f32s` | `f32s` | binary32 multiplication |
| `scan_minimum(x)` | `f32s` | `f32s` | strict minimum |
| `scan_maximum(x)` | `f32s` | `f32s` | strict maximum |
| `scan_sum(x)` | `i32s` / `u32s` | same rack type | wrapping 32-bit addition |
| `scan_product(x)` | `i32s` / `u32s` | same rack type | wrapping 32-bit multiplication |
| `scan_minimum(x)` / `scan_maximum(x)` | `i32s` / `u32s` | same rack type | signed / unsigned extrema |

Nothing converts an operand to fit. `extract(x, lane)` in [primitives, operations, and targets](01_primitives_operations_and_targets.md) also turns a rack into a scalar.

A scratch can produce the scalar from a reduction, and a run can bind that as a uniform with `let <x: T> = ...`. This WebAssembly run computes the spread once, and then broadcasts it to all lanes of the output rack:

<!-- kambr-check: run 103 -->
```kambr
scratch top(values: f32s) -> f32:
  maximum(values)

run prefix_sums(x: []f32, out: mut []f32):
  out[<0>] <- scan_sum(x[<0>])

run spread(x: []f32, out: mut []f32):
  let <width: f32> = top(x[<0>]) - minimum(x[<0>])
  out[<0>] <- <width>

slow main() -> i32:
  values: [4]f32 := [1.0, 2.0, 3.0, 4.0]
  sums: [4]f32 := [0.0; 4]
  prefix_sums(values, sums)
  width: [4]f32 := [0.0; 4]
  spread(values, width)
  return i32(sums[3] * 10.0 + width[0])
```

Register kernels can also perform arithmetic on uniform results, so you can produce a single `f32` value by subtracting the minimum value in a rack from its maximum:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch spread(values: f32s) -> f32:
  maximum(values) - minimum(values)

scratch adjusted_counts(counts: u32s) -> u32s:
  let <offset: u32> = extract(counts, 0) * <4294967295> + 1
  counts + <offset>

scratch negative_total(values: f32s) -> f32:
  -sum(values)
```

Arithmetic is defined on `f32` uniforms as addition, subtraction, multiplication and division, with rounding each step using binary32, and on `i32` and `u32` as wrapping addition, subtraction and multiplication. When a scalar meets a rack, it's tagged as a uniform, as with `<offset>` above. You can also use unary minus on `f32` and `i32` uniforms. Float negation inverts the sign bit and preserves zero signs and NaN payloads, and signed negation wraps (so negating −2147483648 yields −2147483648). Arithmetic is WIP (work in progress) under a partial lane mask (including within a masked stack run).

## Lane order

For float rack x of N lanes:

```text
p[0] = x[0]
p[i] = step(p[i - 1], x[i])    for i from 1 to N - 1
```

A reduction produces `p[N - 1]` and a scan produces `p[0]` to `p[N - 1]` (each scan is inclusive). The fold is always from lane 0 to higher. No implementation is allowed to use a tree or reassociate, contract, or store a larger intermediate value (each addition and multiplication are rounded to binary32, in that order). Racks always have lanes (no empty case, no identity value).

For mask reductions, the associative bitwise operations allow a tree combination of lane groups in an implementation. `all` and `any` give the same truth value regardless of order, and `bitmask` preserves the bit position of each lane.

For integer add and mult, wrapping is modulo 2³² (even for signed values), and extrema preserve the ordering of the input (signed or unsigned). These operations are also associative, allowing tree combination of lane groups in an implementation without changing the result. A reduction will include all lanes (values from divisions in an AVX register). For `[2, 3, 1, 4]`, `scan_sum` will give `[2, 5, 6, 10]`. Each invocation begins a new prefix from lane 0; carrying forward the running prefix is separate work (in a general run's loop).

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch total_counts(counts: u32s) -> u32:
  sum(counts)

scratch lowest_score(scores: i32s) -> i32:
  minimum(scores)

scratch counts_so_far(counts: u32s) -> u32s:
  scan_sum(counts)

scratch best_so_far(scores: i32s) -> i32s:
  scan_maximum(scores)
```

## Floating-point minimum and maximum

For floats, the minimum, maximum, `scan_minimum` and `scan_maximum` steps each

1. return the quiet NaN `0x7fc00000` if either argument is NaN,
2. when both arguments are zero return -0 for minimum if either is -0, and for maximum only if both are,
3. otherwise return the smaller or larger argument, and the left one if they are equal.

Once you've got a NaN in, all the following prefixes and the reduction are that NaN. The backend can't just use a machine minimum or maximum directly where the NaN or signed-zero rules differ.

## Restrictions and profiles

All lanes of a scan or reduction are dependent and therefore can't be executed under a mask. This means they fail a through block and a stack run, since the mask of the tail would apply to them, and they fall outside fused bindings, since a reduction exits the rack and a scan determines its lanes.

All profiles implement scans, reductions and mask reductions on `f32s`, `i32s`, `u32s` and float masks. Other integer widths for scans and reductions are WIP.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch running_total(values: f32s) -> f32s:
  scan_sum(values)
```

| Profile | Float reduction or scan | Mask reductions |
| --- | --- | --- |
| `x86-sse2` | 3 ordered steps | 2 permute-and-combine stages |
| `x86-avx2` | 7 ordered steps | 3 stages |
| `x86-avx512` | 15 ordered steps | 4 stages |
| `aarch64-neon` | 3 steps, each broadcasting the next lane with `dup` before full-width arithmetic, with `ins` placing a scan's prefix | 2 stages |
| `wasm-simd128` | 3 steps, each moving a lane into place with `i8x16.shuffle` | `all` and `any` as `all_true` and `v128.any_true` |

x86 steps use shuffles, permutations, blends and packed arithmetic. Where the machine minimum or maximum differs in its treatment of NaN, a comparison is used afterwards to select `0x7fc00000`. NEON uses a quiet compare after fmin or fmax, and `wasm-simd128` has `f32x4.min` or `f32x4.max`, followed by `f32x4.ne` self-comparisons of each operand, a `v128.or` and a `v128.bitselect`, since WebAssembly doesn't define the payload of a NaN result.

Mask reductions are ANDed for all and ORed for any, and a vector mask converts this to one or zero. bitmask first gives each true lane a bit weight, and ORs these. Integer reductions shuffle the disjoint groups of lanes with full-width shuffles and packed arithmetic or extrema. Integer scans combine prefixes at distances 1, 2, 4 and 8 as the rack width demands, with the initial lanes being filled in with the neutral element of the operation and with prefix carries being propagated across subdivisions of AVX registers.

Integer reductions have no scalar lane arithmetic. The result of a float reduction is returned in `xmm0` on x86 and the low lane of `v0` on NEON, in line with AAPCS64, whereas the integer and mask results pass back into the C integer return register only when complete. The allocator takes into account the intermediate registers on NEON, and the one extra temporary vector register for the mask reductions, and the object verifier only allows lane transfers in the specified cross-lane functions.
