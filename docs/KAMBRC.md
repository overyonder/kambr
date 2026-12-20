# The kambrc command

`kambrc` compiles one `.kambr` file.

```sh
kambrc program.kambr                                   # parse and type-check
kambrc --interpret program.kambr                       # run main and print its result
kambrc --interpret program.kambr -- alpha --flag        # pass process arguments
kambrc --emit-c --target x86-avx2 program.kambr          # write program.c
kambrc --emit-asm --target x86-avx2 kernels.kambr        # write kernels.s
kambrc --verify-native --target wasm-simd128 program.kambr  # write a verified program.o
```

## Modes

| Mode | Output |
| --- | --- |
| none | parses and type-checks the file, and prints a confirmation |
| `--interpret` | runs `slow main` in Kambr's executable semantics and prints its result, or the trap |
| `--emit-native-ir` | the typed native IR after optimisation, and a whole program's tier IR |
| `--emit-c` | a C translation unit for the selected profile |
| `--emit-asm` | GNU assembly for physical-target register kernels |
| `--emit-obj` | an object file, assembled or compiled from that output |
| `--verify-native` | the object, after disassembling and checking it |
| `--emit-tokens`, `--emit-ast` | the tokens or the syntax tree, for debugging the front end |
| `--print-targets` | the target profiles and their status |
| `--print-capabilities` | every language feature's status in the frontend and on each profile |
| `--version`, `--help` | the version, or a summary of this page |

`--emit-c`, `--emit-asm`, `--emit-obj` and `--verify-native` write to the
input's filename with `.c`, `.s` or `.o` unless `-o path` gives another. `-o`
isn't allowed with the check, token and syntax-tree modes.

