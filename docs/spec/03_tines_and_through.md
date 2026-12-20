# Tines, through and sweeps

A tine selects lanes, a through block computes under that mask, and the
sweep chooses the value that leaves each lane.

<!-- kambr-check: run 15 -->
```kambr
tine #valid(values: f32s) means values >= <0.0>

comb safe_root(values: f32s) -> f32s:
  through #valid(values) into rooted:
    sqrt(values)

  sweep:
    | #valid(values) => rooted
    | #valid(values) gaps => <0.0>

run roots(x: []f32, out: mut []f32, <n: i32>):
  for <i: i32> from <0> up to <n> by <4>:
    out[<i>] <- safe_root(x[<i>])

slow main() -> i32:
  values: [8]f32 := [4.0, -1.0, 9.0, 16.0, -4.0, 25.0, 0.0, 1.0]
  rooted: [8]f32 := [0.0; 8]
  roots(values, rooted, <8>)
  total := 0.0
  for i from 0 up to 8:
    total <- total + rooted[i]
  return i32(total)
```

A comb's body has any setup bindings, any local tines, at least one through
block, and its final sweep, in that order. Global tines are defined outside
the comb. Combs compile on SSE2, AVX2, AVX-512, NEON and WebAssembly. The
example uses `f32s`, and the development compiler also accepts `i32s` and
`u32s` results with
[the native integer operation subset](01_primitives_operations_and_targets.md#integer-racks).
A scratch, comb or run can call one.

## Tines

`tine #valid(values: f32s) means values >= <0.0>` defines a predicate you can
reuse. `#valid(values)` gives one Boolean per lane. A global tine only sees
its own parameters, and it doesn't store a mask. Every parameter has a type. A
uniform one has angle brackets, and so does the argument you pass it:

<!-- kambr-check: verify x86-sse2 x86-avx2 x86-avx512 aarch64-neon wasm-simd128 -->
```kambr
tine #at_least(x: f32s, <limit: f32>) means x >= <limit>
tine #valid(x: f32s) means #at_least(x, <0.0>)

comb clipped_root(values: f32s) -> f32s:
  through #valid(values) into rooted:
    sqrt(values)
  sweep:
    | #valid(values) => rooted
    | #valid(values) gaps => <0.0>
```

A global tine can use other global tines, including ones further down the
file, but not itself. The arguments can be arithmetic and fields. They can't
call ordinary functions.

You can also define a tine inside a comb, such as
`tine #valid means values >= <0.0>`. It can use the comb's inputs and setup
bindings directly, so you write `#valid` with no arguments. It can only refer
to local tines above it. You can join comparisons and tines with `not`, `and`
and `or`.

`#valid(values) gaps` selects all the lanes outside the tine. Put parentheses
around a longer mask, as in `(#positive or #negative) gaps`. You might expect
the gaps of `x >= <0.0>` to be `x < <0.0>`, but `gaps` flips the mask and not
the comparison. NaN fails both comparisons, so it's in the gaps.

## Through blocks

`through #valid(values) into rooted:` works out the roots in the selected
lanes and calls the result `rooted`. Without an `else`, the other lanes have
no value, and you can only read `rooted` under a mask that stays inside the
original one. Reading it under `#valid(values) gaps` is a compile error. So is
using a shuffle to move one of its undefined lanes into a selected one.

You can go through a local tine, a global one, or a longer mask in
parentheses, such as `through (#valid and #large gaps)`. With a fallback such
as `else <0.0>`, every lane has a value and you can use the result anywhere.

The body can have `let` and fused bindings, and ends with an expression for
the result. It can't assign, loop, use `%`, reduce or scan across lanes, or
call anything except built-in operations.

Names bound inside the body stay there. The name after `into` belongs to the
comb around it.

Nothing happens in an inactive lane. It can't fail on a bad operand, raise a
floating-point exception or touch memory. `kambrc --interpret` skips it.

Vector instructions work on every lane at once. So before any operation that
could raise an exception, the compiler swaps the inactive lanes' operands for
harmless values, then selects the results:

| Operation | Benign operands in inactive lanes |
| --- | --- |
| `sqrt` | `1.0` |
| `+`, `-`, `min`, `max`, comparisons | `0.0` |
| `*` | `1.0` |
| `/` | `0.0` divided by `1.0` |
| `fma` | `0.0` |

The native IR records each swap, and the IR verifier rejects a masked
operation that could raise an exception if any operand wasn't swapped.
WebAssembly doesn't have floating-point exceptions, so `wasm-simd128` skips
this and the final select throws the inactive results away. Memory accesses
are masked on every target.

## Sweeps

<!-- kambr-check: run 3212 -->
```kambr
tine #high(scores: f32s) means scores >= <90.0>
tine #pass(scores: f32s) means scores >= <50.0>

comb grade(scores: f32s) -> f32s:
  through #high(scores) into top:
    <3.0>
  through #pass(scores) into middle:
    <2.0>

  sweep:
    | #high(scores) => top
    | #pass(scores) => middle
    | (#high(scores) or #pass(scores)) gaps => <1.0>

run grades(x: []f32, out: mut []f32):
  out[<0>] <- grade(x[<0>])

slow main() -> i32:
  scores: [4]f32 := [95.0, 60.0, 10.0, 50.0]
  result: [4]f32 := [0.0; 4]
  grades(scores, result)
  return i32(result[0] * 1000.0 + result[1] * 100.0 + result[2] * 10.0 + result[3])
```

Somebody who scored 95 has passed, and they've also got a high score, so both
tines are true. The sweep goes down its arms in order and each lane takes the
first one that fits, which is why they get a 3 and not a 2. The last arm is
for everybody who's left. If the compiler can prove that nobody is, you don't
need one. It's an error to leave a lane out, and it's an error to write an arm
that no lane could ever reach.

The compiler doesn't know anything about the numbers when it does that. It can
see that `#a` and `#a gaps` cover everything between them. It can't see it for
`x >= <0.0>` and `x < <0.0>`, and it's right not to, because a NaN isn't in
either of them. When an arm reads a partial result, only the lanes that got
past the arms above it count.

None of this turns into branches. It's all vector selects, and whatever they
leave behind in the inactive lanes, your code can't read it.

## Intermediate and final fallbacks

There are two places to put a fallback, and they do different jobs. The `else`
on a `through` block fills in the lanes that the block skipped, and that rack
may not be the end of the calculation. The `_` arm of a sweep is what you get
back for a lane that none of the other arms wanted. This one has both:

<!-- kambr-check: run 7 -->
```kambr
comb safe_root(values: f32s) -> f32s:
  tine #valid means values >= <0.0>
  through #valid else <0.0> into rooted:
    sqrt(values)
  sweep:
    | #valid => rooted
    | _      => <-1.0>

run roots(x: []f32, out: mut []f32):
  out[<0>] <- safe_root(x[<0>])

slow main() -> i32:
  values: [4]f32 := [16.0, -4.0, 9.0, 1.0]
  result: [4]f32 := [0.0; 4]
  roots(values, result)
  return i32(result[0] + result[1] + result[2] + result[3])
```

| Stage | Lane 0 | Lane 1 | Lane 2 | Lane 3 |
| --- | ---: | ---: | ---: | ---: |
| Input | 16 | −4 | 9 | 1 |
| `#valid` | true | false | true | true |
| `rooted` | 4 | 0 | 3 | 1 |
| Result | 4 | −1 | 3 | 1 |

You can't take the square root of -4, so lane 1 sits out and `rooted` has a
zero there. Nobody ever sees that zero. The sweep only reads `rooted` where
`#valid` is true, and lane 1 gets its -1 from the last arm. You could change
the `else` to `<999.0>` and the answer would still be 7. It would be different
if the last arm read `rooted`.

Because nothing here has a side effect, the compiler can work on the tines,
the `through` block and the sweep all together. In this example both selects
use the same mask, so it merges them into one. A sweep never moves a value
from one lane to another.