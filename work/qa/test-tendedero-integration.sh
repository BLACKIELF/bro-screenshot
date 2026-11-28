#!/bin/bash
# Synthetic/local regression only. No installed app, screen capture or GUI launch.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 ]] || { echo 'Usage: bash qa/test-tendedero-integration.sh NEW_OUTPUT_DIRECTORY' >&2; exit 64; }
mkdir "$1"
test_dir=$(cd "$1" && pwd)
clang_flags=(-arch arm64 -fobjc-arc -O2 -Wall -Wextra -Werror -Wno-unused-parameter -mmacosx-version-min=14.4)
xcrun clang "${clang_flags[@]}" qa/test-capture-result.m TCCaptureResult.m \
    -framework Cocoa -framework ScreenCaptureKit -framework ImageIO -framework UniformTypeIdentifiers -lz \
    -o "$test_dir/test-capture-result"
"$test_dir/test-capture-result" "$test_dir" > "$test_dir/capture-result.log" 2>&1
xcrun clang "${clang_flags[@]}" qa/test-shelf-routing.m TCCaptureResult.m \
    -framework Cocoa -framework Carbon -framework ServiceManagement -framework ImageIO -framework UniformTypeIdentifiers \
    -o "$test_dir/test-shelf-routing"
"$test_dir/test-shelf-routing" > "$test_dir/shelf-routing.log" 2>&1
xcrun swiftc -target arm64-apple-macosx14.4 -O -warnings-as-errors -parse-as-library \
    TCScreenshotShelf.swift vendor/tendedero/*.swift qa/test-screenshot-shelf.swift \
    -module-cache-path "$test_dir/module-cache" -o "$test_dir/test-screenshot-shelf"
"$test_dir/test-screenshot-shelf" > "$test_dir/screenshot-shelf.log" 2>&1
printf 'Result channel, parent routing and screenshot shelf checks passed. Evidence: %s\n' "$test_dir"
