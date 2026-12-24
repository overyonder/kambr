# Changelog

A Kambr version identifies one compiler, Tree-sitter grammar, documentation
set and website. Releases before 1.0 may still change the source language and
the binary boundaries between versions. A design in the documentation gets a
version only when the compiler implements it and the tests cover it.

## Unreleased

- Counted x86 loops can turn comparisons into words of bits. `bitmask` takes
  one or two masks, and racks of bytes and 16-bit integers compare with a
  uniform. [Filters](demo/filters) uses this to search a table's columns.
- AVX2 and AVX-512 loops no longer load a rack in an instruction of its own if
  the next one can read it from memory. Uniforms are broadcast before the loop,
  so that's only done once.

## 0.8.0

- Rake is now Kambr. Rename `.rk` files to `.kambr`, replace the `rake`
  declaration keyword with `comb` and call `kambrc` instead of `rakec`.
  Update build scripts from `RAKE_*` to `KAMBR_*` and `RAKEC` to `KAMBRC`.
  Editors now use `tree-sitter-kambr` and the `kambr` file type.
- When a counted x86 run over views has scalar and SIMD work that don't depend
  on each other, both go in the same loop. Pass `--schedule source` if you want
  to see the order they were in before they were merged.
- The 128-bit x86 profile can use SHA, SSSE3 and carryless multiplication
  for four-word operations. You turn them on with `--x86-features`.
- [Hæshr](demo/haeshr/README.md) compares both schedules on four checksums.
  [Levenshtein](demo/levenshtein/README.md) uses 16-bit racks on AVX2.

- A run now works on a whole stack. You write `run name(...) -> stack P` and
  end it with `s with { field: e }` or `compact s where p`. You can put
  `where p` on the first one as well, to mask it. We've taken out
  `for chunk in s using D up to <count>`, `yield`, `mut stack` and nested
  traversals, so you'll have to rewrite anything that used them. General runs
  over views are still there.
- If a run returns a stack, the stack moves into it and its columns are updated
  in place. You can't read it after that, and it won't compile if you try. Use
  `copy(s)` if you still need the old one. Slow code can read `count(s)` and
  `s.field`.
- A call traps if its stacks have different counts. It also traps if the
  result's columns overlap other memory, unless they line up element for
  element.
- Compaction compiles on every target, for 8-, 16- and 32-bit columns:
  `vcompressps` on AVX-512, `vpermps` on AVX2, `pshufd` on SSE2, `tbl` on NEON
  and `i8x16.swizzle` on WebAssembly.
- All the outputs of a rack come from one native kernel, so if two of them need
  the same value it's only worked out once.
- When you build a stack run, you get a report on standard error with its
  domain, its columns, how it selects and what it does with the tail. Turn it
  off with `--no-report`.
- A stack descriptor is now `struct kambr_stack_P_v2`. It has an
  `int64_t count` and then the column pointers. You can write to the result's
  descriptor, and that's where a compaction puts its count.
- `kambrc --print-capabilities` goes through every feature on every profile and
  tells you if it's compiled, compiled in part or unavailable, and why
  (`kambr-capabilities-v3`). If a profile can't do something, it won't compile
  it anywhere, whether that's in a kernel, a run or slow code. `fma` on SSE2
  and WebAssembly is one of those.
- `wasm-simd128-relaxed` now applies to the expressions in a run too, and whole
  programs with compaction or slow blocks pass its object verification.
- The arena for native slow frames is allocated once for each thread. It used
  to happen on every outermost call.
- The interpreter can work out an integer literal next to a `u32` uniform, like
  the result of `bitmask`.

## 0.7.0

### Language

- `crunch` is now called `scratch`, so you'll have to change your code. A
  `pack` is one record, and `stack PackType { field: column }` makes a stack
  of them out of columns you've already got.
- You can write a tine outside a comb and use it from several of them. You
  give it a type for each rack and uniform it takes.
- `gaps` gives you every lane that a tine or a longer mask left out.
- You don't have to write an `else` on a `through` block any more. If you
  leave it out, the lanes it skipped have no value, and you'll get an error if
  you try to read one.
