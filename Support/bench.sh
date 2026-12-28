#!/bin/sh
# Launch time of the app bundle: process start -> first window's first frame, as
# reported by the app itself (PISADLO_BENCH, see Sources/PisadloEditorKit/Benchmark.swift).
# usage: bench.sh <app executable> [runs]   Extra app arguments: $BENCH_ARGS.
set -eu
exe=$1
runs=${2:-20}
dir=$(dirname "$0")/../build/bench
mkdir -p "$dir"
dir=$(cd "$dir" && pwd)

: > "$dir/empty.txt"
# About 1 MB, 16k lines.
yes 'The quick brown fox jumps over the lazy dog, again and again and again.' | head -c 1048576 > "$dir/1mb.txt"
printf 'Subject line\n\nBody.\n' > "$dir/COMMIT_EDITMSG"

measure() {
    i=0
    while [ "$i" -lt "$runs" ]; do
        # shellcheck disable=SC2086
        PISADLO_BENCH=$2 PISADLO_SOCKET="$dir/bench.sock" "$exe" ${BENCH_ARGS:-}
        i=$((i + 1))
    done | sort -n | awk -v name="$1" '
        { ms[NR] = $1 }
        END { printf "%-16s median %6.1f ms   min %6.1f ms   (%d runs)\n", name, ms[int((NR + 1) / 2)], ms[1], NR }'
}

measure warm-up "$dir/empty.txt" > /dev/null
measure "empty file" "$dir/empty.txt"
measure "commit message" "$dir/COMMIT_EDITMSG"
measure "1 MB file" "$dir/1mb.txt"
