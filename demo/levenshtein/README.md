# Levenshtein distance

[distance.kambr](distance.kambr) computes unit-cost edit distance between
two byte strings using AVX2. It uses the Wagner–Fischer recurrence
from [the language benchmark](https://github.com/bddicken/languages/tree/main/levenshtein). The benchmark runs Kambr and the C reference implementation on the same word lists.

The usual row calculation depends on the cell immediately to the
left. Walking along an anti-diagonal puts independent cells in the
same rack. In place of distance, store `row + column - distance`.
A move from above or from the left keeps the score. A diagonal move
adds two for a match or one for a substitution. The highest score
gives the shortest edit distance.

Two racks cover 32 rows at a time. The last row feeds the next
band. Two score buffers and a padded copy of the shorter string
take space proportional to the shorter length. Its length must
be at most 16,383 so that twice the length fits in a signed
16-bit lane.

## Running the comparison

From the compiler's development shell, with a local checkout
of [languages](https://github.com/bddicken/languages), run

```sh
dune build
demo/levenshtein/run.sh /path/to/languages/levenshtein
```

The script links the benchmark's C distance function and compares
every result in order after each run. To include the scalar and SIMD versions in
Mk, put `mk` on your path and pass a local copy of
[Rezo Bolkvadze's source](https://pastebin.com/8mRh8GDp) as a second
argument. We used Mk 0.14.1 in release mode for the host CPU.

For the full table put Odin, Zig, Rust and Cargo on your path too.
The drivers call each implementation's distance function on the
same pairs. We used GCC 16.2, Odin dev-2026-12, Zig 0.15.2 and Rust
1.99.1 with native CPU optimisation.

```sh
demo/levenshtein/run.sh --all /path/to/languages/levenshtein comparison.mk
```

The 72 words in `levenshtein-words.txt` give 2,556 unordered pairs.
The 88 words in `input.txt` give 7,656 ordered pairs after excluding
each word's distance from itself. The driver rotates the order of
the implementations over seven rounds. Each round includes one
warm-up followed by three timed runs. It reports the median of
those 21 elapsed times per implementation. The clock starts
before allocating the result array and stops after filling it.

[Compare the timings](../../docs/COMPARISONS.md#levenshtein-distance).
