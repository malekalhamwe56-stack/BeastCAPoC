#!/bin/sh
# Compiles the real Metal shader source as C++ against a CPU shim and runs the maths tests.
# Works on macOS or Linux with clang++. Usage: sh Verification/run_shader_tests.sh
set -e
here="$(cd "$(dirname "$0")" && pwd)"
build="${TMPDIR:-/tmp}/beast-ca-shader-tests"
mkdir -p "$build"
sed 's/in\.position\.xy/in.position.xy()/' "$here/../Sources/Engine/ChromaShader.metal" > "$build/ChromaShader_cpu.cpp"
clang++ -std=c++17 -O1 -Wno-unknown-attributes -I "$here/shim" -I "$build" \
    "$here/shader_tests.cpp" -o "$build/shader_tests"
"$build/shader_tests"