- A sweep can do without `_` when the other arms cover every lane.
- `<true>` and `<false>` are Boolean uniforms.
- In a mask, an integer literal can be anything its type can hold, so with
  `u32s` you can go up to 4294967295. Literals in a call are checked against
  the parameter.
- You can use a uniform on either side of an integer `min`, `max` or bitwise
  operation.

### Integer racks

- `i32s` and `u32s` now have wrapping arithmetic, bitwise operations,
  `bit_andnot`, signed and unsigned comparisons, `min` and `max` on SSE2,
  AVX2, AVX-512F and NEON. `i32s` also has `abs` and negation.
- Shifts take a literal from 0 to 31, or a runtime `u32` that wraps at 32.
- Shuffles, `extract` and `insert` with literal indices work on the four
  physical profiles, but not in native streams yet.
- `sum`, `product`, `minimum`, `maximum` and their `scan_` forms accept `i32s`
  and `u32s` on every CPU profile.
- `bitcast` between `f32s`, `i32s` and `u32s` keeps every bit.

### Float racks

- `abs`, `floor`, `ceil`, `trunc`, `nearest`, `min` and `max` work on SSE2,
  AVX2, AVX-512F and NEON. `min` and `max` keep NaNs and signed zeros.
- Shuffles, `extract` and `insert` with literal indices work on the four
  physical profiles.
- Comparison masks have `all`, `any` and `bitmask` on the four physical
  profiles.
- NEON has the float reductions and inclusive scans.
- Floating-point control state is unchanged in native code.

### Uniforms and conditions

- Native register kernels can take `f32`, `i32`, `u32` and C `bool` uniforms
  and calculate with them. Floats round to binary32 at each step and integers
  wrap at 32 bits. Arithmetic under a partial lane mask doesn't work yet.
- On the four physical profiles, a conditional can choose a whole rack from a
  comparison of uniforms or a Boolean uniform, including the result of `all`
  or `any`. Conditions can use `and`, `or` and `not`.

### Conversions

- `to_u32`, and `to_f32` from `u32s`, compile on all five CPU profiles.
- Signed `to_f32` and `to_i32` compile on SSE2, AVX2, AVX-512F and NEON.
- Float-to-integer conversions round to nearest even, saturate and turn NaN
  into zero.

### Native streams

- Native streams traverse stacks on SSE2, AVX2, AVX-512F and NEON, reading one
  to four same-width `f32`, `i32` or `u32` columns, with guarded partial racks.
- `widen` reads `i8`, `i16`, `u8` and `u16` columns into 32-bit racks.
- A stream can update one column in place or write one column to a separate
  destination stack.
- Counts can be `i32` or `i64`, and up to eight `f32` uniforms and any `i32`,
  `u32` or `bool` uniforms follow the count.
- Stream bodies support local rack assignments, arrays of rack locations and
  unrolled `repeat`.
- Runtime-counted inner loops, cross-lane operations and general native runs
  remain work in progress.

### Slow code and C

- You can now build a program that's nothing but slow code. It goes through your
  platform's C compiler and comes out as an x86-64 or AArch64 object, and C can
  call its public functions.
- You can mix slow code with kernels as well. Rake still picks the
  instructions, and they go in the C file as assembly.
- C unions work if they come from a header. So do opaque typedefs, as long as
  they're behind a pointer, and `ptr const T` if you only want to read.
- There are typed C function pointers now, so you can pass a callback to C with
  `addr(function)`. If you call a null one, it traps.
- `main` can take `argc: i32, argv: ptr ptr u8`. When you're using the
  interpreter, put the arguments after `--`.
- Every thread has its own slow frames now. We put the big locals in an arena,
  so it's fine to call an exported function from a thread that hasn't got much
  stack.
- If a C struct has a pointer in it, we check the field against
  `sizeof(void *)`.

### WebAssembly

- Object verification accepts narrower comparisons and extending multiplies
  when column types and literals bound the operands.
- Uniform choices, partial stores and unsigned comparisons stay packed, so the
  strict object verifier accepts them.
- Generated C no longer clashes with C keywords or its own temporaries.

### Tools

- `--emit-c` writes C for WebAssembly, native whole programs and native
  kernels. `--emit-asm` writes assembly for kernels on physical targets.
