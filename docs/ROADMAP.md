# Roadmap

This is the roadmap of what we are planning to work on next. [The changelog](../CHANGELOG.md) is where the work is recorded once it has landed and [the goals](GOALS.md) are where the requirements for each change are.

## Capabilities and coverage

### Native runs

Counted x86 loops now cover integer views and straight-line scalar
blocks. Work remains on floating-point views, nested loops, NEON view
runs and scalar kernel boundaries. General view runs continue to rely on explicit counted loops over record prefixes and over neighbours, both of which will be converted to stack runs, as column scans and shifted column reads. The pairwise interaction between two stacks, formerly expressed with the now-deleted nested traversal, will re-emerge as an explicit outer form. On native profiles, stack runs will introduce replacements for byte/16-bit fields, views, gathers and 64-bit domains, and on WebAssembly, they will introduce compaction for 8-bit domains. Loop-invariant work (such as broadcasting a uniform) will be lifted out of each iteration.

### C interoperation

Kambr-owned union layout and interpreted union storage is ongoing work. We'll check layout, alignment, field offsets and calls in both directions against independently-compiled C headers on x86-64 and AArch64, and we'll expand the checks to new foreign types and platforms as they come. Scalar work inside slow may be lowered by the platform C compiler, but rack work outside the block will not be.

### WebAssembly

On WebAssembly, Kambr will continue to select vector instructions and will leave physical register allocation to the WebAssembly runtime. Rack work outside a slow block either compiles to vector instructions or it does not, and a general run's explicit loop requires uniform address, bounds and loop work.

We'll extend WebAssembly's source-derived substitution proofs to cover immutable bindings. Clang currently transforms a compound unsigned shift pair to a mask and AND, and repeated integer additions to a multiplication. These programs are correct, but their objects are rejected by the run verifier. This requires proofs of identity and wrapping arithmetic to prevent the verifier's instruction allow-list from being expanded to unrelated expressions.

### Target profiles

We'll add the explicit scalar fallback and complete CPU operation and program coverage before starting on GPU targets. Each physical profile requires instruction selection, register allocation, calling convention, object verification and differential runtime checks. Relaxed WebAssembly SIMD remains opt-in until we've validated it against the competition runtime.

### GPU profiles

Once CPU coverage and native C interoperation are done, we'll implement
`nvidia-ptx-sm120a`, a 32-lane warp profile that emits PTX 8.7 and compiles it
ahead of time with pinned CUDA 12.8.1 tools. It puts matrix products on the
tensor cores in their declared formats and compiles each fused region to one
kernel. NVIDIA allocates registers and
schedules instructions on that profile, so Kambr's verifier checks the final
cubin's lane mapping, control and data flow, memory effects and resources,
and the runtime loads only that exact verified artifact. Portable
SPIR-V/Vulkan subgroup profiles and a direct physical profile for a
sufficiently documented ISA come later. All of them are designs today, and
[GPU profiles](GPU.md) sets them out in detail.

### CPU operations

[The changelog](../CHANGELOG.md) lists the float and 32-bit integer
operations that already compile on all four physical CPU profiles. The rest
of the language's published operation set comes next.

Integer support stops at 32 bits in several places. Extraction, insertion
and shuffles at other integer widths are still to come, along with the
remaining integer operations, native stack runs at other lane widths, and the
remaining column and output widths.

Cross-lane operations in a native stack run need a definition of which lanes
take part in a partial rack. Until we've defined it, native stack runs reject
extraction, insertion and shuffles, and their scans don't carry state from
one rack to the next. Arithmetic on uniform results under a partial lane mask
is still in progress too.

Substantial maths, gathers and the remaining scalar expressions in native
runs follow. A CPU profile gains
an operation only when its compiled result matches the interpreter and its
object verifier proves the selected vector sequence.

### Operations on every profile

Some gaps are shared by every profile: lane movement, transcendental
functions, float remainder, `f64s`, the remaining integer and Boolean rack
types, unsigned comparisons and extrema at other widths, integer scans and
reductions at other widths, widening conversions, further scalar operations
over rack results, scatter, compression and expansion.

If a profile advertises a sequence of vector instructions, an operation can lower to those. It cannot lower to scalar lanes, helper calls, split racks or memory temporaries outside `slow` code.

### Fused optimisation

