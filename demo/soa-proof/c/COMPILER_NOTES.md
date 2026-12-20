# What the C compilers do

We used Clang 21.1.8 and GCC 15.2.0 on x86-64. There's no fast maths, no
vector maths library and no contraction:

```sh
COMMON="-std=c11 -O3 -Wall -Wextra -Wpedantic -Werror -ffp-contract=off"
clang $COMMON -mavx2 -c reject_register_pressure_avx2.c
clang $COMMON -c reject_sin.c
gcc $COMMON -mavx2 -c reject_register_pressure_avx2.c
gcc $COMMON -c reject_sin.c
```

The particle loops round once after the multiply and again after the add.
Kambr only rounds once. If you want C to do the same, turn contraction back on
or call `_mm256_fmadd_ps`.

You can write the new positions over the old ones, or over the velocities, or
somewhere else altogether. What you can't do is give it an output that
overlaps an input by half. The SIMD versions read both inputs before they
write anything, and so does Kambr. `selftest.c` tries all three with every
count from 0 to 417. We had to leave `restrict` off to allow this, and when we
looked at the assembly it hadn't made any difference to either compiler.

**`reject_register_pressure_avx2`.** This is the one that adds `a + b` nine
times. Both compilers spot it, do one `vaddps` and use the answer nine times,
so there's no need to spill anything. The other additions stay in the order we
wrote them.

**`sin_array_scalar`.** You get calls to `sinf` from both. GCC makes one each
time round the loop. Clang has unrolled it, so there are four in a row.

**`pressure_sum_avx2`.** Here there are 24 running totals and only 16
registers to keep them in. Clang spills the ones that don't fit. GCC doesn't
even try, and does all its adding in memory.