# Roadmap

We're extending CPU support and C interoperation before we start on GPU
targets. See the [changelog](../CHANGELOG.md) for released features and the
[language goals](GOALS.md) for the compiler guarantees.

## Capabilities and coverage

### Native runs

On x86 you can write a counted loop over integer views and mix scalar code
into it. You can't do that with floating-point views yet, or with one loop
inside another, or on NEON. If you want a running total down a whole column,
or a stencil that looks at the records on either side, you still have to write
the loop yourself in a general run. Stack runs will get both, as a scan over
the column and a read from a shifted one. They'll also get 8- and 16-bit
replacements, views, gathers and 64-bit columns, and WebAssembly will be able
to compact 8-bit columns.

There used to be a nested traversal for pairing every record in one stack with
every record in another. We took it out, and it'll come back as something you
write explicitly. We also want to stop doing the same work every time round a
loop. If a uniform is broadcast once, that ought to be enough.

### C interoperation

Unions laid out by Kambr itself, and unions in the interpreter, aren't
finished. We'll check sizes, alignment, field offsets and calls both ways
against C headers compiled separately on x86-64 and AArch64, and do the same
for each new platform. The C compiler can lower the scalar code inside `slow`.
It never gets the rack work outside it.

### WebAssembly

On WebAssembly, Kambr picks the vector instructions and the runtime picks the
registers. Rack work outside a `slow` block becomes vector instructions or
doesn't compile. In a general run, the addresses, bounds and loop counters
have to be uniform.

Clang sometimes rewrites our WebAssembly. It turns two unsigned shifts into a
mask and an AND, and repeated integer additions into a multiplication. The
programs still run correctly, but our verifier rejects them because the
instructions don't match the source. We'll teach it to prove those rewrites
are the same, without letting other instructions through.

### Target profiles

The explicit scalar fallback and the missing CPU operations come before any
GPU work. Each CPU profile needs instruction selection, register allocation, a
calling convention, object verification and tests that run the code. Relaxed
WebAssembly SIMD stays opt-in until we've checked it on the competition
runtime.

### GPU profiles

Once CPU coverage and native C interoperation are done, we'll implement
`nvidia-ptx-sm120a`, a 32-lane warp profile that emits PTX 8.7 and compiles it
ahead of time with pinned CUDA 12.8.1 tools. It puts matrix products on the
tensor cores in their declared formats and compiles each fused region to one
kernel. NVIDIA allocates registers and schedules instructions on that profile,
so Kambr's verifier checks the final cubin's lane mapping, control and data
flow, memory effects and resources, and the runtime loads only that exact
verified artifact. Portable SPIR-V/Vulkan subgroup profiles and a direct
physical profile for a sufficiently documented ISA come later. All of them are
designs today, and [GPU profiles](GPU.md) sets them out in detail.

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

Substantial maths, gathers and the remaining scalar expressions in native runs
follow. A CPU profile gains an operation only when its compiled result matches
the interpreter and its object verifier proves the selected vector sequence.

### Operations on every profile

Some things don't work on any profile yet:

- `sin`, `cos`, `pow` and the other transcendental functions
- the remainder of a float division
- `f64s`, and the integer and Boolean racks we haven't done
- comparisons, `min`, `max`, reductions and scans at other integer widths
- widening conversions
- moving lanes along a rack
- scatter, compression and expansion
- more scalar operations on the result of a rack

If a chip hasn't got one instruction for the job, Kambr can use several, as
long as the profile lists them. It can't split a rack in half, call a helper
or put a value away in memory for later. Those are only allowed in a `slow`
block, and so is scalar code.

### Fused optimisation

At the moment the optimiser substitutes names and forms fused multiply-adds.
Next we want it to reassociate, factor, distribute, share common
subexpressions and reduce strength within a fused region. Each profile will
pick the cheapest legal version from its own instruction costs, and tests will
compare the output with the optimised graph.

### Fallback coverage

Say your sweep has an arm for positive numbers, one for negative numbers, one
for zero and one for NaN. That's everything a float can be, and Kambr will
still ask you for a fallback, because it doesn't look at the numbers. We'd
like it to work that out, as long as it's right about floats and about lanes
moving around. If it can't prove that you've covered everything, it'll go on
rejecting the program like it does now.

### Unavailable language capabilities

There are 125 features on the list you get from `kambrc --print-capabilities`,
and 34 of them don't work yet. You can't write a lambda, a closure or a
pipeline, for example, and there are no tuples, type aliases, spread
parameters, record updates, inline tines or outer products. A few of the
masked operations are missing too.

## Grammar and syntax

### Internal AST forms

Some forms in the syntax tree have no source syntax yet. We'll either give
each one syntax and a meaning or delete it.

### Modules and separate compilation

Kambr has no modules yet. We'll design imports, namespaces, packages and
separate compilation together, and add the import syntax once that's done.
Each module will still name its targets, and native and WebAssembly callers
will get a stable interface.

### Teaching the vector notation

The tutorial and error messages will introduce `<uniform>`, `#tine`,
`| name <| value`, `through` and `sweep` when you first need them. Errors will
use the same words as the docs and link to the right lesson.

### Negative uniforms

In a programming font with ligatures, `<-1.0>` can look like an assignment
arrow. We'll pick a different spelling and change the compiler, grammar,
formatter, highlighter and docs together. Until then the website turns
ligatures off inside uniforms.

### Layout and delimiters

Kambr uses indentation for most blocks and braces for packs and records. We'll
see how that holds up in bigger programs, in the formatter and in editors, and
only keep both if it's still the easiest to read. If we change it, the old
form goes in the same release.

## Tooling

### Language server

We'll write a language server with live errors, completion, hover, rename and
go to definition. It'll use the compiler's own parser and types.

### Formatter

The formatter will have one style for everything. Running it twice won't
change anything, and we'll check it on every example in the docs.

### Editor integrations

Editor extensions will bundle Tree-sitter highlighting, the formatter and the
language server. We'll start with the editors people actually use, and each
extension will say which compiler and grammar versions it works with.

### Debugging and profiling

We want to map instructions and time back to the Kambr source. The debugger
will show uniforms, racks, masks and slow variables. On WebAssembly it'll show
virtual registers, since the runtime picks the physical ones. The profiler
will separate vector work, slow work, loads and stores, and it'll show you
where Kambr could have used scalar code and didn't let itself.

### Toolchain bundles

We'll publish `kambrc` builds for each supported system with checksums and the
matching grammar and docs, so you won't need OCaml or Nix.

### Playground projects

The playground will get saved projects, links you can share, multiple files
and a choice of compiler version. The lessons will still be ordinary Kambr.

### Tree-sitter packages

We plan to release syntax changes alongside the compiler. The npm, Python,
Rust, Go and Swift bindings, queries and version metadata all need to come
from the same grammar revision.

## Release checks

We require all of these checks before we mark a capability as supported.

- the spec gives its types and what it does,
- using it wrongly gives an error with a source location,
- the interpreter handles normal, boundary and exceptional inputs. It rejects
  C unions, which we check against separately compiled C instead,
- the interpreter and compiled code are equivalent
- the object verifier checks the profile's rules for it, and
- `kambrc --print-capabilities`, the tests, the changelog and the docs all
  agree.

When we publish a benchmark we give the source, compiler version, profile,
command, input size, machine and what we compared it with.
