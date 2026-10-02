# Changelog

A Rake version identifies one compiler, Tree-sitter grammar, documentation
set and website. Releases before 1.0 may still change the source language and
the binary boundaries between versions. A design in the documentation gets a
version only when the compiler implements it and the tests cover it.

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
