# Primitives, operations, and targets

A rack is one vector value. Its type gives its element, so `f32s` is a rack
of `f32` lanes, and the target profile gives its width.

## Profiles

| Profile | Register | `f32` lanes | Status |
| --- | --- | ---: | --- |
| `x86-sse2` | one 128-bit XMM register, SSE2 | 4 | `f32s` and the 32-bit integer subset below, as GNU assembly |
| `x86-avx2` | one 256-bit YMM register, AVX2 and FMA3 | 8 | `f32s` and the 32-bit integer subset below, as GNU assembly |
| `x86-avx512` | one 512-bit ZMM register, AVX-512F | 16 | `f32s` and the 32-bit integer subset below, as GNU assembly |
| `aarch64-neon` | one 128-bit vector register, AAPCS64 | 4 | `f32s` and the 32-bit integer subset below, as GNU assembly |
| `wasm-simd128` | one `v128` | 4 | float and integer scratches and combs, runs and whole programs, as C |
| `wasm-simd128-relaxed` | one `v128` | 4 | `wasm-simd128` and the relaxed SIMD operations |
| `scalar` | none | 1 | WIP*, without the one-register guarantee |

We're still working on whatever says WIP in the table, and if you ask the
compiler for one of those today it'll turn you down.

If you don't give a `--target` you get `native`, which is the best profile
that your own machine can run. On x86 that's AVX-512F if you've got it, then
AVX2 with FMA, then SSE2. On AArch64 it's Advanced SIMD. The
[GPU profiles](../GPU.md) are only a proposal, so asking for one of those is
an error. A kernel that needs eight lanes can be built with `--width 8`, and
then the compiler will stop if the profile has any other number. It won't
split a rack or narrow it to make it fit.