- The interpreter takes a target profile for its `f32` rack width. It clamps
  floats that are out of range when converting to integers, keeps negative
  zero in `nearest`, and pointers see later writes.
- The package's tests don't need the target assemblers or disassemblers any
  more.

## 0.6.0-beta

- Float scratches and rakes now compile for SSE2 and AVX-512F as well as AVX2
  and NEON.
- `native` picks the best of AVX-512F, AVX2 with FMA, and SSE2 on x86. There's
  no fused multiply-add in SSE2, so you can't use `fma` there.
- You don't write `return` in a scratch any more. It ends with its result.
  Tines say `means` where they used to say `when`. You'll have to change your
  code for both of these.
- You can look at the kernels for all five vector profiles in the browser
  tutorial.
- A line with nothing but a comment on it no longer splits a function in two
  in Tree-sitter.
- The introduction goes through the notation in order, and the reference page
  is now called Primitives, operations, and targets.

## 0.5.0-beta

- Rakes end with `sweep:`, without `return`.
- `slow { ... }` is a scoped scalar escape in runs and slow functions, with
  loops, calls, state, memory views and a scalar result. Rack values can't
  cross it.
- Tree-sitter and the browser tutorial support slow blocks.

## 0.4.0-beta

### Language and compiler

- Named target profiles set the rack width. `x86-avx2` and `aarch64-neon`
  compile `f32s` scratches and rakes to assembly. `wasm-simd128` compiles
  scratches, rakes, runs and whole programs to C intrinsics.
- `rakec --print-capabilities` shows which features work on each profile.
  Using one that doesn't gives an error with its source location.
- Inactive lanes of a rake are defined on every profile. A sweep needs a final
  `_` arm, and the order of its arms is their priority.
- Fused bindings have no side effects, and AVX2 and NEON turn them into fused
  multiply-adds. `fma` still rounds once.
- A scratch's repeat is compilable on AVX2 and NEON.
- `wasm-simd128` adds integer racks, `dot`, `narrow`, `widen_low`,
  `widen_high`, `to_f32`, `to_i32`, float `min`, `max`, `abs` and rounding,
  shuffles, `bitmask`, `extract`, `insert`, `all` and `any`. It also has
  strict reductions and scans, and so does AVX2.
- `exp`, `log`, `log2` and `tanh` give the same binary32 results in the
  interpreter, slow code and racks.
- A conditional can choose by a mask on every profile, and by a uniform on
  `wasm-simd128`.
- A uniform needs angle brackets when you use it with a rack:
  `values * <factor>`.
- You can still use `wrap` and `bitcast` as names. You can't name a scratch,
  rake or run after a C keyword.
- `!=` on floats returns false if either operand is NaN.
- `n-1` subtracts. Number literals are unsigned, and a minus makes one
  negative.
- Runs on `wasm-simd128` go through packs with counted loops, `repeat`,
  uniform `if`, rack locations, loads, stores and gathers. The tail never
  touches anything past the count. How to call one from C on wasm32 is
  documented.
- A run's uniform arithmetic can use reductions, `extract`, `bitmask` and
  scratch calls.
- Slow code on `wasm-simd128` has records, arrays, views, pointers, module
  state, embedded files, control flow and C calls. It compiles with the runs
  into one C file with `int main(void)`. Anything over 256 bytes lives in a
  frame stack in linear memory.
- `rakec --interpret` runs a program's `main` without compiling it.
- The compiler runs in the browser via `js_of_ocaml`.
- `wasm-simd128-relaxed` is an opt-in profile with relaxed multiply-add, `min`
  and `max`.

### Verification

- `--verify-native` disassembles every object and rejects calls, stack use,
  split or scalarised racks and instructions outside the profile.
- The Tree-sitter grammar parses indentation as the compiler does.
- Every Rake example in the README, the documentation and the website is
  compiled, and most are run.

### Website and documentation

- rake-lang.org publishes the compiler documentation as reference pages with
  Tree-sitter highlighting.
- The playground is a twelve-lesson interactive tutorial with a Lanes tab and
  the generated C or assembly beside diagnostics.

### Removed

- The experimental MLIR and LLVM lowering and its command-line modes.
- The toolchain-generated memref C wrapper for runs.