For the moment, the optimiser supports substitution and fused multiply-add formation. Planned rewrites include reassociation, factoring, distribution, common-subexpression sharing and strength reduction within a fused region. The operation costs for each profile will be used to select from amongst legal rewrites, and the result of optimisation (assuming it is verified) will be compared with the emitted result.

### Fallback coverage

The compiler checks optional fallbacks by proving Boolean coverage and definedness of lanes. We will add to this only what is sound in terms of floating point semantics and lane movement; the compiler will continue to reject a program where it cannot prove coverage.

### Unavailable language capabilities

The capability catalogue currently lists 91 supported and 34 unsupported capabilities. We will work through the list of unsupported ones. Areas of the language that still need attention are tuple types, closures, lambdas, pipelines, type aliases, spread parameters, record updates, inline tines, outer products and a selection of masked operations. These will be made available under the release checks at the end of this page.

## Grammar and syntax

### Internal AST forms

Each internal representation of the AST will have semantics and source syntax or be eliminated. This will mean that the capabilities reports and the parser only deal with what is supported or explicitly unsupported as a matter of planned work.

### Modules and separate compilation

We will have a unified concept of modules, packages, namespaces, imports and separate compilation that retains the explicit target rules from Kambr and provides a stable interface for native and WebAssembly callers to work with. This will include a syntax for importing modules.

### Teaching the vector notation

The tutorial, documentation and examples will teach the learner `<uniform>`, `#tine`, fused `| name <| value` bindings, and use of the sweep and through constructs, as they are first needed. Error messages will use the same terminology as the documentation and link to the appropriate tutorial section.

### Negative uniforms

A programming font with ligatures enabled can display a negative uniform as an assignment arrow. We will select and validate a spelling that can't be confused for an assignment arrow, then make a coordinated update to the compiler, grammar, formatter, highlighter, and documentation. In the meantime the website does not enable ligatures within uniforms like `<-1.0>`.

### Layout and delimiters

Kambr currently mixes curly braces for records and packs with block syntax. We will evaluate this approach in the context of larger programs, formatter design and editor support. Only if we determine it's still the most readable single set of rules will we keep it. Any change in syntax will be made consistently in one release across the grammar, documentation, examples and compiler.

## Tooling

### Language server

We will provide a language server with live diagnostics, completion, hover, rename and semantic navigation, based on the compiler's own parser, types and source locations, rather than an additional model of Kambr.

### Formatter

We will provide a formatter that will enforce a single, stable format for declarations, indentation-sensitive bodies, records, packs, fused bindings, tines and sweeps. The formatting will be idempotent and will be tested against all examples in the documentation.

### Editor integrations

We will provide editor extensions that combine Tree-sitter highlighting, the formatter and the language server. We will select the first editors that have support based on actual use, and each package will specify which versions of the compiler and grammar are compatible with it.

### Debugging and profiling

We will provide a mapping from compiled instructions to Kambr source, and from runtime costs to Kambr source. The debugger will provide a view into uniforms, racks, masks and slow-code state, but not pretend that WebAssembly virtual registers are physical registers. The profiler will provide a view into vector work, slow work, loads, stores and rejected scalarisation opportunities.

### Toolchain bundles

We will publish reproducible `kambrc` bundles for all supported host platforms, with checksums, version information and the matching grammar and documentation, so that there's no need for an OCaml or Nix development environment to compile Kambr.

### Playground projects

The tutorial and single-file compiler will be extended to grow persistent projects, shareable links, multiple files, and explicit compiler version selection. The interactive lessons will remain reproducible examples, rather than a separate dialect of the language.

### Tree-sitter packages

The grammar is published on npm, PyPI and crates.io and CI builds with SwiftPM with Foundation available, in addition to the npm, Python, Rust and Go package checks. We will maintain the ability to install from each of these registries and release syntax changes in lockstep with the compiler. Generated bindings, comments, queries and version metadata will continue to come from the same current grammar revision.

## Release checks

The transition from "capability is unsupported" to "capability is supported" occurs when:

- the specification defines the types and semantics of the capability
- the compiler provides diagnostics with source location for invalid and malformed uses
- the interpreter handles typical, boundary and exceptional cases of the capability and rejects storage that is not described by the model (e.g., C unions) and is sent to a separately compiled C ABI oracle instead
- the interpreter and compiled code are equivalent
- the object verifier validates the rules of the profile that apply to the capability
- all of these facts are consistent with `kambrc --print-capabilities`, the tests, the changelog, and the documentation

The benchmark describes its source, compiler version, profile, command line, input size, machine, and baseline.
