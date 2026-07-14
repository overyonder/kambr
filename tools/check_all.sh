#!/usr/bin/env bash

set -euo pipefail

project_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${project_root}"

check_website=true
case "$#:$*" in
  0:) ;;
  1:--compiler-only) check_website=false ;;
  *) echo 'usage: tools/check_all.sh [--compiler-only]' >&2; exit 2 ;;
esac

run() {
  echo "== $1"
  shift
  "$@"
}

run "build" dune build -j "${KAMBR_BUILD_JOBS:-1}"
run "capabilities" bash test/capability_profile_test.sh
if "$check_website"; then
  run "version numbers" bash tools/check_version.sh
else
  run "version numbers" bash tools/check_version.sh --compiler-only
fi
run "language tests" bash test/conformance_test.sh
run "documentation examples" bash tools/check_documentation_examples.sh
run "unit tests" dune runtest -j "${KAMBR_BUILD_JOBS:-1}" --force
run "native objects" dune build -j "${KAMBR_BUILD_JOBS:-1}" @runtest-native --force
run "WebAssembly objects" dune build -j "${KAMBR_BUILD_JOBS:-1}" @runtest-wasm --force
run "target profiles" bash test/target_profile_test.sh
run "AVX2" bash test/native_backend_test.sh
run "every target against the interpreter" bash test/native_runtime_test.sh
run "NEON" bash test/neon_backend_test.sh
run "extract, insert and shuffle" bash test/native_lane_transfer_test.sh
run "32-bit integers" bash test/native_integer_rack_test.sh
run "conversions" bash test/native_conversion_test.sh
run "whole programs in WebAssembly" bash test/program_test.sh
run "calling runs from C" bash test/abi_test.sh
run "native programs" bash test/native_program_test.sh
run "x86 view runs" bash test/native_view_test.sh
run "AVX2 and AVX-512 stack runs" bash test/native_stream_test.sh
run "safe roots demo" bash demo/safe-root/run.sh
run "Tree-sitter grammar" bash test/parser_differential.sh
if "$check_website"; then
  run "website" bash tools/check_website.sh
fi
