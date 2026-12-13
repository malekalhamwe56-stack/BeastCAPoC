#!/bin/sh
# Needs a Mac (swiftc + a Metal GPU). Usage: sh Verification/run_cinema_test.sh
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
build="${TMPDIR:-/tmp}/cinema-test"
mkdir -p "$build"
xcrun --sdk macosx swiftc -O "$root/Sources/Cinema/CinemaEngine.swift" "$root/Verification/cinema/main.swift" -o "$build/cinema-test"
"$build/cinema-test" "$root/Sources/Cinema/CinemaShaders.metal"
