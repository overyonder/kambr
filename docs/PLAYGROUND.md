# The Kambr playground

[Run and edit the examples in your browser](https://kambr.over-yonder.tech/docs/playground/). Choose a target to see how Kambr compiles the same code for WebAssembly, x86 or Arm.

## Tabs and targets

| Tab | Shows |
| --- | --- |
| Result | the value `main` returns, or the line where the program stopped |
| Lanes | each computed rack as a row with one decimal value per lane, and each mask as a row of filled and empty cells |
| Code | the assembly or C that Kambr emits for the selected target |
| Messages | compiler errors and their locations |

## The browser compiler

The browser runs the interpreter. To check the machine code in a native object, run [`kambrc --verify-native`](KAMBRC.md) locally with a disassembler.

## 1. A program

Change `6 * 7` to `9 * 9` and press **Run**. The result changes from `42` to `81`.

<!-- kambr-check: run 42 -->
<!-- playground-starter -->
```kambr
slow main() -> i32:
  let answer = 6 * 7
  return answer
```

Kambr starts at `main`. The `slow` keyword marks scalar code. Here `let` gives the calculation a name and `return` sends its value back as a 32-bit integer.

## 2. Changing values

Use `:=` to create a variable and `<-` to change its value. The loop adds the even numbers from 0 through 9 for a total of 20.

<!-- kambr-check: run 20 -->
<!-- playground-starter -->
```kambr
slow main() -> i32:
  total := 0
  for i from 0 up to 10:
    if i % 2 = 0:
      total <- total + i
  return total
```

Replace `total := 0` with `let total = 0`. Run the program and open **Messages**. Kambr rejects the assignment because `let` fixes the value.

## 3. A rack

A rack holds several values in one vector register. On WebAssembly, `x[<0>]` loads four floats and one SIMD multiply doubles all four.

<!-- kambr-check: run 20 -->
<!-- playground-starter -->
```kambr
run twice(x: []f32, out: mut []f32):
  out[<0>] <- x[<0>] * <2.0>

slow main() -> i32:
  values: [4]f32 := [1.0, 2.0, 3.0, 4.0]
  doubled: [4]f32 := [0.0; 4]
  twice(values, doubled)
  return i32(doubled[0] + doubled[1] + doubled[2] + doubled[3])
```

Change `<2.0>` to `<3.0>` and run. **Lanes** shows `3 6 9 12`. **Code** shows a single `wasm_f32x4_mul` for that row.

## 4. Marking uniforms

Use angle brackets to share a scalar across every lane. In `scale`, `<factor: f32>` declares a uniform and `<factor>` marks where the multiplication uses it.

<!-- kambr-check: run 40 -->
<!-- playground-starter -->
```kambr
scratch scale(values: f32s, <factor: f32>) -> f32s:
  values * <factor>

run scale_all(x: []f32, out: mut []f32, <factor: f32>):
  out[<0>] <- scale(x[<0>], <factor>)

slow main() -> i32:
  values: [4]f32 := [1.0, 2.0, 3.0, 4.0]
  scaled: [4]f32 := [0.0; 4]
  let factor = 10.0
  scale_all(values, scaled, <factor>)
  return i32(scaled[3])
```

Remove the brackets from `<factor>` in the multiplication and run. Kambr points to the missing broadcast in **Messages**.

<!-- kambr-check: reject "'factor' is a uniform scalar: write <factor> where it meets a rack" -->
```kambr
scratch scale(values: f32s, <factor: f32>) -> f32s:
  values * factor
```

## 5. Loops and reductions

Keep a running sum in each lane, then call `sum` to add the lanes together. The loop advances by four elements on each iteration.

<!-- kambr-check: run 78 -->
<!-- playground-starter -->
```kambr
run total(x: []f32, out: mut []f32, <n: i32>):
  sums := <0.0>
  for <i: i32> from <0> up to <n> by <4>:
    sums <- sums + x[<i>]
  let <whole: f32> = sum(sums)
  out[<0>] <- <whole>

slow main() -> i32:
  values: [12]f32 := [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0, 10.0, 11.0, 12.0]
  result: [4]f32 := [0.0; 4]
  total(values, result, <12>)
  return i32(result[0])
```

Change `<12>` to `<8>` and run. Look for `6 8 10 12` in **Lanes**. The reduction adds those four totals to get `36`.

## 6. Fused stages

Name intermediate results with `| name <| expression` so Kambr can optimise the stages together. Here `step` multiplies velocity by time and `moved` adds the result to position.

<!-- kambr-check: verify x86-avx2 aarch64-neon wasm-simd128 -->
<!-- playground-starter -->
```kambr
scratch advance(positions: f32s, velocities: f32s, <dt: f32>) -> f32s:
  | step  <| velocities * <dt>
  | moved <| positions + step
  moved
```

Select `x86-avx2`, press **Run** and open **Code**. Look for `vfmadd231ps`, which combines the multiply and add. Switch to `wasm-simd128` to see separate instructions.

## 7. Choosing by lane

A vector comparison produces a mask. Both subtractions run across the rack, then the mask selects the result for each lane.

<!-- kambr-check: run 4703 -->
<!-- playground-starter -->
```kambr
scratch distance(v: f32s, w: f32s) -> f32s:
  if v > w then v - w else w - v

run distances(a: []f32, b: []f32, out: mut []f32):
  out[<0>] <- distance(a[<0>], b[<0>])

slow main() -> i32:
  a: [4]f32 := [1.0, 9.0, 4.0, 4.0]
  b: [4]f32 := [5.0, 2.0, 4.0, 1.0]
  result: [4]f32 := [0.0; 4]
  distances(a, b, result)
  return i32(result[0] * 1000.0 + result[1] * 100.0 + result[2] * 10.0 + result[3])
```

Change the first element of `a` from `1.0` to `6.0` and run. In **Lanes**, the first comparison flips. The program packs the four distances into digits, so `4703` becomes `1703`.

## 8. Tines and sweeps

Taking the square root of a negative number gives `NaN`. The conversion to `i32` then fails.

<!-- kambr-check: trap "does not fit i32" -->
```kambr
scratch roots(values: f32s) -> f32s:
  sqrt(values)

run all_roots(x: []f32, out: mut []f32):
  out[<0>] <- roots(x[<0>])

slow main() -> i32:
  values: [4]f32 := [16.0, -4.0, 9.0, 1.0]
  rooted: [4]f32 := [0.0; 4]
  all_roots(values, rooted)
  return i32(rooted[0] + rooted[1] + rooted[2] + rooted[3])
```

In the editor, the tine `#valid` selects nonnegative inputs. `through` defines `rooted` in those lanes and `sweep` fills the gaps with zero.

<!-- kambr-check: run 8 -->
<!-- playground-starter -->
```kambr
tine #valid(values: f32s) means values >= <0.0>

comb safe_root(values: f32s) -> f32s:
  through #valid(values) into rooted:
    sqrt(values)

  sweep:
    | #valid(values) => rooted
    | #valid(values) gaps => <0.0>

run all_roots(x: []f32, out: mut []f32):
  out[<0>] <- safe_root(x[<0>])

slow main() -> i32:
  values: [4]f32 := [16.0, -4.0, 9.0, 1.0]
  rooted: [4]f32 := [0.0; 4]
  all_roots(values, rooted)
  return i32(rooted[0] + rooted[1] + rooted[2] + rooted[3])
```

Open **Lanes** to see `4 0 3 1`. Change the `gaps` result to `<-1.0>` and run. The total drops from `8` to `7`.

Delete the `gaps` arm and run again. Kambr rejects a sweep that leaves lanes uncovered. Restore the arm and try `rooted` instead of zero. Kambr rejects that too because `rooted` has no value in those lanes.

## 9. Columns

A `pack` defines a record. A `stack` stores each field in a separate column. A `run` processes a column one rack at a time and handles a partial rack at the end.

<!-- kambr-check: run 1570 -->
<!-- playground-starter -->
```kambr
pack Particles {
  f32: position, velocity;
  u8: age;
}

run advance(particles: stack Particles, <dt: f32>) -> stack Particles:
  let age = to_f32(widen(particles.age))
  particles with { position: particles.position + particles.velocity * <dt> / (age + <1.0>) }

slow main() -> i32:
  positions: [6]f32 := [0.0, 10.0, 20.0, 30.0, 40.0, 50.0]
  velocities: [6]f32 := [4.0, 4.0, 4.0, 4.0, 4.0, 4.0]
  ages: [6]u8 := [0, 1, 3, 0, 1, 3]
  let n = 6
  particles := stack Particles { position: slice(positions, 0, n), velocity: slice(velocities, 0, n), age: slice(ages, 0, n) }
  particles <- advance(particles, <0.5>)
  total := 0.0
  for i from 0 up to i32(count(particles)):
    total <- total + particles.position[i]
  return i32(total * 10.0)
```

Change `let n = 6` to `let n = 5` and run on WebAssembly. In **Lanes**, only one lane of the second rack holds a particle. Switch to AVX2 and all five fit in one rack.

To keep only young particles, reset the program. Add `tine #young means age < <2.0>` after the `let` in `advance`. Change the last line to `compact particles with { position: ... } where #young`, keeping the position calculation. Four particles survive and the result drops from `1570` to `860`.

## 10. A whole program

Use `slow` for scalar control flow and shared state. A `mut` parameter lets `play` update the caller’s score. The module variable `games` keeps its value across calls.

<!-- kambr-check: run 922 -->
<!-- playground-starter -->
```kambr
record Score {
  f32: best;
  i32: rounds;
}

state games: i32 := 0

run highest(x: []f32, out: mut []f32):
  let <top: f32> = maximum(x[<0>])
  slow { games <- games + 1; }
  out[<0>] <- <top>

slow play(score: mut Score, values: []f32):
  top: [4]f32 := [0.0; 4]
  highest(values, top)
  if top[0] > score.best:
    score.best <- top[0]
  score.rounds <- score.rounds + 1

slow main() -> i32:
  score: Score := Score { best: 0.0, rounds: 0 }
  first: [4]f32 := [3.0, 8.0, 1.0, 5.0]
  second: [4]f32 := [9.0, 2.0, 4.0, 7.0]
  play(score, first)
  play(score, second)
  return i32(score.best) * 100 + score.rounds * 10 + games
```

Add a third call to `play(score, first)` before the return in `main`. The best score stays at 9 and both counts rise to 3, so the result changes from `922` to `933`.

Replace `slow { games <- games + 1; }` with `games <- games + 1`. Kambr rejects the update because vector code can’t access module state.

Scalar code can’t take a rack as an argument. Use a reduction such as `maximum` to pass a single value across the boundary.

<!-- kambr-check: reject "slow code can't take f32s values" -->
```kambr
slow total(values: f32s) -> f32:
  return 0.0

slow main() -> i32:
  return 0
```

## 11. When Kambr rejects an operation

Kambr fails the build when it can’t compile a vector operation to SIMD. Run this program and open **Messages**. The compiler rejects `sin` because the target lacks a vector implementation.

<!-- playground-target x86-avx2 -->
<!-- kambr-check: reject "call to 'sin' is not supported by native scratch lowering" -->
<!-- playground-starter -->
```kambr
scratch wave(values: f32s) -> f32s:
  sin(values)
```

Replace `sin(values)` with `abs(values)` and run again. Open **Code** to see the vector instruction.

## 12. Bits

Each byte holds one row of the board. Each bit represents a cell. The two shifts spread the fill east and west across every row, and `bit_and` keeps it out of walls.

<!-- kambr-check: run 15 -->
<!-- playground-starter -->
```kambr
scratch spread(reached: u8s, open: u8s) -> u8s:
  let east = shift_bits_left(reached, 1)
  let west = shift_bits_right(reached, 1)
  bit_and(bit_or(reached, bit_or(east, west)), open)

run flood(rows: []u8, walls: []u8, out: mut []u8):
  reached := rows[<0>]
  repeat <step: i32> from <0> up to <7>:
    reached <- spread(reached, walls[<0>])
  out[<0>] <- reached

slow main() -> i32:
  start: [16]u8 := [8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  open: [16]u8 := [239, 255, 255, 255, 255, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 0]
  filled: [16]u8 := [0; 16]
  flood(start, open, filled)
  return i32(filled[0])
```

The first row has a wall at bit 4, so the fill reaches only bits 0 through 3. Change the first byte of `open` from `239` to `255` and run. With the wall gone, the first row fills and the result changes from `15` to `255`.

## 13. Scalar and vector instructions

The vector update and the scalar rotation use the same input but neither needs the other’s result. Kambr can interleave their instructions to keep the CPU busy.

<!-- playground-target x86-sse2 -->
<!-- kambr-check: run 186 -->
<!-- playground-starter -->
```kambr
run mix(input: []u32, out: mut []u32, <n: i32>):
  v := out[<0>]
  for <i: i32> from <0> up to <n> by <4>:
    let x = input[unchecked <i>]
    v <- bit_xor(v + x, x)
    slow {
      let a = wrap_add(out[unchecked 4], input[unchecked i + 1])
      out[unchecked 4] <- rotate_bits_left(a, 3)
    }
  out[<0>] <- v

slow main() -> i32:
  data: [8]u32 := [1, 2, 3, 4, 5, 6, 7, 8]
  out: [5]u32 := [1, 2, 3, 4, 0]
  mix(data, out, <8>)
  return i32(out[1] + out[4])
```

With `x86-sse2` selected, open **Code** and switch between **Source order** and **Interleaved**. Watch the scalar `rol` move between `paddd` and `pxor`. Both schedules return `186`.

Change the rotation from `3` to `2` and run. The result drops to `66`. **Lanes** stays the same because only the scalar calculation changed.

## Reading Kambr

### Layout

A colon at the end of a line opens an indented block. Write `~~` for a line comment or wrap a block comment in `(*` and `*)`.

### Types after identifiers

Write the type after the name, as in `x: f32`. The arrow in `main() -> i32` gives the return type.

### Bindings and locations

Use `let` for a fixed value, `:=` to create a variable and `<-` to update it.

### Conditional expressions

`if test then a else b` selects a value. With a lane mask, Kambr evaluates both sides and selects a result for each lane.

### The marks

| Mark | Meaning |
| --- | --- |
| `<x>`, `<x: f32>` | All lanes share the uniform value `x`. |
| `#valid` | A tine names a mask of lanes. |
| `\| moved <\| e` | Bind the fused stage `e` to `moved`. |
| `\| #valid => rooted` | Use `rooted` in the lanes that match `#valid`. |
| `_` | Match every remaining lane. |

### Brackets

`[4]f32` holds four floats. `[]f32` gives a view of any number of floats. Write `[1.0, 2.0]` for an array literal or `[0.0; 4]` for four zeros. A uniform index in `x[<i>]` loads a rack of consecutive elements. In scalar code, `x[i]` reads one element.

## Ligatures

Some fonts join `<-` into an arrow even inside a negative uniform such as `<-1.0>`. Add a space as in `< -1.0>` or switch off ligatures to see the individual characters.
