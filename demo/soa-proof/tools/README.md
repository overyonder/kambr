# Assembly report

`run.sh` compiles the C, Rust and Kambr versions in the
[comparison](../README.md) for SSE2, AVX2 and AVX-512, disassembles them, and
writes `report.txt`, `report.json` and `report.tsv`.

It reads the list of what to build from [`../cases.tsv`](../cases.tsv). Paths
are relative to that file. These are the first two:

```tsv
name	logical_case	language	source	symbol	kind	profiles	expect	compile_args	build_command	object
c-scalar	advance-x	c	c/scalar.c	advance_x_scalar	autovectorized	sse2,avx2,avx512	pass	-ffp-contract=off
c-sse2	advance-x	c	c/sse2.c	advance_x_sse2	intrinsics	sse2	pass	-ffp-contract=off
```

Each row needs a `name`, a `language`, and a `source`, `object` or
`build_command`. Build commands and object paths can use `{profile}`,
`{source}`, `{object}`, `{root}` and `{out}`. Commands run directly and not
through a shell, so pipes and redirects don't work. Put those in a script and
call that.

```console
./tools/run.sh
./tools/run.sh --profile avx2 --out /tmp/soa-report
CC=clang-20 RUSTC=rustc OBJDUMP=objdump ./tools/run.sh
```

The report counts register widths, instructions, calls, branches, stack
accesses and the size of each function. It can only guess at spills, from
vector instructions that touch the stack, and at scalar clean-up loops, from
scalar floats next to a loop. Repeated source is counted by comparing the
text.
