# The Kambr playground

A playground that teaches Kambr to someone who has never seen SIMD code, consisting of tiny programs to edit and execute in the browser. The lessons are designed such that every lesson teaches exactly one thing that is visible in the result, the lane trace, the generated code or a compiler message. This page is the source of all lessons, and is run through a documentation checker which compiles all of the programs and checks whether they produce the intended result. This way, when the language changes in a way that breaks a lesson, the compiler's tests will fail.

## Tabs and targets

The editor has four output tabs:

| Tab | Shows |
| --- | --- |
| Result | what `main` returned, or the trap that stopped it, with its line |
| Lanes | each computed rack as a row with one decimal value per lane, and each mask as a row of filled and empty cells |
| Code | the selected target's output: C with WebAssembly intrinsics, native kernel assembly, or native mixed C with opaque kernel assembly |
| Messages | the compiler's errors, each also underlined in the editor at its line and column |

The target menu offers WebAssembly, SSE2, AVX2, AVX-512 and NEON.
Whole programs start on WebAssembly, except for lesson 13, which
uses SSE2 to show how Kambr schedules a loop. Results and lane traces
come from the interpreter at the selected width. Code shows the
compiler's output. For a mixed x86 loop you can compare the two
instruction orders and inspect the full C unit.

## The browser compiler

`kambrc` is written in OCaml, and `js_of_ocaml` compiles its front end,
interpreter and emitters for the browser, so the playground runs the same code
as `kambrc --interpret`, `kambrc --emit-c` and `kambrc --emit-asm`. Compilation
and execution happen in a worker, so a program that runs for more than three
seconds is stopped without freezing the editor. Object verification needs clang and a disassembler, so it stays on the
command line.

## 1. A program

A Kambr file is a list of definitions. `slow main() -> i32:` defines the
program's entry point, a function with no parameters that returns a 32-bit
integer. A line ending in a colon opens the indented body below it, `let`
binds a name to a value, and `~~` starts a comment.

<!-- kambr-check: run 42 -->
<!-- playground-starter -->
```kambr
~~ The program's result is what main returns.
slow main() -> i32:
  let answer = 6 * 7
  return answer
```

Result: `main returned 42`. Change `6 * 7` to `9 * 9` and run, and Result
changes to `main returned 81`.

## 2. Changing values

One let binding is permanent. A changing name is a place, created by `:=` and altered by `<-`. `for i from 0 up to 10:` loops over numbers 0..9, and % is modulo.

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

Result: `main returned 20`, the sum of 0, 2, 4, 6 and 8. If you change `total := 0` to `let total = 0` and execute, you will see Messages saying `this location can't be assigned` at `<-` because an immutable binding can't be changed.

## 3. A rack

On WebAssembly an `f32s` rack holds four floats in one `v128`. The run
reads from `x: []f32` and writes to `out: mut []f32`. The expression
`x[<0>]` reads four floats starting at position 0. Multiplying by
`<2.0>` doubles every lane. `out[<0>] <- ...` writes all four results.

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

Result: `main returned 20`. Now change it to `<3.0>` and run again; Result changes to `main returned 30`. In Lanes you see the load operation sets a whole row of 4 cells to `1 2 3 4` and then the multiply operation converts the entire row to `3 6 9 12` in one fell swoop; in Code you see it as one `wasm_f32x4_mul`.

## 4. Marking uniforms

Scratch is a function of racks. `<factor: f32>` declares a uniform, shared by all the lanes; `<factor>` uses it. The brackets occur in both places to show where the transition from scalar to rack happens.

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

Result: `main returned 40`. Slow code writes factor naked where it is just a number, `<factor>` at the call site where it enters vector code. Lose the brackets in factor in the scratch and run:

<!-- kambr-check: reject "'factor' is a uniform scalar: write <factor> where it meets a rack" -->
```kambr
scratch scale(values: f32s, <factor: f32>) -> f32s:
  values * factor
```

