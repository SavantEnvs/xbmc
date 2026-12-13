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
: "${MAYHEM_JOBS:=$(nproc)}"
# COVERAGE_FLAGS: empty by default → no effect on the normal oracle build. Set it via the Dockerfile's
# `--build-arg COVERAGE_FLAGS="-fprofile-instr-generate -fcoverage-mapping"` to instrument the TEST
# build for source-coverage measurement (how much of the project the test suite actually exercises —
# a quality signal for the oracle; complements the anti-reward-hack sabotage check). APPEND it to the
# test build's compile+link flags in step 3 (NOT the fuzz build); after `test.sh` runs, merge with
# `llvm-profdata` and report with `llvm-cov`. Empty value is honored (`=`, not `:=`).
: "${COVERAGE_FLAGS=}"
export SANITIZER_FLAGS DEBUG_FLAGS RUST_DEBUG_FLAGS GO_DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"

# Two parts. (A) Self-contained parsers (HTTP, JSON, HEVC SEI, FTP LIST, URI) are compiled straight
# from the tree, unmodified, the way their own unit tests use them. (B) Parsers that need Kodi's
# runtime (VFS, logging, settings: Blu-ray MPLS, TagLib) link against the whole Kodi core, built with
# upstream's CMake exactly as `kodi-test` links it (all core static libs, --whole-archive), with the
# optional features that need extra runtimes (Python, UPnP, AirTunes, optical, libdvdcss) off.
OUT="$SRC/build-mayhem"          # gitignored by upstream's /build*/
mkdir -p "$OUT/fuzz" "$OUT/test"
CXXSTD="-std=c++20 -I$SRC/xbmc -I$SRC"

HTTP_SRCS="xbmc/utils/HttpParser.cpp"
JSON_SRCS="xbmc/utils/JSONVariantParser.cpp xbmc/utils/JSONVariantWriter.cpp xbmc/utils/Variant.cpp"
BITS_SRCS="xbmc/utils/BitStream/HevcSei.cpp xbmc/utils/BitStream/SeiMessages.cpp xbmc/utils/BitStream/ItuT35.cpp xbmc/utils/BitStream/NalUnits.cpp"
BITS_LIBS="-lavutil"
FTP_SRCS="xbmc/filesystem/FTPParse.cpp"
URI_SRCS="xbmc/utils/URIParser.cpp"

# compile <outdir> <flags...> -- <sources...>: one object per source, printed on stdout
compile() {
  local outdir="$1"; shift
  local flags=()
  while [ "$1" != "--" ]; do flags+=("$1"); shift; done; shift
  local objs=()
  for src in "$@"; do
    local obj="$outdir/$(echo "$src" | tr '/' '_').o"
    $CXX "${flags[@]}" -c "$src" -o "$obj" >&2
    objs+=("$obj")
  done
  echo "${objs[@]}"
}

# 1) The project sources, instrumented (ASan+UBSan halting, DWARF 3).
FUZZ_FLAGS=($SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -O1 $CXXSTD)
HTTP_OBJS=$(compile "$OUT/fuzz" "${FUZZ_FLAGS[@]}" -- $HTTP_SRCS)
JSON_OBJS=$(compile "$OUT/fuzz" "${FUZZ_FLAGS[@]}" -- $JSON_SRCS)
BITS_OBJS=$(compile "$OUT/fuzz" "${FUZZ_FLAGS[@]}" -- $BITS_SRCS)
FTP_OBJS=$(compile "$OUT/fuzz" "${FUZZ_FLAGS[@]}" -- $FTP_SRCS)
URI_OBJS=$(compile "$OUT/fuzz" "${FUZZ_FLAGS[@]}" -- $URI_SRCS)
LSAN_OFF=$(compile "$OUT/fuzz" $SANITIZER_FLAGS $DEBUG_FLAGS -- mayhem/lsan_off.cc)

# 2) Each harness twice: libFuzzer binary and run-once standalone reproducer.
$CC $SANITIZER_FLAGS $DEBUG_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/fuzz/standalone_main.o"
link_harness() {
  local name="$1" objs="$2" libs="$3"
  local hobj
  hobj=$(compile "$OUT/fuzz" "${FUZZ_FLAGS[@]}" -- "mayhem/harnesses/$name.cpp")
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE $hobj $objs $LSAN_OFF $libs -o "$SRC/$name"
  $CXX $SANITIZER_FLAGS $DEBUG_FLAGS "$OUT/fuzz/standalone_main.o" $hobj $objs $LSAN_OFF $libs \
    -o "$SRC/$name-standalone"
}
link_harness fuzz_http_parser "$HTTP_OBJS" ""
link_harness fuzz_json_variant "$JSON_OBJS" ""
link_harness fuzz_hevc_sei "$BITS_OBJS" "$BITS_LIBS"
link_harness fuzz_ftp_parse "$FTP_OBJS" ""
link_harness fuzz_uri_parser "$URI_OBJS" ""

# 3) Upstream's own gtest unit tests for exactly these sources, with normal flags.
TEST_FLAGS=(-O1 $CXXSTD $COVERAGE_FLAGS)
TEST_SRCS="xbmc/utils/test/TestHttpParser.cpp xbmc/utils/test/TestJSONVariantParser.cpp
  xbmc/utils/test/TestJSONVariantWriter.cpp xbmc/utils/test/TestVariant.cpp
  xbmc/utils/BitStream/test/TestHevcSei.cpp xbmc/utils/BitStream/test/TestNalUnits.cpp
  xbmc/utils/BitStream/test/TestItuT35.cpp xbmc/utils/BitStream/test/TestBitReader.cpp
  xbmc/filesystem/test/TestFTPParse.cpp xbmc/utils/test/TestURIParser.cpp"
