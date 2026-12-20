# SoA proof assembly reporter

`run.sh` compiles all the manifest cases (for SSE2, AVX2, and AVX-512) and then disassembles the resulting object files. It generates `report.json`, `report.tsv`, and `report.txt`. It also leaves the raw disassembled and compiled files next to the reports. The JSON file includes the host, compiler, binutils, profile flags, and the hash of the manifest.

The manifest file defaults to `../cases.tsv` but paths within the manifest file are relative to the manifest. It is tab separated. A simple example would look like:

```tsv
name	logical_case	language	source	symbol	kind	profiles	expect	compile_args	build_command	object
c-auto	particles	c	c/auto.c	update_particles	auto	sse2,avx2,avx512	pass			
rust-auto	particles	rust	rust/auto.rs	update_particles	auto	sse2,avx2,avx512	pass			
kambr	particles	kambr	kambr/particles.kambr	update_particles	native	sse2,avx2,avx512	pass		kambrc --profile {profile} --emit-object {object} {source}	""
```

The only required columns are name, language, and either source, object, or `build_command`. You can also use the aliases lang, src, function, command, and obj. You can use `{profile}`, `{source}`, `{object}`, `{root}`, and `{out}` in the build commands and object paths. The build commands are tokenized like a shell command but are run directly, so no pipes or redirections are allowed. If you need to run a multi-stage build, you will need to write a wrapper script.

```console
./tools/run.sh
./tools/run.sh --profile avx2 --out /tmp/soa-report
CC=clang-20 RUSTC=rustc OBJDUMP=objdump ./tools/run.sh
```

The report deliberately avoids fragile "better assembly" scores. Things like register widths, opcodes, calls, branch direction, stack operands, and sizes of ELF symbols are straightforward observations. The spill and scalar-cleanup fields are explicitly noted as conservative evidence because they require data-flow/control-flow analysis to prove. Source duplication is also noted as lexical rather than semantic.
