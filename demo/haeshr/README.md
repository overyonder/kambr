# Four checksums in one pass

[haeshr.kambr](haeshr.kambr) computes CRC-32 (IEEE), MD5, SHA-1 and SHA-256 in one pass. The benchmark compiles the same program twice to measure how the x86 instruction order affects CPU time (`--schedule source` and `--schedule balanced`). You can also compare both builds with [Hæshr](https://github.com/overyonder/haeshr) in Odin.

The whole calculation lives in Kambr, including padding and output formatting. [The Odin driver](benchmark.odin) supplies the input, checks every digest against Odin’s standard library and measures thread CPU time.

From the repository root, in the development shell, run

```sh
dune build
demo/haeshr/run.sh
```

Use a Linux x86-64 CPU with SHA, SSSE3, PCLMULQDQ and BMI1. The
script requests those features explicitly on the four-lane
`x86-sse2` profile. To use an installed compiler, set `KAMBRC` to
its path. To include the Odin package, set `HAESHR_DIR` to the path of a checkout named
`haeshr`. Current versions of Hæshr use the balanced Kambr loop on supported
CPUs. To reproduce the original comparison, use [the earlier Odin implementation](https://github.com/overyonder/haeshr/tree/d86856cb56492b28fb561cb32ea1b4d9278f2221).

## What changes between runs

Each call to `compress` works on up to 32 KiB. Each loop iteration
handles 64 bytes of one file. The four lanes hold words from that
block. The SHA calculations and CRC folding use vector registers.
MD5 uses ordinary integer registers inside a `slow` block.

The script builds the same source with `--schedule source` and
`--schedule balanced` and verifies each object. It disassembles
`compress` and compares the instructions, including their operands
and repetitions. The two lists must differ in order and match
when sorted.

## What the driver measures

The driver checks unaligned slices of lengths 0 through 1,023
and lengths either side of 32, 64 and 96 KiB, including the
boundaries. It then rotates the implementations over the same
64 MiB buffer for one warm-up and 21 timed runs each. The output
is median thread CPU time. The driver checks all 72 bytes against
the Odin standard library outside every timed interval.

You can also pass files of up to 64 MiB each. For example, to hash
the input bytes of the [edit distance benchmark](../levenshtein/README.md),
including whitespace, run

```sh
demo/haeshr/run.sh /path/to/levenshtein/{levenshtein-words.txt,input.txt}
```

The driver reads the file before timing. For a small file it uses
up to 512 separate copies that fit in 64 MiB, checking the digests
for every copy. It reports median CPU time per file over 35 batches.

`demo/haeshr/run.sh --check` skips timing and also compares the
interpreter with the native code on a multi-block state.
See [the measurements](../../docs/COMPARISONS.md#four-checksums-in-one-pass)
and [how the scheduler works](../../docs/BACKEND.md#scheduling-x86-view-runs).
