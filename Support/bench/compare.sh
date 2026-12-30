#!/bin/sh
# Builds the baseline commit beside the working tree's release bundles and compares the two.
# usage: compare.sh <rounds> [<baseline>], by default the merge base with origin/main or,
# with nothing on top of it, the previous commit. What is measured: main.swift.
set -eu
cd "$(dirname "$0")/../.."
rounds=$1
base=${2:-$(git merge-base origin/main HEAD 2>/dev/null || true)}
if [ -z "$base" ] || { [ -z "${2:-}" ] && [ "$base" = "$(git rev-parse HEAD)" ] && [ -z "$(git status --porcelain)" ]; }; then
    base=HEAD^
fi
base=$(git rev-parse --verify "$base^{commit}")
old=build/bench/$base

mkdir -p "$old"
git archive "$base" | tar -x -C "$old"
make -C "$old" pisadlo brudnopis

# One module with the tree's own core sources, so the baseline needs no benchmark of its own.
compile() {
    rm -f "$1/build/benchmark"
    swiftc -O -o "$1/build/benchmark" Support/bench/main.swift \
        "$1"/Sources/PisadloCore/*.swift "$1/Sources/PisadloEditorKit/LineIndex.swift"
}
compile .
compile "$old" || true  # The report says that the core is missing.

status=0
{
    echo "Baseline: $(git log -1 --format='%h %s' "$base")"
    build/benchmark "$old/build" build "$rounds"
} > build/bench/report.md || status=$?
cat build/bench/report.md
exit $status
