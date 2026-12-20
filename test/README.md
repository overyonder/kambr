# Kambr’s tests

This directory holds Kambr’s test suites. They cover frontend checks, native object verification, runtime differential tests on x86 (SSE2, AVX2, AVX-512), AArch64 NEON and WebAssembly SIMD128, C ABI checks, documentation example checks and Tree-sitter parser parity. Run `dune runtest` for the portable OCaml suite. Target object and runtime commands are below.

`manifest.tsv` lists every `.kambr` file under `test/` and `examples/`, once each, with the category implied by its directory.

| Category | Directory | Passing means |
| --- | --- | --- |
| `frontend` | `test/frontend/` | parses and type-checks |
| `native` | `test/native/` | emits native IR and a verified object for its targets |
| `reject` | `test/reject/` | the checker rejects it with the recorded diagnostic substring |
| `program` | `test/program/` | `main` gives the same result in `kambrc --interpret` and as WebAssembly built from the emitted C |
| `trap` | `test/program/trap/` | traps in both |
| `abi` | `test/abi/` | independently compiled C checks layouts and calls across the C boundary |
| `future` | `examples/future/` | a design sketch outside compiler checks |

To add a case, put one `.kambr` file in its directory and one row in
`manifest.tsv`. A rejection records a stable substring of the diagnostic,
without its location.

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

`tools/release_gate.sh` runs every check, including both object integration
aliases, the AArch64 selection checks, the capability evidence in
`capability_evidence.tsv`, the capability report against every fixture, the
parser differential and the website.

## Target checks

`test/native_runtime_test.sh` is the test suite which actually exercises the compiled kernels: it runs them with SSE2, AVX2, AVX-512, NEON, `wasm-simd128` and `wasm-simd128-relaxed`. `test/reference_harness.ml` is the script that generates a C harness for each test profile from the single table of test cases in `test/native/reference_cases.tsv`. It is able to generate expected bit patterns directly from the native IR of each profile and the reference interpreter's expected bits without any need to hand-write the latter. It also includes a boolean flag for each test case to indicate whether the test should avoid floating point exceptions and another to indicate that bit-for-bit equality is required for NaN results.

The physical profiles also run `test/native_oracle_runtime.c` which exercises the set of oracles in `test/*_oracle.h` which are independent of the compiler and which cover the following areas: ordered reductions and scans against the scalar left fold, masked partial operations, signalling NaNs, and the six comparison operators against the scalar ordered predicates. For the shared C oracles we also include bit-for-bit checks on comparison masks, uniform conditions, Boolean choices and absolute values, including sign bits, infinities and NaN payloads.

The test host machine executes SSE2 and AVX2, QEMU runs NEON, and wasmtime runs WebAssembly. AVX-512 is executed on a machine with AVX-512F or Intel SDE pinned by the development shell as `KAMBR_SDE`, failing the test suite if neither is available, so verification is never a substitute for running code.

The other native suites use the same approach, with compiled code compared against independent C on the four physical profiles:

| Script | Checks |
| --- | --- |
| `native_program_test.sh` | slow code against the interpreter, including recursive frames, pointers, traps and recursive large locals on 128 KiB thread stacks, and the C ABI through imported and exported functions, padded structs and callbacks |
| `native_view_test.sh` | both x86 schedules against a scalar C model with overlapping views, checked traps and loop-carried values, [AVX2 edit distance](../demo/levenshtein/README.md) against the interpreter and [four checksums](../demo/haeshr/README.md) against the interpreter and Odin standard library |
| `native_stream_test.sh` | stack runs, with every column ending at a guard page for counts from zero to 65, compact columns, masked updates and compaction |
| `native_conversion_test.sh` | integer and float conversions against an integer-only binary32 oracle, covering ties, saturation, infinities and NaNs |
| `native_lane_transfer_test.sh` | extraction, insertion and shuffles for every lane, with exact float and integer bits |
| `native_integer_rack_test.sh` | 32-bit integer arithmetic, extrema, shifts, comparisons and shuffles, using unsigned C arithmetic for exact overflow bits |

The assembler in these suites is also independent of the compiler, so that it can check the verification rejection of instructions not selected by Kambr, for example scalar arithmetic inside a kernel, narrowed vectors, bad register usage and the lack of normalisation. Composed expressions can also be used to test the survival of still-live operands through register allocation.

`wasm_simd128_verify_test.ml` compiles C objects with packed comparisons and extending multiplies, and verifies their rejection by the verifier in the absence of operand bounds, and their acceptance in the presence of source-derived bounds which justify the instructions.

The `abi` fixtures check callbacks, unions and process arguments against
independently authored C, on every physical profile and WebAssembly. The
argument fixture runs through actual process startup, and `test/abi_test.sh`
also runs it with WASI libc and wasmtime. The same script calls WebAssembly
runs from C for every count from 0 to 20, with misaligned columns, sentinels
after each column and null columns for empty counts.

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
