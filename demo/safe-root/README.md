# Safe roots over a million floats

This benchmark compares a Kambr AVX2 stack run with three C implementations of
the same calculation on a million floats. One C build uses scalar
instructions, one lets the compiler vectorise the loop and one uses AVX2
intrinsics.

`safe_root.kambr` declares a `Samples` pack, a `safe_root` comb and a `roots`
run over an `f32` column. The C loop in `safe_root.c` makes the same choice
for each value. It takes the square root of a non-negative input and returns
zero otherwise.

Both of these commands go into the development shell by themselves. The first
builds the compiler and the second builds and times all four programs.

```sh
nix develop --command dune build -j 1 src/bin/main.exe
nix develop --command bash demo/safe-root/run.sh
```

Kambr compiles the whole loop for AVX2, and it goes through the floats eight
at a time. A million of them make 125,000 full racks with none left over. That
wouldn't tell us whether the end of the loop works, so there's another test
with 1,000,003, and the last rack in that has only three. The generated C, the
objects, the disassemblies and `timings.tsv` all go in `.build/safe-root/`.

There's a C program, separate from the rest, whose job is to find a wrong
answer. It tries negative zero, the infinities and NaN in among ordinary
numbers. It tries every length from 0 to 65, and puts the end of each array
right against a page of memory that nobody may touch, so that reading one
float too many is a crash. Then it compares all four kernels bit by bit. They
agree, and they still agree when the output is written over the input.

An ordinary C comparison may raise `FE_INVALID` if it meets a quiet NaN. Kambr
and the intrinsics don't. There's also a test with two columns, one of them a
column of bytes that nothing reads, and a single record left over at the end.
We run it as native code and in Kambr's interpreter, and they have to give the
same answer.

The million floats for the timings are made up by xorshift32, starting from
the seed `0x31415926`. That way you get the same ones we did. About half of
them are negative. All four kernels work on the same numbers and they take
turns at going first. Each one gets four goes to warm up and then 31 that
count, and each of those is the average of four passes. Link-time optimisation
is off.

The normal C build uses GCC with
`-O3 -mavx2 -ffp-contract=off -fno-fast-math -fno-math-errno`, which leaves
the autovectoriser on. The scalar build adds `-fno-tree-vectorize`.
`safe_root_avx2.c` is written with eight-lane AVX2 intrinsics, and uses masked
loads and stores for the tail. The fourth is the Kambr stack run. The report
has every sample, the flags, the GCC version and the processor.

We ran this on 5 October on a Ryzen 7 5800X3D with GCC 14.3. It was busy with
other work on all 16 threads (load average 15), and all four programs had to
put up with that, so compare the rows with each other and don't read much into
the times themselves. Each is the median for one pass over a million floats.
All 31 timings are in [measurement-20261005.tsv](measurement-20261005.tsv). It
was still called Rake in October, so that's the name you'll see in there.

| Kernel | Milliseconds |
| --- | ---: |
| C, vectoriser disabled | 4.00 |
| C, automatic vectorisation | 0.147 |
| C, AVX2 intrinsics | 0.146 |
| Kambr, verified AVX2 stack run | 0.147 |

There's hardly anything between the three vector versions. Kambr also verifies
the vector instructions it picked, and then the whole run.

## Rejection and algorithm change

The script also compiles the sine loop from `demo/soa-proof`. GCC compiles it
by calling `sinf` for each float. Kambr stops with
`call to 'sin' is not supported by native scratch lowering`.

`bounded_sine.c` and `bounded_sine.kambr` use a ninth-degree polynomial
instead, which works for angles from -0.5 to 0.5 radians. GCC vectorises it
and Kambr compiles it for AVX2. We checked both against `sinf` at 8,000 evenly
spaced angles, and the largest error was `2.98023224e-8`. The script saves
that in `bounded-sine.tsv`.
