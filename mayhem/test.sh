#!/usr/bin/env bash
#
# mayhem/test.sh — RUN this repo's OWN functional test suite (already built by mayhem/build.sh).
# exit 0 = pass. EDIT per repo. PATCH-grade oracle: after an agent patches the source, the grader
# rebuilds (build.sh) then runs this. DELETE this file if the repo has no meaningful tests.
#
# IMPORTANT:
#  * Must assert BEHAVIOR/OUTPUT, not just exit status. The oracle has to check asserted values /
#    golden-output diffs / known-answer results — so a PATCH that "fixes" a bug by making the program
#    exit(0) (or any no-op) FAILS here. Running inputs and checking only "exit 0 / didn't crash" is
#    NOT a functional test (it's trivially reward-hackable) — use the project's real assertion suite.
#  * Do NOT build here — mayhem/build.sh already compiled the test suite (with the project's normal
#    flags). This script only RUNS the pre-built tests and reports counts. If the test runner is
#    missing, that's a build.sh bug — fail loudly rather than silently rebuilding.
#  * REQUIRED OUTPUT — a CTRF (https://ctrf.io) summary so Mayhem/the PATCH grader reads the counts:
#      - writes a CTRF JSON report to ${CTRF_REPORT:-$SRC/ctrf-report.json}, and
#      - prints a one-line `CTRF {...}` marker to stdout (same JSON, compact).
#    Only `results.summary` (with tests/passed/failed/pending/skipped/other) is required.
#    Use the emit_ctrf helper below; it computes tests = passed+failed+skipped and sets the exit
#    code (0 iff failed==0). Map your framework's output to passed/failed/skipped.
set -uo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH
: "${MAYHEM_JOBS:=$(nproc)}"   # build parallelism; env-overridable, falls back to nproc (use -j"$MAYHEM_JOBS")
cd "$SRC"

# emit_ctrf <tool> <passed> <failed> [skipped] [pending] [other]
# Writes a CTRF report (file + stdout `CTRF {...}` marker) and returns non-zero iff failed>0.
emit_ctrf() {
  local tool="$1" passed="$2" failed="$3" skipped="${4:-0}" pending="${5:-0}" other="${6:-0}"
  local tests=$(( passed + failed + skipped + pending + other ))
  cat > "${CTRF_REPORT:-$SRC/ctrf-report.json}" <<JSON
{
  "results": {
    "tool": { "name": "$tool" },
    "summary": {
      "tests": $tests,
      "passed": $passed,
      "failed": $failed,
      "pending": $pending,
      "skipped": $skipped,
      "other": $other
    }
  }
}
JSON
  printf 'CTRF {"results":{"tool":{"name":"%s"},"summary":{"tests":%d,"passed":%d,"failed":%d,"pending":%d,"skipped":%d,"other":%d}}}\n' \
    "$tool" "$tests" "$passed" "$failed" "$pending" "$skipped" "$other"
  [ "$failed" -eq 0 ]
}

# Two suites, both pre-built by mayhem/build.sh with normal (non-fuzz) flags:
#  1. upstream's gtest suites that need no data files: unit_test (97), primitive_test (9) and the
#     fls_reader_tests `verify_*` cases (6, they build their own .fls files). NOT run, because they read
#     FastLanes_Data / data/generated, which is not available offline: expression_tests (test_*), the other
#     fls_reader_tests cases, dataset_tests, quick_fuzz_tests.
#  2. mayhem/oracle.cpp: 5 known-input -> known-output round-trip checks through the public API.
# Counts come only from lines the programs actually print, and each suite must run its expected number.
T="$SRC/gtest-build/test/src"
passed=0; failed=0; skipped=0

run_gtest() {  # name dir binary expected [gtest args...]
  local name="$1" dir="$2" bin="$3" expected="$4"; shift 4
  [ -x "$dir/$bin" ] || { echo "missing $dir/$bin (mayhem/build.sh should have built it)" >&2; emit_ctrf "gtest+fls-oracle" 0 1 0; exit 1; }
  local o rc p f s
  o="$(cd "$dir" && "./$bin" "$@" 2>&1)"; rc=$?
  printf '%s\n' "$o" | tail -n 15
  p=$(printf '%s\n' "$o" | grep -c '^\[       OK \]')
  f=$(printf '%s\n' "$o" | grep -c '^\[  FAILED  \] .* (')
  s=$(printf '%s\n' "$o" | grep -c '^\[  SKIPPED \] .* (')
  if [ "$rc" -ne 0 ] || [ $(( p + f + s )) -ne "$expected" ]; then
    echo "$name: rc=$rc, saw $(( p + f + s )) results, expected $expected" >&2
    [ "$f" -gt 0 ] || f=1
  fi
  passed=$(( passed + p )); failed=$(( failed + f )); skipped=$(( skipped + s ))
}
run_gtest unit_test      "$T/unit_tests"       unit_test          97
run_gtest primitive_test "$T/primitive_tests"  primitive_test      9
run_gtest fls_reader     "$T/fls_reader_tests" fls_reader_tests    6 --gtest_filter='*verify_*'

ORACLE="$SRC/test-build/fls_oracle"
EXPECTED=5
[ -x "$ORACLE" ] || { echo "missing $ORACLE (mayhem/build.sh should have built it)" >&2; emit_ctrf "gtest+fls-oracle" 0 1 0; exit 1; }
out="$("$ORACLE" 2>&1)"; rc=$?
printf '%s\n' "$out"
p=$(printf '%s\n' "$out" | grep -c '^PASS ')
f=$(printf '%s\n' "$out" | grep -c '^FAIL ')
if [ "$rc" -ne 0 ] || [ $(( p + f )) -ne "$EXPECTED" ]; then
  [ "$f" -gt 0 ] || f=1
fi
passed=$(( passed + p )); failed=$(( failed + f ))
emit_ctrf "gtest+fls-oracle" "$passed" "$failed" "$skipped"
