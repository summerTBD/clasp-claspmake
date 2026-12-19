#!/usr/bin/env sh
# Build the clasp-based claspmake M1 on Linux/macOS.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
clasp_root="${CLASP_ROOT:-$(CDPATH= cd -- "$root/../clasp" && pwd)}"
clasp="${CLASP:-$clasp_root/clasp}"
clang="${CLASP_CLANG:-clang}"
mkdir -p "$root/work" "$root/bin"
"$clang" -std=c11 -O2 -c "$clasp_root/std/os.c" -o "$root/work/os.o"
CLASP_CLANG="$clang" "$clasp" "$root" --link "$root/work/os.o" -o "$root/bin/claspmake"
echo "built $root/bin/claspmake"
