# Kambr build system
# =================
#
# The production backend owns lowering, instruction selection, register
# allocation, and textual assembly. GNU as encodes the text, and GNU objdump
# verifies the resulting object.

.PHONY: default all compiler avx test parser-test demo-check release-check clean help

PROJECT_DIR := $(shell pwd)
BUILD_DIR := $(PROJECT_DIR)/_build/default/src/bin
OUT_DIR := $(PROJECT_DIR)/out

KAMBR := $(BUILD_DIR)/main.exe
AVX2_SRC := $(PROJECT_DIR)/test/native/identity.kambr
AVX2_OBJ := $(OUT_DIR)/lib/native-identity-avx2.o

default: compiler avx

all: compiler avx

help:
	@echo "Kambr build system"
	@echo ""
	@echo "Build:"
	@echo "  make              Build the compiler and verified AVX2 object"
	@echo "  make all          Build the compiler and verified AVX2 object"
	@echo "  make compiler     Build and install kambrc under out/bin"
	@echo "  make avx          Build the Kambr-owned x86-avx2 object"
	@echo "  make test         Run the default conformance suite"
	@echo "  make parser-test  Compare compiler and Tree-sitter parsers"
	@echo "  make demo-check   Run the C/Rust/Kambr SoA proof harness"
	@echo "  make release-check Run the complete release gate"
	@echo "  make clean        Remove build artifacts"

compiler:
	@echo "Building Kambr compiler"
	@dune build
	@mkdir -p $(OUT_DIR)/bin
	@install -m 755 $(KAMBR) $(OUT_DIR)/bin/kambrc
	@echo "  -> out/bin/kambrc"

avx: compiler
	@echo "Building and verifying Kambr-owned AVX2 object"
	@mkdir -p $(OUT_DIR)/lib
	@$(KAMBR) --verify-native --target x86-avx2 \
	  -o $(AVX2_OBJ) $(AVX2_SRC)
	@echo "  -> out/lib/native-identity-avx2.o"

test: compiler
	@echo "Running default conformance suite"
	@KAMBRC=$(KAMBR) bash test/run_tests.sh

parser-test: compiler
	@bash test/parser_differential.sh

demo-check:
	@bash demo/soa-proof/run_demo.sh

release-check:
	@bash tools/release_gate.sh

clean:
	@rm -rf $(OUT_DIR)
	@dune clean