The message tells you what to write, and tells you that you're doing it on factor. Broadcasting a scalar costs an instruction, which Kambr never does in the dark.

## 5. Loops and reductions

In a run, `for <i: i32> from <0> up to <n> by <4>:` counts in steps of four,
with a uniform index. `sums := <0.0>` is a location holding a rack of four
running sums, `sum(sums)` adds a rack's lanes into one scalar, and
`let <whole: f32> = ...` binds that scalar as a uniform.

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

Result: `main returned 78`, the sum of 1 to 12. Change the count passed to
`total` from `<12>` to `<8>` and run, and Result becomes `main returned 36`.
Lanes shows `sums` holding `6 8 10 12`, one running sum in each lane, and
`sum` folds them from lane 0 upwards into 36: vector code adds in columns, then
reduces once at the end.

## 6. Fused stages

`| step <| velocities * <dt>` is one stage of a fused computation, read from
right to left: the expression flows into `step`. Consecutive stages form one
region of pure arithmetic, and their identifiers are for the reader, so the
compiler sees `positions + velocities * <dt>`.

<!-- kambr-check: verify x86-avx2 aarch64-neon wasm-simd128 -->
<!-- playground-starter -->
```kambr
scratch advance(positions: f32s, velocities: f32s, <dt: f32>) -> f32s:
  | step  <| velocities * <dt>
  | moved <| positions + step
  moved
```

This lesson has no `main`. Select `x86-avx2`, run the compiler and open Code
to find the two instructions that implement the scratch:

```text
advance:
    vbroadcastss ymm2, xmm2
    vfmadd231ps ymm0, ymm1, ymm2
    ret
```

The multiply and the add became one fused multiply-add on eight lanes, after
a broadcast of `<dt>`. On `wasm-simd128`, which has no fused multiply-add, the
tab shows a splat, a multiply and an add.

## 7. Choosing by lane

A comparison of racks gives a mask, one true or false for each lane, and
`if v > w then v - w else w - v` with a mask condition chooses lane by lane.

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

Result: `main returned 4703`, the four distances 4, 7, 0 and 3 as digits.
Change the first value of `a` from `1.0` to `6.0` and run, and Result becomes
`main returned 1703`. In Lanes, the first mask value changes and the select
takes the other subtraction for that lane. Both subtractions still run on all
four lanes, because there's only one instruction stream.

## 8. Tines and sweeps

Taking the square root of a negative value is NaN.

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

The last line traps. The square root of −4 is NaN, so **Lanes**
shows `4 NaN 3 1` and the sum won't fit in an `i32`.

The editor starts with a fix. The tine `#valid(values)` selects the
nonnegative inputs. The `through` block defines `rooted` only in those
lanes. The sweep takes the roots there and fills the gaps with zero.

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

Result: `main returned 8`, and the NaN has now left Lanes: `4 0 3 1`.

Set the value of the gaps arm to `<-1.0>` and run. Result is now `main returned 7`, output lanes `4 -1 3 1`. Note there is no intermediate zero to modify because rooted has a value only when the predicate `#valid(values)` holds.

Remove the gaps arm and run. The compiler reports
`Sweep does not provably cover every lane`. Restore the arm and change
its value to `rooted`. The compiler rejects that too, because the
negative input has no defined root. Insert `else <999.0>` before
`into rooted` in the through header. With `rooted` still in both arms,
the sum is now 1007. Reset the lesson to restore the original program.

## 9. Columns

One particle is represented in a pack, and many are in a stack, where all particles of one field are in one column, and the number of records in the column is also counted. In a run the whole position column is represented as `particles.position`, which the compiler iterates rack-wise, plus a final partial rack. The age column of bytes is one byte per record, which is then widened to unsigned 32-bit lanes, which is then converted to floats to do the computation with `to_f32`.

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

