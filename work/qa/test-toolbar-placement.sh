#!/bin/bash
set -euo pipefail

script_dir=$(cd "$(dirname "$0")" && pwd)
repo_root=$(cd "$script_dir/../.." && pwd)
source_file="$repo_root/work/TCWorker.m"
test_dir=$(mktemp -d "${TMPDIR:-/tmp}/bro-toolbar-tests.XXXXXX")
trap 'rm -rf "$test_dir"' EXIT

# Extract only the public pure geometry and placement methods from the exact
# source under test. No private framework, app bundle or runtime data is used.
sed -n '/^static CGFloat TCPinOverlap/,/END pure toolbar geometry/p' \
    "$source_file" > "$test_dir/geometry.inc"
sed -n '/^static void SelectionDidChangeHook/,/^}/p' \
    "$source_file" > "$test_dir/selection-hook.inc"
perl -0777 -ne 'if (m{(- \(BOOL\)positionPinToolbar:.*?)(?=\n- \(void\)showPinToolbarForController:)}s) { print "$1\n"; }' \
    "$source_file" > "$test_dir/updates.inc"
test -s "$test_dir/geometry.inc"
test -s "$test_dir/updates.inc"
test -s "$test_dir/selection-hook.inc"

clang_flags=(-arch arm64 -fobjc-arc -O2 -Wall -Wextra -Werror
    -Wno-unused-parameter -mmacosx-version-min=14.4)
xcrun clang "${clang_flags[@]}" -I"$test_dir" \
    "$repo_root/work/qa/test-toolbar-placement.m" -framework Cocoa \
    -o "$test_dir/test-toolbar-placement"
"$test_dir/test-toolbar-placement"
xcrun clang "${clang_flags[@]}" -I"$test_dir" \
    "$repo_root/work/qa/test-toolbar-update.m" -framework Cocoa \
    -o "$test_dir/test-toolbar-update"
"$test_dir/test-toolbar-update"
