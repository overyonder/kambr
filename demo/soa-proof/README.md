# Particles, sine and register pressure

This compares the assembly you get from Kambr, C and Rust for the same three
problems: moving a column of particles, taking a sine, and a calculation that
needs more registers than AVX2 has. All three move the particles with the same
formula.

```text
output_x[i] = position_x[i] + velocity_x[i] * dt
```

There are 400 particles in a `stack` with two columns. An `f32s` rack has 4
lanes on SSE2 or NEON, 8 on AVX2 and 16 on AVX-512, so that takes 100, 50 or
25 full racks.

You compile the same Kambr source for each target. In C and Rust you can write
a scalar loop and hope the compiler vectorises it, or write intrinsics for
each width and choose between them when the program runs. Kambr never splits a
rack, spills it or calls a helper function to finish it. If the target can't
do the work in its registers, the build fails.

## What happens

**Particles.** You need to multiply and then add. AVX2 and NEON have an
instruction that does both, and Kambr uses it. We've told the C compiler not
to, and the Rust version asks for a multiply and an add, so those two take one
more instruction each. We're only looking at one rack here. The script
type-checks the run over all 400 particles but doesn't compile it.

**Sine.** None of these chips has an instruction for a sine. C and Rust call
`sinf` for one number after another, and unless you look at the assembly you'd
never know. Kambr won't do that, so it stops and tells you. You could still
get a fast sine out of a C compiler if you gave it a vector maths library or
looser flags.

**Registers.** We add `a + b` nine times over. C and Rust see that it's the
same sum, do it once and have registers to spare. Kambr takes us at our word
and does all nine. That needs 17 registers, AVX2 has 16, and it won't compile.
When the values really are different, as they are in the versions with 20 and
24 of them, C and Rust have to spill some to the stack.

## Run it

From the root of the repository:

```console
nix develop -c dune build
nix develop -c bash demo/soa-proof/run_demo.sh
```

The script type-checks the particle run, verifies the AVX2 object, and makes
sure Kambr rejects the sine and register examples. It runs the C and Rust
versions with 400 and 403 particles and checks their results. The report goes
in `out/report.txt`, with the same data as JSON and TSV, next to the compiler
logs and disassembly. It counts instructions, calls, branches and stack
accesses for each function. It doesn't time anything.

Kambr's fused multiply-add rounds once and the other two round twice, so the
last bit of a result can differ. The output can be a separate array or exactly
the same array as one of the inputs, but it can't partly overlap one. The Rust
intrinsics cover SSE2 and AVX2. Each object only gets the instructions of its
own row in the report, so you won't find any AVX-512 in an AVX2 one.

We still have to run it with 399 and 401 particles. With 4 lanes, 399 is 99
full racks and 3 left over, and 401 is 100 and 1. With 8 lanes that's 49 and
7, then 50 and 1. With 16 it's 24 and 15, then 25 and 1.