Result: `main returned 1570`. Calling advance moves the stack in and returns it with the position replaced, so the program has to put it back into particles. Change `let n = 6` to `let n = 5` and run. Now the second rack in Lanes has only one live lane and three empty ones, because only the existing record is loaded and stored at the tail.

Now only keep the young particles. Add `tine #young means age < <2.0>` after the `let` in `advance` and change its last line to `compact particles with { position: ... } where #young`, keeping the same expression for position. Now with `n = 6` we get `main returned 860`. Only four particles have survived, which are now in front of all columns, and `count(particles)` is 4.

The lesson was started on WebAssembly, where 4 records fit into one rack as on SSE2 and NEON. Choose AVX2 with 8, or AVX-512 with 16, and both counts fit into one partial rack.

## 10. A whole program

Slow code holds a program's records, state and control flow. A `record`
groups fields, `state games: i32 := 0` keeps a value for the life of the
program, and a `mut` parameter lets the function write to it. Inside a run,
`slow { ... }` enters scalar mode, the performance boundary corresponding to
Rust's `unsafe { ... }` safety boundary, and at `}` the run resumes vector
mode.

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

Result: `main returned 922`: the best score 9, two rounds and two games. Add
`play(score, first)` after the two existing calls and run. Result becomes
`main returned 933`, because the record and module state survive each call.

Now remove `slow {` and its closing brace, leaving `games <- games + 1` in
the run. Run it and read the error: vector code can't access module state.
Restore the block and run again, then find the scalar helper call in Code,
between the vector reduction before it and the broadcast store after it.

A block can return a scalar to a marked uniform binding, but it can't capture
a rack: move
the `maximum` into it as `let top = maximum(x[<0>])`, run, and read the error.
Then restore the reduction outside the block. A reduction or extraction is the
explicit boundary from a rack to a scalar.

Slow code can't hold a rack at all, so this separate example is rejected:

<!-- kambr-check: reject "slow code can't take f32s values" -->
```kambr
slow total(values: f32s) -> f32:
  return 0.0

slow main() -> i32:
  return 0
```

## 11. Proved or refused

The target menu selects a profile, and each profile has different rules for compiled programs. Physical profiles keep each rack in one register without calls or spills, and WebAssembly keeps each rack as a single `v128` and only executes the virtual instructions listed by the profile. Note that Kambr doesn't yet have a vector sine:

<!-- kambr-check: reject "call to 'sin' is not supported by native scratch lowering" -->
<!-- playground-starter -->
```kambr
scratch wave(values: f32s) -> f32s:
  sin(values)
```

Run this and see the message about unsupported operations, then edit and replace `sin(values)` with `abs(values)` and run. Now it compiles and Code shows the vector instruction. A C compiler with a sine of every lane might just call scalar sinf once for each lane and continue, more slowly, but Kambr stops and tells you what it can't compile.

## 12. Bits

Racks hold integers too. A `u8s` rack holds sixteen bytes, and here each byte
is one row of an 8 by 8 board, with its bits as the row's cells.
`shift_bits_left` and `shift_bits_right` move every row's bits one cell east
or west at once, and `repeat` runs its body a fixed number of times.

