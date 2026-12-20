.PHONY: all compiler avx test parser-test demo clean

PROJECT_DIR := $(shell pwd)
BUILD_DIR := $(PROJECT_DIR)/_build/default/src/bin
OUT_DIR := $(PROJECT_DIR)/out

KAMBR := $(BUILD_DIR)/main.exe
AVX2_SRC := $(PROJECT_DIR)/test/native/identity.kambr
AVX2_OBJ := $(OUT_DIR)/lib/native-identity-avx2.o

all: compiler avx

compiler:
	dune build
	mkdir -p $(OUT_DIR)/bin
	install -m 755 $(KAMBR) $(OUT_DIR)/bin/kambrc

avx: compiler
	mkdir -p $(OUT_DIR)/lib
	$(KAMBR) --verify-native --target x86-avx2 \
	  -o $(AVX2_OBJ) $(AVX2_SRC)

test: compiler
	KAMBRC=$(KAMBR) bash test/run_tests.sh

parser-test: compiler
	bash test/parser_differential.sh

demo:
	bash demo/soa-proof/run_demo.sh

clean:
	rm -rf $(OUT_DIR)
	dune clean
