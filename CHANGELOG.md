# Changelog

A Kambr version identifies one compiler, Tree-sitter grammar, documentation set and
website. Releases before 1.0 may still change the source language and the binary
boundaries between versions. A design in the documentation gets a version
only when the compiler implements it and the tests cover it.

## Unreleased

- Counted x86 loops can turn comparisons into words of bits. `bitmask` takes one
  or two masks, and racks of bytes and 16-bit integers compare with a uniform.
  [Filters](demo/filters) uses this to search a table's columns.
- AVX2 and AVX-512 loops no longer load a rack in an instruction of its own if
  the next one can read it from memory. Uniforms are broadcast before the loop,
  so that's only done once.

## 0.8.0

- Rake is now Kambr. Rename `.rk` files to `.kambr`, replace the `rake`
  declaration keyword with `comb` and call `kambrc` instead of `rakec`.
  Update build scripts from `RAKE_*` to `KAMBR_*` and `RAKEC` to `KAMBRC`.
  Editors now use `tree-sitter-kambr` and the `kambr` file type.
- Counted x86 view runs keep independent scalar and SIMD instructions
  in the same loop. `--schedule source` shows the order before merging.
- The 128-bit x86 profile can use SHA, SSSE3 and carryless multiplication
  for four-word operations. Enable these with `--x86-features`.
- [Hæshr](demo/haeshr/README.md) compares both schedules on four checksums.
  [Levenshtein](demo/levenshtein/README.md) uses 16-bit racks on AVX2.

- Runs apply calculations to whole stacks. `run name(...) -> stack P` ends with
  `s with { field: e }`, optionally masked by `where p`, or `compact s where p`.
  The `for chunk in s using D up to <count>` traversal, `yield`, `mut stack`
  and nested traversals are removed. General runs over views remain.
- A stack moves into the run that returns it, which updates its columns in
  place. Reading a moved stack is a compile error, and `copy(s)` makes an
  explicit copy. Slow code reads `count(s)` and `s.field`.
- A call traps when its stacks' counts differ, or when the result's columns
  overlap other memory except element for element.
- Compaction compiles on every target, for 8-, 16- and 32-bit columns:
  `vcompressps` on AVX-512, `vpermps` on AVX2, `pshufd` on SSE2, `tbl` on NEON
  and `i8x16.swizzle` on WebAssembly.
- One native kernel computes every output of a rack, so shared values are
  computed once.
- Building stack runs prints a kernel report on standard error, with each
  run's domain, columns, selection method and tail transfers. `--no-report`
  omits it.
- Stack descriptors are `struct kambr_stack_P_v2`: an `int64_t count` followed
  by the column pointers. The result's descriptor is writable, and a
  compaction writes its count there.
- `kambrc --print-capabilities` reports each feature on every profile as
  compiled, compiled in part or unavailable, with the reason
  (`kambr-capabilities-v3`). A profile rejects source using an unsupported
  feature, such as explicit `fma` on SSE2 and WebAssembly, in kernels, slow
  code and runs alike.
- Run expressions under `wasm-simd128-relaxed` lower with that profile, and
  whole programs with compaction or slow blocks pass its object verification.
- Native slow-frame arenas are allocated once per thread instead of on every
  outermost call.
- The interpreter evaluates integer literals beside a `u32` uniform, such as a
  `bitmask` result.

## 0.7.0

### Language

- The `crunch` keyword is changed to `scratch` (breaking). A `pack` defines a single record; `stack PackType { field: column }` defines a collection of columns.
- Global tines use typed rack and uniform parameters. The `gaps` expression complements a tine or a complex mask. An `else` branch on a through is optional; reading an undefined lane in a block causes a compile error. A sweep is allowed to omit `_` if the set of masks is provably complete for all lanes.
- `<true>` and `<false>` are Boolean uniforms.
- Literal masks for integer types use the range of their element type. For example, masks for `u32s` range up to 4294967295. Type-checked integer literal constants are checked against the range of the argument.
- Built-in bitwise operations on integer types and built-in minimum and maximum expressions allow a marked uniform argument.

### Integer racks

- Wrapping arithmetic, bitwise operations, `bit_andnot`, signed and unsigned comparison, `min` and `max`, and (on `i32s`) `abs` and negation are supported for `i32s` and `u32s` on SSE2, AVX2, AVX-512F and NEON.
- Shift operations are allowed with a literal count (0-31) or a runtime `u32` count (mod 32).
- Static shuffles and literal-index `extract` and `insert` are supported on the four physical profiles. Not yet with native streams.
- `sum`, `product`, `minimum`, `maximum`, and their `scan_` forms are supported for `i32s` and `u32s` on all CPU profiles.
- `bitcast` between `f32s`, `i32s` and `u32s` preserves all the bits for each lane.

### Float racks

- `abs`, `floor`, `ceil`, `trunc`, `nearest`, `min` and `max` are supported on SSE2, AVX2, AVX-512F and NEON. `min` and `max` preserve NaNs and signed zero.
- Static shuffles and literal-index `extract` and `insert` are supported on the four physical profiles.
- Comparison masks support `all`, `any` and `bitmask` on the four physical profiles.
- The float reductions and inclusive scans are compiled for NEON.
- Floating-point control state is unchanged in native code.

