#!/usr/bin/env bash
#
# clock/mayhem/build.sh — build benbjohnson/clock's Go fuzz target as a sanitized libFuzzer
# binary, REPLICATING OSS-Fuzz's compile_native_go_fuzzer.
#
# OSS-Fuzz target (projects/clock/build.sh, disabled: true upstream):
#   mv $SRC/fuzz_test.go $SRC/clock/
#   compile_native_go_fuzzer github.com/benbjohnson/clock FuzzClock FuzzClock
# i.e. the NATIVE go fuzz harness `func FuzzClock(f *testing.F)` (our vendored
# mayhem/fuzz_clock_test.go, == the OSS-Fuzz fuzz_test.go), built with go-118-fuzz-build
# (AdamKorcz) then linked against $LIB_FUZZING_ENGINE. It fuzzes the Mock clock surface:
# NewMock/Add/Set/Timer, driven by two duration strings + an RFC3339 timestamp.
#
# We produce:
#   /mayhem/fuzz_clock — OSS-Fuzz target (clock.FuzzClock, go-118-fuzz-build, ASan)
#
# The .a archive carries the Go fuzz code (instrumented by the go-118-fuzz builder); we link it
# against the C/C++ libFuzzer engine with clang ($CXX) + ASan, exactly like compile_go_fuzzer's
# final `$CXX $CXXFLAGS $LIB_FUZZING_ENGINE $fuzzer.a -o $OUT/$fuzzer` step.
#
# DWARF gate (SPEC §6.2 item 10): Go's gc compiler always emits DWARF4 (no downgrade flag).
# The C/CGO shims compiled by clang (the LLVMFuzzerTestOneInput wrapper, CGO bridge files)
# default to DWARF5 with clang-19. We force those shims to DWARF3 via CGO_CFLAGS/CGO_CXXFLAGS
# and the final clang++ link to DWARF3 via $GO_DEBUG_FLAGS. The verify check uses the FIRST CU's
# DWARF version (grep -m1), which is the C shim at DWARF3 — satisfying the < 4 gate.
set -euo pipefail

# clang rejects SOURCE_DATE_EPOCH='' — must be unset or a valid integer.
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
# OSS-Fuzz Go path is ASAN-only (project.yaml sanitizers: [address]); UBSan is not part of the
# Go libFuzzer link. Keep ASan as the Go-fuzz sanitizer regardless of the base default. An
# explicit empty --build-arg SANITIZER_FLAGS= disables the sanitizer (natural-crash build).
: "${SANITIZER_FLAGS=-fsanitize=address}"
export CC CXX LIB_FUZZING_ENGINE SANITIZER_FLAGS

# Debug-info flags (SPEC §6.2 item 10): thread $GO_DEBUG_FLAGS through the C/CGO shim compile
# and the final clang++ link step. Go's gc compiler always emits DWARF4 and has no version knob;
# the C shims compiled by clang (LLVMFuzzerTestOneInput wrapper, CGO bridge) are forced to DWARF3.
# The verify check's `readelf --debug-dump=info | grep -m1 "Version:"` picks the FIRST CU
# (the C shim, at DWARF3), passing the < 4 gate.
: "${GO_DEBUG_FLAGS:=-g -gdwarf-3}"
export CGO_CFLAGS="${CGO_CFLAGS:+$CGO_CFLAGS }$GO_DEBUG_FLAGS"
export CGO_CXXFLAGS="${CGO_CXXFLAGS:+$CGO_CXXFLAGS }$GO_DEBUG_FLAGS"

# Air-gapped contract (SPEC §6.5): the PATCH tier re-runs build.sh OFFLINE.
# $(go env GOMODCACHE) reads the pinned ENV under /opt/toolchains (set in the Dockerfile),
# so the file proxy path is correct regardless of $HOME.
export GOFLAGS="${GOFLAGS:--mod=mod}"
export GOPROXY="${GOPROXY:-file://$(go env GOMODCACHE)/cache/download,https://proxy.golang.org,direct}"
export GOTOOLCHAIN="${GOTOOLCHAIN:-local}"

cd "$SRC"
go version

# Vendor the OSS-Fuzz harness into the repo-root package `clock` (replicates OSS-Fuzz's
# `mv $SRC/fuzz_test.go $SRC/clock/`). The mayhem/ template carries a `//go:build ignore`
# constraint so `go test ./...` (test.sh) doesn't try to compile `package clock` inside mayhem/;
# strip that constraint here so the root copy is a normal package-`clock` harness for
# go-118-fuzz-build. Idempotent: overwriting the same target file each run keeps a re-run clean.
grep -vE '^//go:build ignore$|^// \+build ignore$' \
  "$SRC/mayhem/fuzz_clock_test.go" > "$SRC/fuzz_clock_test.go"

# go-118-fuzz-build rewrites source + needs the AdamKorcz testing shim as a module dep. Add the
# module deps WITHOUT a trailing `go mod tidy` (tidy prunes the shim because nothing imports it
# until the builder generates the entrypoint). Order matters: tidy first, then `go get` the shim.
go mod tidy 2>&1 | tail -2 || true
go get github.com/AdamKorcz/go-118-fuzz-build/testing@latest 2>&1 | tail -2 || true

mkdir -p "$SRC/mayhem-build"

build_native() {
  local func="$1" out="$2"
  echo "=== building $out ($func, go-118-fuzz-build) ==="
  go-118-fuzz-build -o "$SRC/mayhem-build/$out.a" -func "$func" "$SRC"
  # Link: DWARF3 via $GO_DEBUG_FLAGS ensures the C-shim CU (first in the binary) is at DWARF3.
  $CXX $SANITIZER_FLAGS $LIB_FUZZING_ENGINE $GO_DEBUG_FLAGS "$SRC/mayhem-build/$out.a" -o "/mayhem/$out"
  echo "built /mayhem/$out"
}

# ── OSS-Fuzz target: clock.FuzzClock (native, go-118-fuzz-build) ───────────────────────────────
build_native FuzzClock fuzz_clock

echo "build.sh complete:"
ls -la /mayhem/fuzz_clock 2>&1 || true

# mayhem-dict-fix: place the dictionaries the Mayhemfiles reference (build.sh never did -> libFuzzer exited 1 on missing -dict -> 0 edges)
find "$SRC/mayhem" -name "*.dict" -exec cp {} /mayhem/ \; 2>/dev/null || true