Whole programs, meaning those with slow code, runs, records, state, embedded
files, constants or externs, compile for the wasm profiles. Native profiles
compile slow code that calls register kernels, and `--emit-obj` produces a
platform C object with verified kernels. Slow-only native units have no
vector function to verify, so they use `--emit-obj` instead of
`--verify-native`. SSE2, AVX2, AVX-512 and NEON also compile
[stack runs](spec/02_packs_and_run.md#stack-runs). The x86 profiles also
compile [integer view runs](spec/02_packs_and_run.md#x86-view-runs).
A successful build of a stack run or native view run ends with
the [kernel report](spec/02_packs_and_run.md#kernel-report) on standard error,
unless `--no-report` is given. A native kernel called from slow code takes
uniform `f32`, `bool`, `i32` and `u32` parameters and returns one of those
types.

## C output and C interoperation

`--emit-c` gives you source to compile with your C toolchain. On physical CPU
profiles it contains Kambr-selected kernel assembly, with its vector
instructions and allocated registers, alongside C for the slow code, and
the C compiler lowers that C to the platform ABI. On WebAssembly, the C unit
expresses the selected virtual instructions through `wasm_simd128.h`
intrinsics.

Kambr can call C functions, export slow functions and exchange header-backed
records, unions and typed callbacks, whether it emits C or an object.
[The slow tier](spec/08_slow_tier.md#definitions) explains the declarations.

`--emit-asm` writes a physical-target file containing only register kernels,
and rejects whole programs and WebAssembly. [The backend](BACKEND.md) explains
what `--verify-native` checks.

## Options

| Option | Meaning |
| --- | --- |
| `--target p` | the profile: `native` (the default), `x86-sse2`, `x86-avx2`, `x86-avx512`, `aarch64-neon`, `wasm-simd128`, `wasm-simd128-relaxed`, or the WIP scalar fallback |
| `--width n` | asserts that the profile's `f32` rack has `n` lanes |
| `--schedule order` | for x86 view runs, `balanced` interleaves independent scalar and rack instructions by default. `source` keeps the order after selection and allocation |
| `--x86-features list` | comma-separated extensions for x86 view runs. [Word operations](spec/01_primitives_operations_and_targets.md#four-word-operations) can require `sha`, `ssse3` or `pclmul`. `bmi1` permits scalar AND-NOT |
| `--wasm-addressing a` | `barrier`, the default, keeps a run's pointers opaque to clang's loop strength reduction so constant offsets fold into loads and stores, and `plain` emits intrinsics alone |
| `-o path`, `--output path` | the output file |
| `-- args...` | process arguments for `--interpret`, including strings that begin with `-` |

`slow main(argc: i32, argv: ptr ptr u8) -> i32` is the entry point for [process arguments](spec/08_slow_tier.md#process-arguments). When the interpreter is started, `argv[0]` contains the path of the input file. For native or wasi executables, the string of the runtime's program is used instead. An empty main does not care about the process arguments.

`--interpret` executes the source according to the reference semantics and does not execute the generated machine code. Without `--target` it will use the four `f32` lanes of WebAssembly. The target selects the rack width: for example, AVX2 float reduction uses eight lanes, and AVX-512 one uses sixteen lanes.

See [primitives, operations, and targets](spec/01_primitives_operations_and_targets.md#profiles) for how native selects a profile. For the width and addressing checks, see `--width` and [packs and runs](spec/02_packs_and_run.md#addressing).

## Tools and environment

The front end, interpreter and textual output need only the OCaml package
dependencies. Object emission also needs the selected target's toolchain.
Native profiles use GNU ELF assemblers and disassemblers on every host
operating system, and a Mach-O or PE assembler can't stand in for them.

For x86, Kambr searches for `x86_64-linux-gnu-`, `x86_64-unknown-linux-gnu-`
and `x86_64-elf-` tools before unprefixed `as` and `objdump`. The AArch64 search uses `aarch64-linux-gnu-`, `aarch64-unknown-linux-gnu-`,
`aarch64-none-linux-gnu-` and `aarch64-elf-` tools, so an AArch64 Linux host
with unprefixed tools sets the overrides to `as` and `objdump`. An override is
one executable path, with no flags or shell expansion. A failed tool or
verification step is an error.

| Variable | Meaning |
| --- | --- |
| `KAMBR_X86_AS` | GNU ELF x86-64 assembler, invoked with `--64` |
| `KAMBR_X86_OBJDUMP` | GNU x86-64 object disassembler |
| `KAMBR_AARCH64_AS` | GNU ELF AArch64 assembler |
| `KAMBR_AARCH64_OBJDUMP` | GNU AArch64 object disassembler |
| `KAMBR_AARCH64_CC` | GCC-compatible AArch64 compiler for native whole programs |
| `KAMBR_NATIVE_CC` | native whole-program compiler override, taking precedence for every profile |

On Debian or Ubuntu, install `binutils` for x86 objects and
`binutils-aarch64-linux-gnu` for AArch64 objects, plus `gcc` or
`gcc-aarch64-linux-gnu` for native whole programs. The Nix development shell
supplies these toolchains, and other hosts can use a GNU ELF cross-toolchain
with the same overrides.

The wasm profiles use these variables:

| Variable | Default | Meaning |
| --- | --- | --- |
| `KAMBR_WASM_CC` | `clang` | the C compiler for wasm32 objects |
| `KAMBR_WASM_OBJDUMP` | `llvm-objdump` | the disassembler for verification |
| `KAMBR_WASM_CFLAGS` | empty | extra flags when compiling a whole program |

A process entry with arguments needs WASI headers when compiling a
WebAssembly object. The development shell supplies their include path
through `KAMBR_WASM_CFLAGS`. Elsewhere, set that variable to your WASI include
or sysroot flags, and link the object with WASI libc and its command startup
object.

The native C path uses `gcc` on x86 and searches for
`aarch64-linux-gnu-gcc`, `aarch64-unknown-linux-gnu-gcc` and
`aarch64-none-linux-gnu-gcc` on AArch64, and `KAMBR_NATIVE_CC` can select any
GCC-compatible compiler. It compiles GNU C11 without
floating-point contraction or fast math, with warnings as errors and the
source directory on the include path. Link the object with the platform
linker and its C libraries, including `libm` for scalar maths.

The emitted C reads two macros. `KAMBR_WASM_LINKAGE` replaces `static inline`
on each scratch and comb, and `KAMBR_FRAME_BYTES` sets the size of a whole
program's frame stack, 4 MiB by default, as
[the slow tier](spec/08_slow_tier.md#the-c-unit) describes.

## Diagnostics

Errors give the file, line and column and the stage that failed:

```text
program.kambr:3:9: Type error: repeat is the unrolled vector loop; slow code counts with for
native instruction selection failed: f: AVX2 selection failed at native instruction 0: ...
```

Front-end errors are lexical, syntax, layout or type errors. Back-end errors
identify the stage, such as native lowering, instruction selection, register
allocation or object verification, and the operation or obligation that
failed. A trap from `--interpret` gives the location and the reason, such as
`trap: i32 overflow`.