### Uniforms and conditions

- Native register kernels accept and work with `f32`, `i32`, `u32` and C `bool` uniforms. Floating-point operations round to binary32 at each stage; integer operations wrap to 32 bits. Arithmetic under a partial lane mask remains work in progress.
- Conditional expressions with rack-wide selection on the four physical profiles are supported using comparisons on uniforms, or a Boolean uniform (including the result of `all` or `any`). Conditional expressions compose with `and`, `or` and `not`.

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

- Native slow-only programs compile through platform C to x86-64 or AArch64
  objects, and their public functions use the platform C ABI.
- Native mixed programs embed Rake-selected kernel assembly in their C unit.
- Header-backed C unions, opaque C typedefs behind pointers, and read-only
  `ptr const T` pointers are supported.
- Slow code supports typed C function pointers and callbacks. `addr(function)`
  forms a callback, and a null indirect call traps.
- A process entry may take `argc: i32, argv: ptr ptr u8`, and the interpreter
  passes it the arguments after `--`.
- Native slow frames are thread-local, and large locals live in an arena, so
  host threads can call exported functions on small stacks.
- Pointer fields in C struct declarations are checked against
  `sizeof(void *)`.

### WebAssembly

- Object verification accepts narrower comparisons and extending multiplies
  when column types and literals bound the operands.
- Uniform choices, partial stores and unsigned comparisons stay packed, so the
  strict object verifier accepts them.
- Generated C no longer clashes with C keywords or its own temporaries.

### Tools

- `--emit-c` now targets C for WebAssembly, for native whole programs, or for native kernels, and `--emit-asm` now targets physical-target kernel assembly.
- The interpreter now uses a target profile for `f32` rack widths, and now clamps out-of-range float-to-integer conversions, preserves `-0.0` for `nearest` rounding, and allows pointers to see later writes.
- Tests in the package no longer require target assemblers or disassemblers.

## 0.6.0-beta

- SSE2 and AVX-512F compile float scratches and rakes, as well as AVX2 and NEON.
- The native target detector uses AVX-512F, AVX2 with FMA or SSE2 on x86. SSE2 will reject explicit `fma`.
- Scratch expressions end with the result expression, no return. Tines use means instead of when (both breaking).
- The browser tutorial shows all 5 vector profiles for kernel inspection.
- Tree-sitter respects function bodies across comment-only lines.
- The intro goes through the notation, and the reference page is called Primitives, operations, and targets.

## 0.5.0-beta

- Rakes end with `sweep:`, without `return`.
- `slow { ... }` is a scoped scalar escape in runs and slow functions, with
  loops, calls, state, memory views and a scalar result. Rack values can't
  cross it.
- Tree-sitter and the browser tutorial support slow blocks.

## 0.4.0-beta

### Language and compiler

- Named target profiles set rack widths. `x86-avx2` and `aarch64-neon` compile `f32s` scratches and rakes to assembly, and `wasm-simd128` compiles scratches, rakes, runs and whole programs to C intrinsics.
- `rakec --print-capabilities` shows each feature enabled or not, and a profile rejects features that are not enabled with source location.
- Rakes have defined inactive lanes in every profile. A sweep requires a final _ arm, and the order of arms sets priority.
- Fused bindings are pure data flow, and AVX2 and NEON create fused multiply-adds from them. `fma` is single rounding.
- A scratch's repeat is compilable on AVX2 and NEON.
- `wasm-simd128` adds integer racks, dot, narrow, `widen_low`, `widen_high`, `to_f32`, `to_i32`, float min, max, abs and rounding, shuffles, bitmask, extract, insert, all, any, and strict reductions and scans (also compilable on AVX2).
- exp, log, `log2` and tanh produce the same binary32 result in the interpreter and in slow code and racks.
- Conditional expressions select based on mask in every profile, and on a uniform in `wasm-simd128`.
- A uniform requires angle brackets if used with a rack: `values * <factor>`.
- `wrap` and `bitcast` are still valid as identifiers. A scratch, a rake, or a run cannot be named after a C keyword.
- `!=` on floats returns false if either operand is NaN.
- `n-1` subtracts, because number literals are unsigned and a minus makes one negative.
- Runs on `wasm-simd128` traverse packs with counted loops, `repeat`, uniform `if`, rack locations, loads, stores and gathers, never touching an element after the count, and they have a published wasm32 C boundary.
- A run's uniform arithmetic can use reductions, extractions, bitmasks and scratch calls.
- Slow code on `wasm-simd128` has records, arrays, views, pointers, module state, embedded files, control flow, and calls into C, and compiles with the runs to one C file with `int main(void)`. Aggregates over 256 bytes are in a frame stack in linear memory.
- `rakec --interpret` interprets a program's `main` in Rake's executable semantics.
- The compiler runs in the browser via `js_of_ocaml`.
- `wasm-simd128-relaxed` is an opt-in profile with relaxed multiply-add, `min` and `max`.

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
