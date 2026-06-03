#!/usr/bin/env bash
# Pre-build cached benchmark databases under duckdb_benchmark_data/ so the first
# run of a benchmark doesn't pay the data-generation cost.
#
# Usage:
#   scripts/build_benchmark_cache.sh                 # default: tpch sf100
#   scripts/build_benchmark_cache.sh tpch 100        # explicit suite + scale
#   scripts/build_benchmark_cache.sh tpch 1 10 100   # multiple tpch scales
#   FORCE=1 scripts/build_benchmark_cache.sh         # rebuild even if cache exists

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DUCKDB_BIN="${DUCKDB_BIN:-$REPO_ROOT/build/release/duckdb}"
CACHE_DIR="$REPO_ROOT/duckdb_benchmark_data"

if [[ ! -x "$DUCKDB_BIN" ]]; then
    echo "error: duckdb CLI not found at $DUCKDB_BIN" >&2
    echo "build it first (e.g. 'make' or 'BUILD_BENCHMARK=1 make release')" >&2
    exit 1
fi

mkdir -p "$CACHE_DIR"

build_tpch_cache() {
    local sf="$1"
    local cache_file="$CACHE_DIR/tpch_sf${sf}.duckdb"

    if [[ -f "$cache_file" && -z "${FORCE:-}" ]]; then
        echo "[skip] $cache_file already exists (set FORCE=1 to rebuild)"
        return 0
    fi
    [[ -n "${FORCE:-}" && -f "$cache_file" ]] && rm -f "$cache_file"

    echo "[build] tpch sf=${sf} -> $cache_file"

    # One-shot dbgen(sf=N) is multi-threaded internally — it splits into
    # ~20*sf chunks and runs `thread_count` of them in parallel.
    # Passing children/step explicitly forces the SINGLE-THREADED path
    # (see extension/tpch/dbgen/dbgen.cpp: explicit_partial_generation), which
    # is what benchmark/large/tpch-sf100/load.sql does to bound memory. Default
    # here is the fast parallel path; set CHUNKED=1 to fall back to the
    # memory-bounded sequential pattern for large scales on small machines.
    local sql="INSTALL tpch; LOAD tpch;"
    if [[ -n "${CHUNKED:-}" && $sf -gt 10 ]]; then
        local children=10
        for ((step=0; step<children; step++)); do
            sql+=" CALL dbgen(sf=${sf}, children=${children}, step=${step});"
        done
    else
        sql+=" CALL dbgen(sf=${sf});"
    fi

    "$DUCKDB_BIN" "$cache_file" -c "$sql"
    echo "[done]  $cache_file ($(du -h "$cache_file" | cut -f1))"
}

build_tpcds_cache() {
    local sf="$1"
    local cache_file="$CACHE_DIR/tpcds_sf${sf}.duckdb"

    if [[ -f "$cache_file" && -z "${FORCE:-}" ]]; then
        echo "[skip] $cache_file already exists (set FORCE=1 to rebuild)"
        return 0
    fi
    [[ -n "${FORCE:-}" && -f "$cache_file" ]] && rm -f "$cache_file"

    echo "[build] tpcds sf=${sf} -> $cache_file"

    "$DUCKDB_BIN" "$cache_file" -c "INSTALL tpcds; LOAD tpcds; CALL dsdgen(sf=${sf});"
    echo "[done]  $cache_file ($(du -h "$cache_file" | cut -f1))"
}

suite="${1:-tpch}"
shift || true
scales=("$@")
[[ ${#scales[@]} -eq 0 ]] && scales=(100)

case "$suite" in
    tpch)
        for sf in "${scales[@]}"; do
            build_tpch_cache "$sf"
        done
        ;;
    tpcds)
        for sf in "${scales[@]}"; do
            build_tpcds_cache "$sf"
        done
        ;;
    *)
        echo "error: unknown suite '$suite' (supported: tpch, tpcds)" >&2
        exit 1
        ;;
esac