The x86 profiles also support
[counted integer view runs](02_packs_and_run.md#x86-view-runs).
SSE2 and AVX2 can use 16-bit lanes in these runs. The SSE2 profile
can opt into [four-word operations](#four-word-operations).

## Float racks

Kambr 0.8.0 compiles these operations on `f32s` racks:

| Operation | `x86-sse2` | `x86-avx2` | `x86-avx512` | `aarch64-neon` | `wasm-simd128` |
| --- | :-: | :-: | :-: | :-: | :-: |
| `+` `-` `*` `/`, negation, `sqrt`, `abs`, `min` `max`, `floor` `ceil` `trunc` `nearest` | yes | yes | yes | yes | yes |
| comparisons, `and` `or` `not` on masks, `select`, `if` on a mask | yes | yes | yes | yes | yes |
| `if` on a direct uniform `f32`, `i32` or `u32` comparison, or a Boolean uniform | yes | yes | yes | yes | yes |
| `to_i32` `to_u32` (nearest-even, saturating) | yes | yes | yes | yes | yes |
| `sum` `product` `minimum` `maximum`, the scans, `extract`, `insert`, `shuffle` | yes | yes | yes | yes | yes |
| `all` `any` `bitmask` on float comparison masks | yes | yes | yes | yes | yes |
| arithmetic on `f32`, `i32` and `u32` uniform results, and unary minus on `f32` and `i32` uniforms, in register kernels | yes | yes | yes | yes | yes |
| `fma(a, b, c)` | ISA limit† | yes | yes | yes | ISA limit† |
| `exp` `log` `log2` `tanh` | WIP* | WIP* | WIP* | WIP* | yes |

†`fma(a, b, c)` is `a * b + c` with one rounding. SSE2 and strict
WebAssembly SIMD have no fused multiply-add instruction, so they reject it.

A scratch or comb may return a rack, a mask, a scalar from a float reduction
or extraction, a `bool` from `all` or `any`, or a `u32` from `bitmask`. `%`
has no float form, and `true` and `false` have no rack form, so a mask comes
from a comparison. `sin`, `cos`, `tan`, `pow` and `atan2` type-check but have
no lowering, so the compiler rejects them on every profile.

`select(mask, a, b)` takes `a` in the mask's lanes and `b` elsewhere, and so
does `if mask then a else b`. `if <c> then a else b` with a uniform condition,
which can be a Boolean from `all` or `any`, chooses one rack for every
participating lane, as [control flow](05_control_flow.md) describes.

`abs` takes the magnitude of each lane, changing −0 to +0. It's a bitwise
operation, so it raises no floating-point exception.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch magnitudes(values: f32s) -> f32s:
  abs(values)
```

`min(a, b)` and `max(a, b)` are IEEE 754 minimum and maximum: a quiet NaN if
either lane is NaN, and −0 below +0.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch clamp(values: f32s, <low: f32>, <high: f32>) -> f32s:
  min(max(values, <low>), <high>)
```

`floor`, `ceil`, `trunc` and `nearest` round each lane to an integral float.
`floor` rounds towards negative infinity, `ceil` towards positive infinity,
and `trunc` towards zero. `nearest` chooses the nearest integer with ties to
even, so 1.5 becomes 2 and 2.5 also becomes 2. A zero result keeps the input's
sign, infinities stay unchanged and NaNs become quiet NaNs.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch whole_values(values: f32s) -> f32s:
  nearest(values)
```

## Integer racks

Integer arithmetic on racks wraps. These are the `i32s` and `u32s` operations
on the physical profiles, with as many lanes as `f32s`:

| Native operation | `i32s` | `u32s` |
| --- | :-: | :-: |
| wrapping `+`, `-` and `*`, `min` and `max`, the six lane comparisons | yes | yes |
| `bit_and`, `bit_or`, `bit_xor`, `bit_andnot`, and bit shifts by a literal from 0 to 31 or a uniform `u32` | yes | yes |
| selection with a lane mask, and `all`, `any` and `bitmask` of a comparison | yes | yes |
| literal and marked uniform broadcasts, and `if` on a direct comparison of uniforms | yes | yes |
| static one- and two-rack `shuffle`, literal-index `extract` and `insert` | yes | yes |
| `bitcast` to `i32s`, `u32s` or `f32s`, and `to_f32` | yes | yes |
| reductions and inclusive scans | yes | yes |
| negation and `abs` | yes | WIP* |

Racks stay in full vector registers. There's no loop over lanes, and a kernel
that would have to spill won't compile. [The backend](../BACKEND.md) lists the
instructions for each profile. An integer or float mask can select either kind
of rack. [Native stack runs](02_packs_and_run.md#stack-runs) take `f32`, `i32`
and `u32` columns. `widen` loads signed 8- and 16-bit columns into `i32s`, and
unsigned ones into `u32s`.

`bitcast` changes a rack's element type and keeps every bit, so -1 in an
`i32s` lane becomes 4294967295 in a `u32s`. You can cast a float to an integer
and back without losing the sign of a zero or a NaN's payload, and it never
raises an exception.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch unsigned_bits(values: i32s) -> u32s:
  bitcast(u32s, values)

scratch float_bits(values: f32s) -> u32s:
  bitcast(u32s, values)

scratch floats_from_bits(values: u32s) -> f32s:
  bitcast(f32s, values)
```

An integer literal takes the type and range of the parameter you pass it to,
so a `u32` parameter accepts `<4294967295>`. Without a type it has the range
of an `i32`. `let values: u32s = <value>` puts the same value in every lane.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch unsigned_identity(<value: u32>) -> u32:
  <value>

scratch unsigned_limit() -> u32:
  unsigned_identity(<4294967295>)

scratch repeated_bits(<value: u32>) -> u32s:
  let values: u32s = <value>
  values
```

Negation and `abs` wrap too, so both turn −2³¹ into −2³¹. Unary minus only
works on signed racks. Multiplication keeps the low 32 bits. On `u32s`,
comparisons, `min` and `max` run from 0 to 2³²−1, so a lane with bit 31 set is
bigger than one without.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch increment(values: u32s) -> u32s:
  values + <1>

scratch negate(values: i32s) -> i32s:
  -values

scratch magnitude(values: i32s) -> i32s:
  abs(values)

scratch product(a: u32s, b: u32s) -> u32s:
  a * b

scratch clamp_signed(values: i32s) -> i32s:
  min(max(values, <-17>), <29>)

scratch clamp_unsigned(values: u32s) -> u32s:
  min(max(values, <2147483648>), <4294967294>)

scratch greater(a: i32s, b: i32s) -> i32s:
  if a > b then a else b

scratch negative_bits(values: i32s) -> u32:
  bitmask(values < <0>)

scratch unsigned_high_bits(values: u32s) -> u32:
  bitmask(values >= <2147483648>)
```

WebAssembly has more integer operations, listed in the next table. Its racks
are 128 bits, so a `u8s` has 16 lanes, an `i16s` has 8, `i32s` and `u32s` have
4, and `i64s` and `u64s` have 2.

| Operation | `u8s` | `i16s` | `i32s` | `u32s` | `i64s` | `u64s` |
| --- | :-: | :-: | :-: | :-: | :-: | :-: |
| `+` `-` | yes | yes | yes | yes | yes | yes |
| `*` | WIP* | yes | yes | yes | yes | yes |
| negation | WIP* | yes | yes | WIP* | yes | WIP* |
| `abs` | yes | yes | yes | WIP* | yes | WIP* |
| `min` `max` | yes | yes | yes | yes | WIP* | WIP* |
| comparisons, and so `select` and `bitmask` | yes | yes | yes | yes | yes | WIP* |
| bitwise operations and bit shifts | yes | yes | yes | yes | yes | yes |
| `shuffle` `extract` `insert` | yes | yes | yes | yes | yes | yes |
| `sum` `product` `minimum` `maximum` | WIP* | WIP* | yes | yes | WIP* | WIP* |
| `scan_sum` `scan_product` `scan_minimum` `scan_maximum` | WIP* | WIP* | yes | yes | WIP* | WIP* |

`u8s` and `u32s` compare as unsigned and the other integer racks as signed.
`abs` on a `u8s` treats each lane as a signed byte. There's no integer
division on racks. Reductions and scans wrap, and their minimum and maximum
are signed if the rack is. An integer literal next to an integer rack becomes
a rack of the same type, as in `a + 1` or `min(a, <0>)`.

Conversions between integer and float racks:

- `dot(a, b)` takes two `i16s` racks and gives an `i32s`. Lane `i` is
  `a[2i] * b[2i] + a[2i+1] * b[2i+1]`, wrapping.
- `narrow(a, b)` packs two `i32s` racks into one `i16s`, with `a`'s lanes
  first. Each lane saturates to 16 bits.
- `widen_low(x)` and `widen_high(x)` zero-extend the low or high eight lanes
  of a `u8s` to an `i16s`.
- `to_f32(x)` converts an `i32s` or `u32s` to `f32s`. It rounds to nearest,
  with ties to even.
- `to_i32(x)` converts an `f32s` to `i32s` with the same rounding. It
  saturates to 32 bits, and NaN becomes zero.
- `to_u32(x)` converts an `f32s` to `u32s`. Negative values and NaN become
  zero, and anything over 4294967295 becomes 4294967295.
- `bitcast(i32s, x)` keeps the bits and changes the type.

`to_f32`, `to_i32` and `to_u32` also work on the physical profiles, in
register kernels and native stack runs. In a `through` block or a partial
rack, inactive lanes convert zero instead of their own value. In an active
lane, a signalling NaN can raise invalid-operation and a conversion can raise
inexact, depending on the caller's
[floating-point environment](#floating-point-values).

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch signed_floats(values: i32s) -> f32s:
  to_f32(values)

scratch unsigned_floats(values: u32s) -> f32s:
  to_f32(values)

scratch rounded_integers(values: f32s) -> i32s:
  to_i32(values)

scratch rounded_unsigned_integers(values: f32s) -> u32s:
  to_u32(values)
```

<!-- kambr-check: verify wasm-simd128 -->
```kambr
scratch accumulate(sums: i32s, pair: i16s, weights: i16s) -> i32s:
  sums + dot(pair, weights)

scratch requantise(low: i32s, high: i32s, low_scale: f32s, high_scale: f32s) -> i16s:
  | a <| to_i32(to_f32(low) * low_scale)
  | b <| to_i32(to_f32(high) * high_scale)
  max(narrow(a, b), <0>)
```

## Four-word operations

In an [x86 view run](02_packs_and_run.md#x86-view-runs) on `x86-sse2`, a
`u32s` rack contains four words. These operations act on that group as a
whole. Lane 0 holds the word at the lowest address. The result is another
`u32s` rack.

Use `--x86-features` to enable the required instructions on the destination
CPU. The option leaves the rack width unchanged. For example,
`--x86-features sha,ssse3,pclmul` enables all the operations below. The
compiler rejects a missing extension during instruction selection.

| Operation | Effect | Extension |
| --- | --- | --- |
| `reverse_bytes(x)` | Reverse the bytes within each word | SSSE3 |
| `carryless_mul(a, b, <i>, <j>)` | Multiply half `i` of `a` by half `j` of `b` as binary polynomials and return the full 128-bit product | PCLMUL |
| `sha1_message1(a, b)`, `sha1_message2(a, b)` | First and second stages of SHA-1 message expansion | SHA |
| `sha1_next_e(a, w)` | Add the next SHA-1 E value from `a` to the high word of `w` | SHA |
| `sha1_rounds4(a, w, <phase>)` | Four SHA-1 rounds, starting in lane 3 with E included in the first message word | SHA |
| `sha256_message1(a, b)`, `sha256_message2(a, b)` | First and second stages of SHA-256 message expansion | SHA |
| `sha256_rounds2(cdgh, abef, wk)` | Two SHA-256 rounds using the low two message words plus their constants in `wk`. Return the updated A, B, E and F | SHA |

The half selectors are constants, 0 for the low 64 bits and 1 for
the high 64 bits. The SHA-1 phase is a constant from 0 through 3,
one per group of 20 rounds. SHA-1 packs A through D in lanes 3
through 0. The two SHA-256 state racks use the same high-to-low
order within each group.

The
[four-checksum example](https://github.com/overyonder/kambr/tree/main/demo/haeshr)
uses these operations and a scalar MD5 calculation in one loop.

## Bitwise operations and bit shifts

`bit_and(a, b)`, `bit_or(a, b)` and `bit_xor(a, b)` work on two integer racks
of the same type, and `bit_andnot(a, b)` is `a & ~b`. Either operand can be a
uniform of that type. The result is a rack even if both are.

`shift_bits_left(x, n)` moves each lane's bits towards the high end and fills
with zeros. `shift_bits_right(x, n)` moves them towards the low end and fills
with zeros. `shift_bits_right_signed(x, n)` fills with the sign bit instead.
`n` is a literal smaller than the lane's width, or a uniform `u32`, which
wraps at that width.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch clear_bits(values: u32s, <removed: u32>) -> u32s:
  bit_andnot(values, <removed>)
```

The signed right shift copies the top bit, even in a `u32s`. With a runtime
`<amount: u32>`, 32-bit lanes use only the low five bits, so 32 shifts by zero
and 4294967295 shifts by 31.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch high_bits(values: u32s) -> u32s:
  shift_bits_right(values, 24)

scratch sign_bits(values: i32s) -> i32s:
  shift_bits_right_signed(values, 31)

scratch shifted(values: u32s) -> u32s:
  shift_bits_left(values, 7)

scratch shifted_by(values: u32s, <amount: u32>) -> u32s:
  shift_bits_left(values, <amount>)
```

`shift_left`, `shift_right`, `rotate_left` and `rotate_right` are reserved for
moving whole lanes. They don't work yet.

<!-- kambr-check: verify wasm-simd128 -->
```kambr
scratch step_east(here: u64s, open: u64s, board: u64s, <carry: u32>) -> u64s:
  let moving = bit_and(here, open)
  let moved = bit_or(shift_bits_left(moving, 1), shift_bits_right(moving, <carry>))
  bit_or(here, bit_and(moved, board))
```

## Lane extraction

`extract(values, 3)` gives you lane 3 as a scalar. The index has to be a
literal that fits the rack: 0 to 3 on SSE2 and NEON, 0 to 7 on AVX2, 0 to 15
on AVX-512. It works on `f32s`, `i32s` and `u32s` on the physical profiles,
and on every rack type on WebAssembly.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch fourth(values: f32s) -> f32:
  extract(values, 3)

scratch add_fourth(values: f32s) -> f32s:
  let <picked: f32> = extract(values, 3)
  values + <picked>

scratch fourth_unsigned(values: u32s) -> u32:
  extract(values, 3)
```

You get the exact bits, even for a signalling NaN, and it never raises an
exception. An integer stays signed or unsigned like its rack. It isn't
supported in native stack runs yet (WIP*).

## Lane insertion

`insert(values, 3, <replacement>)` gives you a copy of the rack with lane 3
replaced by a uniform of the same element type. `values` doesn't change. The
index works the same way as in `extract`.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch replace_fourth(values: f32s, <replacement: f32>) -> f32s:
  insert(values, 3, <replacement>)

scratch copy_first_to_fourth(values: f32s) -> f32s:
  let <picked: f32> = extract(values, 0)
  insert(values, 3, <picked>)

scratch replace_fourth_unsigned(values: u32s, <replacement: u32>) -> u32s:
  insert(values, 3, <replacement>)
```

It keeps every bit and never raises an exception. It's WIP* in native stack
runs too.

## Shuffles

`shuffle(a, [i0, i1, ...])` builds a rack out of `a`'s lanes. You give one
literal index for each output lane. `shuffle(a, b, [i0, i1, ...])` picks from
both, and `b`'s lanes are numbered after `a`'s. You can repeat a lane or leave
it out. The wrong number of indices, or one out of range, is a compile error.
It works on the same rack types as `extract`.

<!-- kambr-check: verify x86-sse2 aarch64-neon wasm-simd128 -->
```kambr
scratch reversed(values: f32s) -> f32s:
  shuffle(values, [3, 2, 1, 0])

scratch interleaved(a: f32s, b: f32s) -> f32s:
  shuffle(a, b, [0, 4, 1, 5])

scratch interleaved_bits(a: u32s, b: u32s) -> u32s:
  shuffle(a, b, [0, 4, 1, 5])
```

The 128-bit profiles need four indices, as above. AVX2 needs eight and AVX-512
sixteen:

<!-- kambr-check: verify x86-avx2 -->
```kambr
scratch rotated(values: f32s) -> f32s:
  shuffle(values, [1, 2, 3, 4, 5, 6, 7, 0])

scratch rotated_bits(values: i32s) -> i32s:
  shuffle(values, [1, 2, 3, 4, 5, 6, 7, 0])
```

A shuffle can move lanes between the two halves of an AVX2 register. It keeps
every bit and never raises an exception. It's WIP* in native stack runs.

## Bitmasks

`bitmask(mask)` returns a `u32` with one bit for each lane, lane zero in bit
zero, and zero above the lane count. `all(mask)` returns true when every
lane is true, and `any(mask)` when at least one is.

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch positive_bits(values: f32s) -> u32:
  bitmask(values > <0.0>)

scratch every_positive(values: f32s) -> bool:
  all(values > <0.0>)

scratch some_positive(values: f32s) -> bool:
  any(values > <0.0>)
```

Boolean results are exactly zero or one. Inside a register kernel, a
`bitmask` result supports wrapping addition, subtraction and multiplication,
and further scalar operations are WIP*. Cross-lane reductions are forbidden
in a `through` block, and mask reductions are WIP* in native stack runs.
Masks from integer racks other than `i32s` and `u32s` reduce on WebAssembly
only:

<!-- kambr-check: verify wasm-simd128 -->
```kambr
scratch occupied_bits(tiles: u8s) -> u32:
  bitmask(tiles != <0>)
```

## Floating-point values

Float arithmetic is IEEE 754 binary32, rounded to nearest with ties to even.
Every comparison with a NaN operand is false, `!=` included, so `a != b`
means that `a` and `b` are ordered and different.

Native kernels inherit the caller's floating-point environment, and Kambr
doesn't change it. The caller needs to select round-to-nearest with ties to
even and disable flushing subnormals to zero: `FTZ` and `DAZ` clear in
x86's `MXCSR`, and `FZ` clear in AArch64's `FPCR`. NEON also needs
`FPCR.AH` clear where it exists, because that bit changes `fmin` and
`fmax`'s NaN and signed-zero rules, as the
[Arm instruction reference](https://documentation-service.arm.com/static/67e40f3398aa3c3b6eea6a85)
describes.

Native comparisons, `min` and `max` raise invalid-operation only for a
signalling NaN in an active lane.

`wasm-simd128` contracts nothing, so the target and `kambrc --interpret`
agree on every result bit that isn't a NaN. `x86-avx2`, `x86-avx512` and
`aarch64-neon` contract an `f32` multiply and an add into one fused
multiply-add when both are in one fused region, as
[fused bindings](04_fused_bindings.md) describe, and the result then has the
fused rounding. A NaN result's sign and payload aren't specified, except
where an operation defines them, as the strict minimum and maximum of
[reductions and scans](06_reductions_and_scans.md) do.

`exp`, `log`, `log2` and `tanh` use Cephes' single-precision polynomials as
fixed binary32 sequences, so the interpreter, the slow tier's C and the rack
code agree bit for bit.

## Relaxed SIMD

`--target wasm-simd128-relaxed` adds four operations. `relaxed_madd(a, b, c)`
is `a * b + c` and `relaxed_nmadd(a, b, c)` is `-(a * b) + c`, rounded once or
twice depending on the machine. `relaxed_min(a, b)` and `relaxed_max(a, b)`
also depend on the machine when a lane is NaN, or when the two are zeros with
opposite signs. You can't use any of them in a `through` block. The plain
`wasm-simd128` target rejects them, and if one got into the finished module
anyway, its verifier would reject that too.

<!-- kambr-check: verify wasm-simd128-relaxed -->
```kambr
scratch blend(a: f32s, b: f32s, weight: f32s) -> f32s:
  relaxed_madd(a - b, weight, b)
```

## Calling conventions

C can call a scratch or a comb. Its parameters arrive in registers and its
result returns in one. No profile passes an argument on the stack, so a
function that would need to is rejected.

On x86, the function is a hidden global symbol following the System V
convention. Rack, mask and `f32` parameters take the eight SSE-class argument
registers in their order of appearance. A uniform `f32` occupies the low
lane of an XMM register. A rack or mask uses XMM on SSE2, YMM on AVX2, or
ZMM on AVX-512. Native `i32s` and `u32s` use the same register class as
`f32s`, with a 32-bit integer in each lane. The result uses register zero of
the same class, or `xmm0` for a scalar `f32`. `all` and `any` return C
`bool` in `al`, with the full `eax` set to zero or one, and `bitmask`
returns `uint32_t` in `eax`.

`i32`, `u32` and `bool` uniforms take the six C integer argument registers,
`edi`, `esi`, `edx`, `ecx`, `r8d` and `r9d`, counted separately from the
SIMD registers, and move into vector registers at entry. An `i32` or `u32`
result returns in `eax`. A C `bool` argument's upper register bits are
unspecified, so Kambr reads only its value bit. This follows the
[System V AMD64 ABI](https://gitlab.com/x86-psABIs/x86-64-ABI) and
[AAPCS64](https://github.com/ARM-software/abi-aa/blob/main/aapcs64/aapcs64.rst).

| Profile | Rack arguments | Rack result | C caller flags |
| --- | --- | --- | --- |
| `x86-sse2` | `xmm0`–`xmm7` | `xmm0` | `-msse2` |
| `x86-avx2` | `ymm0`–`ymm7` | `ymm0` | `-mavx2 -mfma` |
| `x86-avx512` | `zmm0`–`zmm7` | `zmm0` | `-mavx512f` |

SSE2 reserves `xmm15` for instruction lowering and allocates the other 15
vector registers, while AVX2 has 16 and AVX-512 has 32.

In this scratch on AVX2, `a` arrives in `ymm0`, `scale` in `xmm1` and `b` in
`ymm2`:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch scaled_sum(a: f32s, <scale: f32>, b: f32s) -> f32s:
  a * <scale> + b
```

In this AVX2 scratch, `low` arrives in `edi`, `values` in `ymm0`, and `high`
in `esi`. Both uniforms take part in unsigned lane arithmetic:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
scratch bounded_values(<low: u32>, values: u32s, <high: u32>) -> u32s:
  min(max(values, <low>), <high>)
```

On `aarch64-neon`, SIMD parameters take `v0` to `v7` in their order of
appearance, a uniform `f32` sits in the low lane of its register, and rack
and `f32` results return in `v0`. The integer results of `all`, `any` and
`bitmask` return in `w0`, following the C `bool` or `uint32_t` ABI. Integer
and Boolean uniforms take `w0` to `w7` with a separate counter, then move
into allocated vector registers at entry. Signed and unsigned 32-bit results
also return in `w0`. The register allocator uses `v0` to `v7` and `v16` to
`v31`, because AAPCS64 makes the low halves of `v8` to `v15` callee-saved,
and saving them would need the stack.

On `wasm-simd128`, the function is C, `static inline` unless
`KAMBR_WASM_LINKAGE` is defined. A rack or mask is a `v128_t`, a uniform `f32`
a `float`, a 64-bit uniform a `uint64_t`, and any other uniform, `bool` or
`bitmask` result a `uint32_t`. A slow caller's boundary wrapper uses
`int32_t` for signed `i32` values, with the same bits.

A numeric uniform is broadcast across the rack at each use, such as
`<scale>`. A run's boundary is in
[packs and runs](02_packs_and_run.md#the-c-boundary), and a whole program's
in [the slow tier](08_slow_tier.md).

## Verification

`--verify-native` assembles the emitted code, or compiles the emitted C,
then disassembles the object and checks register kernels:

- x86 profiles: only instructions from the profile's list, no calls, no stack
  register, no memory operand except a constant load relative to `rip`, every
  rack in a whole XMM, YMM or ZMM register, cross-lane instructions only in
  selected reductions, scans, extractions, insertions and shuffles, and exactly
  the compiler's selected fused multiply-adds.
- `aarch64-neon`: only listed instructions, no calls, no stack, no `v8` to
  `v15`, no scalar arithmetic, loads only of literal constants, every rack in
  a whole 128-bit register, lane broadcasts and insertion only in selected
  cross-lane functions (reductions, scans, extractions, insertions and
  shuffles, plus uniform broadcasts), and exactly the selected fused
  multiply-adds.
- `wasm-simd128`: a scratch or comb contains only locals, constants, and SIMD
  and scalar register instructions, with no calls, memory or branches.

A native `bool`, `i32` or `u32` result has one additional permitted
instruction: the transfer from the low lane of vector register zero into the
platform's integer return register, immediately before `ret`. This exception
permits neither scalar arithmetic nor an intermediate scalar lane transfer.

On WebAssembly, clang may exchange one vector instruction for an equivalent
one, such as a splatted zero for a constant, or compute arithmetic on splats
of uniforms as scalars and splat the result. The verifier accepts both,
because both stay in registers.

Native stack runs and x86 view runs include loop and memory instructions.
Their verifier compares each complete function with the separately assembled
selection, including its literal bytes, and rejects unresolved relocations.
[The C boundary](02_packs_and_run.md#the-c-boundary) defines the callers'
obligations.
