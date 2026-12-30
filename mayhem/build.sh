#!/usr/bin/env bash
#
# mayhem/build.sh — build this repo's fuzz harness(es). EDIT per repo.
#
# Runs inside the commit image (mayhem/Dockerfile) as `mayhem` in /mayhem. The base image
# (ghcr.io/savantenvs/base) already exports the build contract — use these, don't redefine:
#   CC, CXX             stock clang / clang++
#   LIB_FUZZING_ENGINE  -fsanitize=fuzzer   (link into each harness that has a LLVMFuzzer entry)
#   SANITIZER_FLAGS     -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer
#                       (ASan + UBSan, both set to HALT — so Mayhem catches memory AND UB defects)
#   DEBUG_FLAGS         -g -gdwarf-3   (DWARF debug info — always on for fuzz/standalone builds,
#                       independent of the sanitizer off-switch; DWARF version must be < 4)
#   RUST_DEBUG_FLAGS    -C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3
#                       (thread through RUSTFLAGS on every cargo-fuzz build)
#   GO_DEBUG_FLAGS      -gcflags=all=-N -l
#                       (thread through go build / go-fuzz-build so the linked ELF keeps symbols)
#   SRC                 /mayhem (the repo source)
#
# Contract: build EVERYTHING here — one runnable binary per fuzz harness, AND the project's test
# suite (so mayhem/test.sh only has to RUN it, never compile). Keep it ADDITIVE (build upstream as
# upstream documents; don't edit upstream files). IMPORTANT: build the PROJECT ITSELF with
# $SANITIZER_FLAGS and $DEBUG_FLAGS (not just the harness) so the fuzzed code is instrumented
# AND carries DWARF < 4 symbols — otherwise ASan/UBSan only see the harness, not the library
# you're trying to find bugs in, and backtraces won't resolve project source lines. Build the TEST
# suite with the project's NORMAL flags (a clean, independent build) so test.sh stays an honest
# functional oracle and won't false-fail on benign UB. Leave the test binary/runner where test.sh
# expects it.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' (empty) — it must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

# Build knobs come from the ENVIRONMENT (overridable), with sane defaults — no if-statements,
# just parameter-expansion fallbacks. Default sanitizers are the base's ASan+UBSan (halting); override
# per build via the Dockerfile's `--build-arg SANITIZER_FLAGS="..."`.
# NB: SANITIZER_FLAGS uses `=` (no colon) on purpose — `=` only fills when the var is UNSET, so an
# explicit EMPTY value (`--build-arg SANITIZER_FLAGS=`) is honored and builds with NO sanitizers
# (useful when you want the program's natural crash / full backtrace, not an ASan report). The other
# knobs use `:=` (default on empty too). MAYHEM_JOBS sets build parallelism (falls back to nproc).
: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
# DEBUG_FLAGS carries DWARF debug info INDEPENDENTLY of the sanitizer off-switch (so an empty
# SANITIZER_FLAGS still yields DWARF symbols). DWARF MUST be < 4 (Mayhem triage can't read >=4); clang-19's
# plain `-g` emits DWARF-5, so `-gdwarf-3` is explicit. Apply $DEBUG_FLAGS to the fuzz/harness/standalone
# builds (NOT the test/oracle build). Rust/Go carry the same intent via their language flags below.
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${RUST_DEBUG_FLAGS:=-C debuginfo=2 -C force-frame-pointers=yes -C llvm-args=-gdwarf-3}"
: "${GO_DEBUG_FLAGS:=-gcflags=all=-N -l}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(n=$(nproc); echo $(( n > 8 ? 8 : n )))}"   # capped: sanitized C++ TUs are memory-heavy (12g verify cap)
# COVERAGE_FLAGS: empty by default → no effect on the normal oracle build. Set it via the Dockerfile's
# `--build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping"` to instrument the TEST
# build for source-coverage measurement (how much of the project the test suite actually exercises —
# a quality signal for the oracle; complements the anti-reward-hack sabotage check). APPEND it to the
# test build's compile+link flags in step 3 (NOT the fuzz build); after `test.sh` runs, merge with
# `llvm-profdata` and report with `llvm-cov`. Empty value is honored (`=`, not `:=`).
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS RUST_DEBUG_FLAGS GO_DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# NOTE: upstream's CMake adds -march=native (or -mavx512dq) from the BUILD host's cpuinfo, which would
# make the binaries unportable to the Mayhem workers. GITHUB_ACTIONS=true is upstream's own switch
# that skips the arch flags (CMakeLists.txt, "Running on GitHub Actions runner").
# The upstream gtest build (step 4) uses the pre-fetched googletest from the image and a dummy data dir.
COMMON_CMAKE=(-G Ninja -DFLS_ENABLE_INSTALL=OFF -DFLS_BUILD_TESTING=OFF -DFLS_ENABLE_DATA=OFF)

