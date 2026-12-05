#!/usr/bin/env bash
# Run from the repository root on the pinned Miri nightly. ci-timeout.py bounds the process group in CI.
set -euo pipefail

miri=(cargo +nightly-2026-11-24 miri test --manifest-path core/Cargo.toml --locked --lib)
run_tests() {
    local minimum="$1"
    shift
    "${miri[@]}" "$@" | awk -v n="$minimum" '
        { print; fflush() }
        /^test result: ok\./ && $4 >= n { passed = 1 }
        END { if (!passed) exit 1 }
    '
}

# The interpreters run independent crates with the default UB checks enabled.
MIRIFLAGS=-Zmiri-seed=0 run_tests 27 -p graffix-verified &
verified_pid=$!

status=0
MIRIFLAGS="-Zmiri-seed=0 -Zmiri-no-extra-rounding-error" run_tests 39 -p graffix-core -- \
    boundary_tests:: canvas:: serialize:: import:: raster:: \
    work::tests::corrupt_bytes work::tests::info_summarizes work::tests::supported_values \
    work::tests::timelapse_progress live::tests::two_wet_tiles \
    spray::tests::calibrated_drips spray::tests::fractional_spatial spray::tests::first_two_sprays \
    repository::tests::deleting_a_published repository::tests::independent_repositories \
    scene::tests::output_is_opaque scene::tests::distance_is_clamped || status=1
wait "$verified_pid" || status=1
exit "$status"