<!-- kambr-check: run 15 -->
<!-- playground-starter -->
```kambr
~~ One step of a flood fill on an 8 by 8 board, a row to each byte lane:
~~ every reached cell spreads to its east and west neighbours that are open.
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

Result: `main returned 15`. The fill starts at bit 3 of the first row, and bit
4 is a wall, so it spreads west to bits 0 to 3. Change the first byte in
`open` from `239` to `255` and run, and Result becomes `main returned 255`
because the fill reaches the whole row. Lanes shows sixteen decimal byte
values, one per lane, and each shift updates all sixteen at once.

## 13. Scalar and vector instructions

Each trip through this loop reads four words. The rack calculation
updates four lanes together. Inside `slow`, a scalar calculation uses
the second word to update a separate total. Neither calculation
needs the other's result, so the CPU can work on both at once.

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

With `x86-sse2` selected, open **Code**. Switch between **Source
order** and **Interleaved**. The highlights show which instructions
changed position. In source order, `paddd` and `pxor` finish the rack
update before the scalar add. Interleaving puts the scalar rotate
(`rol`) between them. Both orders return 186.

Change the rotation from 3 to 2 and run again. The result falls to 66,
but the rows under **Lanes** stay the same. A `slow` block can read
the input directly. It can't read individual lanes from `v`.

## Reading Kambr

Kambr takes much of its look from functional languages such as OCaml, Haskell,
Elm and Erlang, and its layout from Python.

### Layout

A line ending in `:` opens the lines indented below it, as in Python, for
function and control-flow bodies, and tabs aren't allowed. Braces enclose pack
and record fields, stack constructors and `slow { ... }` blocks. In a slow
block, multiline statements are indented and inline statements use
semicolons, and the last expression is the block's value unless a semicolon
discards it.

### Types after identifiers

`values: f32s` reads "values, of type `f32s`", in the order of Python's type
hints, TypeScript, Rust and the ML family, where C writes `float values`. The
result type follows `->`, as in `slow main() -> i32:`, and the plural spelling
is a rack: `f32` is one float and `f32s` a register of them.

### Bindings and locations

`let` binds a name to a value once, as in OCaml and Haskell, or `const` in
JavaScript. A location is created with `:=` and changed with `<-`, which come
from Pascal, ALGOL and OCaml. Keeping both apart from `=` means `=` is always
a comparison, so `if i % 2 = 0:` tests equality where C would write `==`.

### Conditional expressions

`if v > w then v - w else w - v` is an expression with a value, like C's
`v > w ? v - w : w - v` or OCaml's and Haskell's `if ... then ... else`. A
statement `if` with a colon and a body is the ordinary kind.

### The marks

| Mark | Read it as | Familiar from |
| --- | --- | --- |
| `<x>`, `<x: f32>` | "the uniform `x`", the same in every lane | Kambr's own: angle brackets around a scalar |
| `#valid` | "the tine `valid`", a mask of lanes | Kambr's own: the `#` is drawn like a mask with open lanes |
| `\| moved <\| e` | "`e` flows into `moved`" | `<\|` is backward application in Elm and F#, the mirror of `\|>` |
| `\| #valid => rooted` | "where `#valid`, take `rooted`" | the cases of OCaml's and Haskell's `match` and `case`, and the arms of Rust's `match` |
| `_` | "every other lane" | the wildcard pattern of OCaml, Haskell, Rust and Erlang |
| `~~` | "a comment to the end of the line" | Kambr's own, like `//` in C. `(* ... *)` is a block comment, as in OCaml and Pascal |

### Brackets

`[4]f32` is an array of four floats, written before the element type as in
Go, and `[]f32` is a view of any number of them. `[1.0, 2.0]` is an array
literal, and `[0.0; 4]` is four copies of `0.0`, as in Rust. `x[<i>]` with a
uniform index loads a rack of consecutive elements, and `x[i]` in slow code
reads one.

## Ligatures

If you're using a programming font with ligatures, like the one on this site (JetBrains Mono), Fira Code or Cascadia Code, these operators `->`, `<-`, `=>`, `<|` and `~~` will be drawn as such, but the raw characters are still stored in the file.

The negative uniform literal begins with the same two characters as assignment, so all of these fonts will draw `<-1.0>` as an arrow followed by `1.0>`. The playground knows that `<-1.0>` is a uniform and turns off the ligatures inside of them, so the literal is left raw, but `total <- total` will get the arrow. If you're in an editor that doesn't have that rule, `< -1.0>` (with a space) is equivalent and will be drawn normally. If you flip the Ligatures switch next to the target menu you can see the raw characters, for pasting code into an editor that handles it differently.