# UBSan `alignment` and `nonnull-attribute` are relaxed (only those checks; ASan and the rest of UBSan stay halting): the decoders
# load uint64_t/double/len_t straight out of the file buffer at unaligned offsets, even for files the
# library wrote itself (fastlanes_gen_unffor.cpp:9249, decoding_operator.cpp:99, cross_rle_operator.cpp:171).
# That is benign on x86 and would make every input, valid seeds included, abort. nonnull-attribute:
# attribute.cpp:451 memcpy(vec.data(), "".data(), 0) on every empty CSV/JSON string field (a zero-length copy).
SAN_RELAX="-fno-sanitize=alignment,nonnull-attribute"

# SanCov instrumentation for the library itself (the harness links the engine; without this only the
# harness would report edges). Library objects only; the test/oracle build has none.
FUZZ_COV="-fsanitize=fuzzer-no-link"

# 1) Sanitized + DWARF-3 static library for the fuzz harnesses (asserts stay on: no NDEBUG).
GITHUB_ACTIONS=true cmake -S "$SRC" -B "$SRC/fuzz-build" "${COMMON_CMAKE[@]}" \
    -DCMAKE_C_FLAGS="$SANITIZER_FLAGS $SAN_RELAX $FUZZ_COV $DEBUG_FLAGS -O1 -Wno-pass-failed" \
    -DCMAKE_CXX_FLAGS="$SANITIZER_FLAGS $SAN_RELAX $FUZZ_COV $DEBUG_FLAGS -O1 -Wno-pass-failed"
cmake --build "$SRC/fuzz-build" -j"$MAYHEM_JOBS" --target FastLanes

# 2) Harnesses: fuzzer binary + standalone reproducer, both with leak detection off.
LIB="$SRC/fuzz-build/src/libFastLanes.a"
HDEFS=(-std=c++20 -DFLS_STATIC -DNOMINMAX -DALP_N_VECTORS_PER_ROWGROUP=64 -I"$SRC/src/include" -I"$SRC/mayhem")
$CXX $SANITIZER_FLAGS $SAN_RELAX $DEBUG_FLAGS -O1 -c "$SRC/mayhem/lsan_off.cc" -o /tmp/lsan_off.o
$CC  $SANITIZER_FLAGS $SAN_RELAX $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o /tmp/standalone_main.o
for h in fuzz_parse_csv fuzz_read_fls fuzz_read_json; do
  $CXX $SANITIZER_FLAGS $SAN_RELAX $DEBUG_FLAGS -O1 "${HDEFS[@]}" $LIB_FUZZING_ENGINE "$SRC/mayhem/$h.cpp" /tmp/lsan_off.o "$LIB" -o "$SRC/$h"
  $CXX $SANITIZER_FLAGS $SAN_RELAX $DEBUG_FLAGS -O1 "${HDEFS[@]}" "$SRC/mayhem/$h.cpp" /tmp/standalone_main.o /tmp/lsan_off.o "$LIB" -o "$SRC/$h-standalone"
done

# 3) Functional oracle with the project's NORMAL flags (separate clean build; no sanitizers).
GITHUB_ACTIONS=true cmake -S "$SRC" -B "$SRC/test-build" "${COMMON_CMAKE[@]}" \
    -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS -Wno-pass-failed" -DCMAKE_C_FLAGS="$COVERAGE_FLAGS"
cmake --build "$SRC/test-build" -j"$MAYHEM_JOBS" --target FastLanes
$CXX -O1 $COVERAGE_FLAGS "${HDEFS[@]}" "$SRC/mayhem/oracle.cpp" "$SRC/test-build/src/libFastLanes.a" -o "$SRC/test-build/fls_oracle"

# 4) Upstream's gtest suites (unit, primitive, and the data-free reader cases), project's NORMAL flags, no fuzz sanitizers
#    (upstream's fls_enable_sanitizers still applies its own to the test binaries). Offline: googletest comes from
#    the image's deps cache; FASTLANES_DATA_DIR points at an empty dir so configure doesn't fetch FastLanes_Data
#    (the data-dependent dataset_tests are not built).
GT_SRC=/opt/toolchains/deps/googletest-1.18.0/src
mkdir -p "$SRC/gtest-build/empty-data"
FASTLANES_DATA_DIR="$SRC/gtest-build/empty-data" GITHUB_ACTIONS=true cmake -S "$SRC" -B "$SRC/gtest-build" -G Ninja \
    -DFLS_ENABLE_INSTALL=OFF -DFLS_BUILD_TESTING=ON -DFLS_ENABLE_DATA=OFF \
    -DFETCHCONTENT_SOURCE_DIR_GOOGLETEST="$GT_SRC" -DFETCHCONTENT_FULLY_DISCONNECTED=ON \
    -DCMAKE_CXX_FLAGS="$COVERAGE_FLAGS -Wno-pass-failed" -DCMAKE_C_FLAGS="$COVERAGE_FLAGS"
cmake --build "$SRC/gtest-build" -j"$MAYHEM_JOBS" --target unit_test primitive_test fls_reader_tests
# Not built: expression_tests (test_*) and the dataset/quick_fuzz tests read FastLanes_Data / data/generated
# files that are absent offline; fls_reader_tests is built but only its verify_* cases run (the rest read data).
