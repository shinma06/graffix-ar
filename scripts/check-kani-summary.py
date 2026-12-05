"""Check the proof identities and final counts reported by the pinned Kani verifier."""

import re
import sys

REQUIRED = {
    "geo::radius_and_heading_accept_boundary_inputs",
    "live::proofs::clipped_rect_stays_in_bounds",
    "live::proofs::resident_and_staged_tiles_fit_both_budgets",
    "live::proofs::union_of_clipped_rects_contains_both",
    "live::proofs::wet_tiles_rotate_without_repetition",
    "raster::proofs::premultiplied_channels_are_bounded",
    "repository::proofs::deletion_is_idempotent_and_rejects_showcase",
    "repository::proofs::observed_time_never_rolls_back",
    "scene::proofs::daylight_hides_uv_for_every_coverage",
    "scene::proofs::tonemapped_channels_saturate_and_are_opaque",
    "serialize::proofs::codec_bounds",
    "serialize::proofs::crc_matches_bitwise_polynomial",
    "serialize::proofs::frame_and_header_reads_are_bounded",
    "spray::proofs::dose_schedule_starts_with_exact_mass",
    "spray::proofs::interval_retains_fractional_mass",
    "spray::proofs::mist_requires_visible_flow",
    "spray::proofs::spatial_substeps_are_bounded",
    "spray::proofs::substep_doses_conserve_mass",
    "timelapse::progress_is_bounded_and_monotone",
    "work::seeks_clamp_and_partition_ordered_marks",
}

if __name__ == "__main__":
    checked = set()
    summaries = []
    for line in sys.stdin:
        print(line, end="", flush=True)
        if harness := re.fullmatch(r"(?:Thread \d+: )?Checking harness ([\w:]+)\.\.\.", line.strip()):
            checked.add(harness[1])
        if line.startswith("Complete -"):
            summaries.append(line.strip())

    if missing := REQUIRED - checked:
        sys.exit("Kani の必須ハーネスが未実行です " + ", ".join(sorted(missing)))
    expected = f"Complete - {len(checked)} successfully verified harnesses, 0 failures, {len(checked)} total."
    if len(checked) < 20 or summaries != [expected]:
        sys.exit(f"Kani の終了集計が不正です。期待値 {expected}、実測 {summaries}")
