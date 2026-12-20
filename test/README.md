# Kambr's tests

If you've changed something in the compiler, start with `dune runtest`. It
works on any machine and doesn't need an assembler for each target. The
commands further down build real objects and run them, on SSE2, AVX2, AVX-512,
NEON and WebAssembly. There are also tests for calling Kambr from C, for the
examples in the documentation, and for the Tree-sitter grammar, which has to
agree with the compiler's own parser.

Each `.kambr` file under `test/` and `examples/` has one row in
`manifest.tsv`. The category comes from the directory it's in:

| Category | Directory | Passing means |
| --- | --- | --- |
| `frontend` | `test/frontend/` | parses and type-checks |
| `native` | `test/native/` | emits native IR and a verified object for its targets |
| `reject` | `test/reject/` | the checker rejects it with the recorded diagnostic substring |
| `program` | `test/program/` | `main` gives the same result in `kambrc --interpret` and as WebAssembly built from the emitted C |
| `trap` | `test/program/trap/` | traps in both |
| `abi` | `test/abi/` | independently compiled C checks layouts and calls across the C boundary |
| `future` | `examples/future/` | a design sketch outside compiler checks |

To add a test, put a `.kambr` file in the right directory and add a row for
it. If it's one the compiler should reject, the row also needs a piece of the
error message. Leave the line number out of it, because that'll change.

## Running the tests

`dune runtest` runs the portable compiler tests. It needs only the OCaml
dependencies declared in `kambr.opam`, and runs during `opam install
--with-test`. Parsing, lowering, executable semantics and assembly-text
checks don't need an assembler, a disassembler or a target runtime.

The object integration suites have their own aliases:

```sh
dune build @runtest-native   # GNU ELF binutils for x86-64 and AArch64
dune build @runtest-wasm     # Clang's wasm32 target and llvm-objdump
```

Both fail when a required tool is missing, so a missing dependency never
becomes a skipped or passing check. The package CI runs the portable tests on
Linux, macOS and Windows, and object integration in a Linux job with both
target toolchains. The
[compiler reference](../docs/KAMBRC.md#tools-and-environment) lists the
executable overrides and installation commands.

The remaining suites run from the development shell. `test/run_tests.sh`
checks the release identity, the manifest's fixtures and the documentation's
examples, and `test/full_tests.sh` adds the target profiles, the native
runtime differential, the whole-program differential and the C boundary of
runs:

```sh
nix develop --command bash -c 'dune build && bash test/run_tests.sh'
nix develop --command bash -c 'dune build && bash test/full_tests.sh'
```

`tools/check_all.sh` runs everything, including the Tree-sitter grammar and the
website. Add `--compiler-only` if you don't have the website checked out.

## Target checks

`test/native_runtime_test.sh` runs the compiled kernels on SSE2, AVX2,
AVX-512, NEON, `wasm-simd128` and `wasm-simd128-relaxed`.
`test/reference_harness.ml` reads one table of cases,
`test/native/reference_cases.tsv`, and writes a C program for each profile. It
takes the types and lane counts from the native IR and the expected bits from
the interpreter, so you can add a case without working out the answer by hand.
Each case also says whether it has to avoid floating-point exceptions and
whether a NaN has to match bit for bit.

The physical profiles also run `test/native_oracle_runtime.c` against the C in
`test/*_oracle.h`, which was written separately from the compiler. It covers
reductions and scans in order, masked operations, signalling NaNs and all six
comparisons. It also checks masks, uniform conditions, Boolean choices and
absolute values bit for bit, including signed zeros, infinities and NaN
payloads.

SSE2 and AVX2 run on your machine, NEON runs in QEMU and WebAssembly runs in
wasmtime. AVX-512 needs a processor that has it, or Intel SDE, which the
development shell provides as `KAMBR_SDE`. If you have neither, the suite
fails.

The other native suites also compare the compiled code with separate C on all
four physical profiles:

| Script | Checks |
| --- | --- |
| `native_program_test.sh` | slow code against the interpreter, including recursive frames, pointers, traps and recursive large locals on 128 KiB thread stacks, and the C ABI through imported and exported functions, padded structs and callbacks |
| `native_view_test.sh` | both x86 schedules against a scalar C model with overlapping views, checked traps and loop-carried values, [AVX2 edit distance](../demo/levenshtein/README.md) against the interpreter and [four checksums](../demo/haeshr/README.md) against the interpreter and Odin standard library |
| `native_stream_test.sh` | stack runs, with every column ending at a guard page for counts from zero to 65, compact columns, masked updates and compaction |
| `native_conversion_test.sh` | integer and float conversions against an integer-only binary32 oracle, covering ties, saturation, infinities and NaNs |
| `native_lane_transfer_test.sh` | extraction, insertion and shuffles for every lane, with exact float and integer bits |
| `native_integer_rack_test.sh` | 32-bit integer arithmetic, extrema, shifts, comparisons and shuffles, using unsigned C arithmetic for exact overflow bits |

The verifier gets some bad objects as well, which we assemble by hand. One has
scalar arithmetic in the middle of a kernel, and others have a vector that's
too narrow, the wrong registers or a missing normalisation. It has to turn all
of them down. There are some long expressions too, because that's where the
register allocator would overwrite a value that somebody still needs.

`wasm_simd128_verify_test.ml` compiles C with packed comparisons and extending
multiplies. The verifier has to reject them when nothing is known about the
operands, and accept them when the source proves they're in range.

The `abi` tests pass callbacks, unions and process arguments between Kambr and
some C that we wrote separately. They run on every physical profile and on
WebAssembly. The one for arguments starts a real process, and
`test/abi_test.sh` runs it again with WASI libc and wasmtime. That script also
calls WebAssembly runs from C with every count from 0 to 20. It misaligns the
columns, puts a marker after each one to catch a write that goes too far, and
passes null columns when the count is zero.

## Documentation and parser checks

`tools/check_documentation_examples.sh` compiles every ` ```kambr ` block in
the README, the documentation and the website's pages. The pages own their
examples, so a language change that breaks one fails here until the page is
updated. Its header lists the checks available to a page.

`test/parser_differential.sh` compares the compiler's parser with the
Tree-sitter grammar in a sibling `tree-sitter-kambr` checkout. Both parsers
need to make the same accept and reject decisions on every manifest fixture
and on the malformed sources in `parser/manifest.tsv`:

```sh
nix shell nixpkgs#tree-sitter --command bash test/parser_differential.sh
```
