# Reductions and scans

A reduction combines all the lanes of a rack into one scalar. A scan gives you
a rack where lane `i` is the reduction of lanes 0 to `i`. They have names
instead of symbols, so you can search for them and say them out loud.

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

The types have to match, because nothing is converted for you. You can also
get a scalar out of a rack with
[`extract(x, lane)`](01_primitives_operations_and_targets.md).

A scratch can return the scalar from a reduction, and a run can bind it as a
uniform with `let <x: T> = ...`. This WebAssembly run works out the spread
once and puts it in every lane of the output:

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

Register kernels can do arithmetic on these scalars too. This one subtracts a
rack's minimum from its maximum:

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

You can add, subtract, multiply and divide `f32` uniforms, and each step
rounds to binary32. `i32` and `u32` uniforms can be added, subtracted and
multiplied, and they wrap. When you use the result with a rack, put it in
angle brackets, like `<offset>` above. Unary minus works on `f32` and `i32`.
On a float it flips the sign bit, so it keeps NaN payloads and gives a zero
the opposite sign. On an integer it wraps, so -2147483648 stays -2147483648.
Arithmetic under a partial lane mask is still WIP* (*work in progress*), and
that includes masked stack runs.

## Lane order

For float rack x of N lanes:

```text
p[0] = x[0]
p[i] = step(p[i - 1], x[i])    for i from 1 to N - 1
```

A reduction returns `p[N - 1]`, and a scan returns `p[0]` to `p[N - 1]`, so
scans are inclusive. Both go from lane 0 upwards. Float sums and products
round to binary32 at every step and in that order, so the compiler can't use a
tree, reassociate, contract or keep extra precision. A rack always has lanes,
so there's no empty case to define.

`all`, `any` and `bitmask` can use a tree, because the order makes no
difference to them. In `bitmask`, each lane keeps its own bit.

Integer sums and products wrap at 2³², signed or not. Minimum and maximum are
signed if the rack is. The order doesn't change any of these, so they can use
a tree as well. A reduction covers the whole rack, including both halves of an
AVX register. For `[2, 3, 1, 4]`, `scan_sum` gives `[2, 5, 6, 10]`. Each scan
starts again at lane 0. To carry a running total from one rack to the next, do
it in the loop of a general run.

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

For floats, each step of `minimum`, `maximum`, `scan_minimum` and
`scan_maximum` does this:

1. If either number is NaN, the answer is the quiet NaN `0x7fc00000`. With 3
   and NaN you get NaN.
2. If they're both zero, it looks at the signs. The minimum is -0 if either
   one is -0, and the maximum is -0 only if they both are. With -0 and +0 you
   get -0 for the minimum and +0 for the maximum.
3. Otherwise you get the smaller or larger number, and the left one if they're
   equal. With 3 and 5 the minimum is 3.

If one lane is NaN, every result from that lane on is NaN, and so is the
reduction. A machine's own minimum or maximum instruction may treat NaN or the
sign of a zero differently, and where it does, a backend can't use it by
itself.

## Restrictions and profiles

In a reduction or scan, each lane depends on the others, so it can't run under
a mask. You can't use one in a `through` block, or in a stack run, where the
tail has a mask. You can't use one in a fused binding either.

Every profile has the reductions and scans for `f32s`, `i32s` and `u32s`, and
the mask reductions for float masks. Other integer widths are WIP*.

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

On x86 the steps use shuffles, permutes, blends and packed arithmetic. Where
the machine's minimum or maximum gets NaN wrong, a comparison afterwards puts
`0x7fc00000` in. NEON does the same with a quiet comparison after `fmin` or
`fmax`. WebAssembly doesn't say what payload a NaN result has, so
`wasm-simd128` compares each operand with itself using `f32x4.ne`, combines
the two with `v128.or`, and picks the result with `v128.bitselect`.

`all` combines lanes with AND and `any` with OR, then a mask turns the answer
into zero or one. `bitmask` gives each true lane its own bit and ORs them
together. Integer reductions shuffle one half of the rack onto the other and
combine them until one lane is left. Integer scans combine lanes 1 apart, then
2, 4 and 8, depending on the rack's width. The first lanes are filled with a
value that changes nothing, and the running result carries across the halves
of an AVX register.

Integer reductions never use scalar arithmetic on lanes. A float result comes
back in `xmm0` on x86, and in the low lane of `v0` on NEON, as AAPCS64 says.
An integer or mask result only moves to the integer return register once it's
finished. The register allocator counts the temporaries, and the object
verifier only allows lanes to move in functions that need it.
