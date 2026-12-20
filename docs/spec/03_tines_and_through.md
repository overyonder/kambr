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
example uses `f32s`, and the development compiler also accepts `i32s` and `u32s`
results with [the native integer operation subset](01_primitives_operations_and_targets.md#integer-racks).
A scratch, comb or run can call one.

## Tines

`tine #valid(values: f32s) means values >= <0.0>` creates a named, reusable predicate with an explicit value. The operation of `#valid(values)` on an input results in a lane-wise Boolean computation. Global tines have no external values and no associated runtime mask. All arguments have types, including the uniform parameters enclosed in angle brackets and their arguments.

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

Global tines can reference other global tines (including later ones in the same file), but not recursively. Argument expressions may only contain pure field and arithmetic expressions, and not ordinary function calls.

A comb may also contain local tines, e.g. `tine #valid means values >= <0.0>` which refer directly to the inputs or setup bindings of that comb, and is invoked without arguments as `#valid`. Local tines may only reference earlier local tines. A predicate is a combination of comparisons and tines joined by not, and, and or.

`#valid(values) gaps` computes the complement of the tine, all the lanes without the tine. Parenthesis reverses the order of the mask, e.g. `(#positive or #negative) gaps`. This may seem counterintuitive as you could interpret the gaps of `x >= <0.0>` to mean `x < <0.0>`. However, the gaps function reverses the Boolean mask, not the comparison, so a NaN that does not satisfy either comparison will still be a member of the gaps.

## Through blocks

`through #valid(values) into rooted:` evaluates the roots in the selected lanes and stores them in rooted. Otherwise, the lanes are not defined. The compiler allows reading them later if and only if the mask implies the original mask. Reading rooted through `#valid(values) gaps` (moving the undefined lanes into the selected lane with a shuffle) is a compile error.

The header can be a local tine, a global application or a parenthesized compound predicate: `through (#valid and #large gaps)`. If you provide a fallback such as `else <0.0>`, then you define the inactive lanes for any subsequent use, where the binding will be treated as a full rack for any mask.

The body is any combination of lets and fused bindings, followed by an expression for the result. It may not use assignments, loops, non-intrinsic function calls, lane reduction, scan or %.

The bindings declared in the body are local to it. The identifier after into is part of the enclosing comb.

Inactive lanes do not execute. They can neither produce a fault due to an invalid operand nor raise an fp exception nor have any other effect through their through body. They are simply skipped by `kambrc --interpret`.

For vector backends, all the lanes are evaluated; thus, the operands of inactive lanes are replaced by benign values just before each operation that could possibly raise an exception, and then the results are selected:

| Operation | Benign operands in inactive lanes |
| --- | --- |
| `sqrt` | `1.0` |
| `+`, `-`, `min`, `max`, comparisons | `0.0` |
| `*` | `1.0` |
| `/` | `0.0` divided by `1.0` |
| `fma` | `0.0` |

Each replacement is recorded in the native IR, and the IR verifier forbids use of an exception-capable operation under a mask where not all operands have been replaced. WebAssembly has no fp exception state, so on `wasm-simd128` the compiler never replaces any operand and the final selection simply discards the value of inactive lanes. Memory accesses are masked on all targets.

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

The sweep lists arms in priority order and returns the first one with a tine match for each lane, thus 95 (match in both tines) gives score 3. A trailing `_` arm is optional if all lanes are covered by the preceding ones (can be proven); otherwise it requires `_` or a complementary mask of `gaps`. Unreachable arms are rejected.

The coverage check derives from the logic of tine matches and can thus handle `#a or #a gaps`, but doesn't consider disjoint numeric inequalities (`x >= <0.0>` and `x < <0.0>` results in NaNs being unhandled); it also checks the following read under the effective mask of its arm after the priority arms.

Backends realize the sweep by using vector selection. The temporary results are inaccessible from the checked source and cannot be used as fallback on inactive lanes.

## Intermediate and final fallbacks

The optional `else` part of a through block fills inactive lanes in its intermediate rack. The `_` part of the sweep is optional and provides a final result for each lane not selected by the earlier arms, so they have different scopes even if both are zero.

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

In this case the sweep reads `rooted` only where `#valid` is true, so the intermediate zero in lane 1 is ignored and the result would be the same with a fallback of `<999.0>` in the same place. The compiler combines the multiple selections on the same mask into one selection. If the sweep's `_` arm read `rooted` instead, the fallback lanes would contribute to the final result.

Tines, through blocks and sweeps are pure computations that are evaluated in place and the compiler combines their data flow for optimisations. The sweep is a local selection of a value for each lane and does not scatter, compact or reorder lanes.