T_OBJS=$(compile "$OUT/test" "${TEST_FLAGS[@]}" -- $HTTP_SRCS $JSON_SRCS $BITS_SRCS $FTP_SRCS $URI_SRCS $TEST_SRCS)
$CXX $COVERAGE_FLAGS $T_OBJS $BITS_LIBS -lgtest_main -lgtest -pthread -o "$OUT/kodi-utils-tests"

# 3b) Upstream's full suite, `kodi-test`, in its own core build with normal flags (same configure options
#     as the instrumented core in step 4, no sanitizers). Its link line is CMake's, minus one object:
#     xbmc/test/TestDateTime.cpp calls XBMCAddon::xbmc::getRegion, which is only compiled with Python
#     on (off here, as in step 4), so that one file's tests are left out. test.sh runs the binary.
DEPS=/opt/toolchains/deps
CORE_CONFIG=(-G Ninja -S "$SRC" -DCMAKE_BUILD_TYPE=None
    -DCORE_PLATFORM_NAME=gbm -DAPP_RENDER_SYSTEM=gles
    -DENABLE_INTERNAL_CROSSGUID=OFF -DENABLE_DVDCSS=OFF -DENABLE_UPNP=OFF -DENABLE_AIRTUNES=OFF
    -DENABLE_OPTICAL=OFF -DENABLE_PYTHON=OFF -DENABLE_PCH=OFF -DENABLE_TESTING=ON
    -DLIBDVDREAD_URL="$DEPS/libdvdread-7.1.1/src/libdvdread-7.1.1.tar.xz"
    -DLIBDVDNAV_URL="$DEPS/libdvdnav-7.0.0/src/libdvdnav-7.0.0.tar.bz2")
TCORE="$OUT/core-test"
PKG_CONFIG_PATH="$DEPS/crossguid-pkgconfig/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
CFLAGS="-O1 $COVERAGE_FLAGS" CXXFLAGS="-O1 $COVERAGE_FLAGS" LDFLAGS="$COVERAGE_FLAGS" \
  cmake "${CORE_CONFIG[@]}" -B "$TCORE"
TEST_LINK=$(ninja -C "$TCORE" -t commands kodi-test | tail -1 | sed 's# [^ ]*/TestDateTime\.cpp\.o##')
TEST_INPUTS=$(echo "$TEST_LINK" | tr ' ' '\n' | grep -e '\.o$' -e '\.a$' | grep -v '^/' | sort -u)
ninja -C "$TCORE" -j"$MAYHEM_JOBS" export-files $TEST_INPUTS
(cd "$TCORE" && eval "$TEST_LINK")

# 4) The whole Kodi core, instrumented, configured with upstream's CMake (GBM/GLES platform: the one
#    with no X11 dependency). libdvdread/libdvdnav come from the tarballs the Dockerfile fetched.
CORE="$OUT/core"
CORE_FLAGS="$SANITIZER_FLAGS $DEBUG_FLAGS -fsanitize=fuzzer-no-link -O1"
PKG_CONFIG_PATH="$DEPS/crossguid-pkgconfig/lib/pkgconfig${PKG_CONFIG_PATH:+:$PKG_CONFIG_PATH}" \
CFLAGS="$CORE_FLAGS" CXXFLAGS="$CORE_FLAGS" LDFLAGS="$SANITIZER_FLAGS" \
  cmake "${CORE_CONFIG[@]}" -B "$CORE"
# kodi-test's link line minus its own objects (main + test sources) is the core link recipe.
CORE_LINK=$(ninja -C "$CORE" -t commands kodi-test | tail -1 | tr ' ' '\n' \
  | sed -n '/^kodi-test$/,$p' | sed 1d | grep -v -e 'kodi-test.dir/' -e '^&&$' -e '^:$' -e '^$' | tr '\n' ' ')
CORE_LIBS=$(echo "$CORE_LINK" | tr ' ' '\n' | grep '\.a$' | grep -v '^/' | sort -u)
ninja -C "$CORE" -j"$MAYHEM_JOBS" export-files $CORE_LIBS
# The core's compile flags (defines + include dirs), taken from one of its objects.
MPLS_OBJ=$(grep -o '^build [^:]*MPLSParser.cpp.o' "$CORE/build.ninja" | head -1 | cut -d' ' -f2)
CORE_CXX=$(ninja -C "$CORE" -t commands "$MPLS_OBJ" | tail -1 \
  | sed -e 's# -o [^ ]*MPLSParser.cpp.o##' -e 's# -c [^ ]*MPLSParser.cpp##' -e 's#-MD -MT [^ ]* -MF [^ ]*##')
# Kodi looks for its data files (system/, userdata/) under KODI_HOME; the configured build dir has them.
echo "#define MAYHEM_KODI_HOME \"$CORE\"" > "$OUT/fuzz/kodi_home.h"
link_core_harness() {
  local name="$1"
  (cd "$CORE" && eval "$CORE_CXX -I$SRC/mayhem/harnesses -include $OUT/fuzz/kodi_home.h -c $SRC/mayhem/harnesses/$name.cpp -o $OUT/fuzz/$name.o" \
    && $CXX $SANITIZER_FLAGS $DEBUG_FLAGS $LIB_FUZZING_ENGINE -pthread "$OUT/fuzz/$name.o" $LSAN_OFF $CORE_LINK -o "$SRC/$name" \
    && $CXX $SANITIZER_FLAGS $DEBUG_FLAGS -pthread "$OUT/fuzz/standalone_main.o" "$OUT/fuzz/$name.o" $LSAN_OFF $CORE_LINK -o "$SRC/$name-standalone")
}
link_core_harness fuzz_mpls
link_core_harness fuzz_taglib
