# SoA proof assembly reporter

This directory holds the build and disassembly scripts for the [SoA machine-contract proof](../README.md). `run.sh` compiles the C, Rust and Kambr cases from a manifest across SSE2, AVX2 and AVX-512, disassembles the resulting object files, and writes `report.json`, `report.tsv` and `report.txt` alongside the raw build and disassembly artefacts.

The JSON report records the host, compiler, binutils, profile flags and manifest hash. Paths in the tab-separated manifest are relative to the manifest itself. The first two cases in [`../cases.tsv`](../cases.tsv) compare scalar C and SSE2 intrinsics.

```tsv
name	logical_case	language	source	symbol	kind	profiles	expect	compile_args	build_command	object
c-scalar	advance-x	c	c/scalar.c	advance_x_scalar	autovectorized	sse2,avx2,avx512	pass	-ffp-contract=off
c-sse2	advance-x	c	c/sse2.c	advance_x_sse2	intrinsics	sse2	pass	-ffp-contract=off
```

The only required columns are name, language, and either source, object, or `build_command`. You can also use the aliases lang, src, function, command, and obj. You can use `{profile}`, `{source}`, `{object}`, `{root}`, and `{out}` in the build commands and object paths. The build commands are tokenized like a shell command but are run directly, so no pipes or redirections are allowed. If you need to run a multi-stage build, you will need to write a wrapper script.

```console
./tools/run.sh
./tools/run.sh --profile avx2 --out /tmp/soa-report
CC=clang-20 RUSTC=rustc OBJDUMP=objdump ./tools/run.sh
```

The report deliberately avoids fragile "better assembly" scores. Things like register widths, opcodes, calls, branch direction, stack operands, and sizes of ELF symbols are straightforward observations. The spill and scalar-cleanup fields are explicitly noted as conservative evidence because they require data-flow/control-flow analysis to prove. Source duplication is also noted as lexical rather than semantic.
