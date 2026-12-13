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

# Two GoogleTest runners, both built by mayhem/build.sh with normal flags; they assert parsed and
# computed values, so a neutered program fails them.
#  * kodi-utils-tests: upstream's unit tests for the standalone fuzzed sources (HttpParser, JSON
#    variant parser/writer, CVariant, HEVC SEI, NAL units, ITU-T T.35, bit reader, FTPParse, URIParser).
#  * kodi-test: upstream's whole suite (tools/buildsteps/*/run-tests), including the Blu-ray/MPLS and
#    TagLib tests behind the mpls and taglib targets. Left out, by name:
#      - xbmc/test/TestDateTime.cpp (not linked, see build.sh): needs the Python add-on API.
#      - TestNetwork.IcmpPing: pings 127.0.0.1 over an ICMP socket, which the unprivileged build
#        user is not allowed to open in the container.
#      - TestCaptureConvert.PQRampHonorsMasteringPeak: asserts a tone-mapping difference that
#        Debian's system libswscale (the FFmpeg the core links here, instead of Kodi's internal
#        FFmpeg build) does not produce (149 vs 149).
EXCLUDE="TestNetwork.IcmpPing:TestCaptureConvert.PQRampHonorsMasteringPeak"
P=0; F=0; S=0
run_gtest() {  # run_gtest <dir> <runner> [gtest args...]: adds its counts to P/F/S
  local dir="$1" runner="$2"; shift 2
  local XML="${TMPDIR:-/tmp}/$(basename "$runner").$$.xml" rc tests failures errors skipped failed passed
  if [ ! -x "$runner" ]; then
    echo "test runner $runner missing — mayhem/build.sh must build it" >&2
    F=$(( F + 1 )); return
  fi
  (cd "$dir" && "$runner" --gtest_output="xml:$XML" "$@")
  rc=$?
  if [ -f "$XML" ]; then
    tests=$(grep -m1 -o '<testsuites [^>]*' "$XML" | grep -o ' tests="[0-9]*"' | grep -o '[0-9]*')
    failures=$(grep -m1 -o '<testsuites [^>]*' "$XML" | grep -o ' failures="[0-9]*"' | grep -o '[0-9]*')
    errors=$(grep -m1 -o '<testsuites [^>]*' "$XML" | grep -o ' errors="[0-9]*"' | grep -o '[0-9]*')
    skipped=$(grep -c '<skipped' "$XML" || true)
    rm -f "$XML"
  else
    tests=0; failures=1; errors=0; skipped=0
  fi
  failed=$(( ${failures:-0} + ${errors:-0} ))
  [ "$rc" -ne 0 ] && [ "$failed" -eq 0 ] && failed=1
  passed=$(( ${tests:-0} - failed - ${skipped:-0} ))
  [ "$passed" -lt 0 ] && passed=0
  P=$(( P + passed )); F=$(( F + failed )); S=$(( S + ${skipped:-0} ))
}
run_gtest "$SRC" "$SRC/build-mayhem/kodi-utils-tests"
run_gtest "$SRC/build-mayhem/core-test" "$SRC/build-mayhem/core-test/kodi-test" --gtest_filter="-$EXCLUDE"
emit_ctrf "gtest" "$P" "$F" "$S"
