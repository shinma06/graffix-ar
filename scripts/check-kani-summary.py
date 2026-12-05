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


def verify_lines(lines):
    checked = set()
    summaries = []
    for line in lines:
        if harness := re.fullmatch(r"(?:Thread \d+: )?Checking harness ([\w:]+)\.\.\.", line.strip()):
            checked.add(harness[1])
        if line.startswith("Complete -"):
            summaries.append(line.strip())

    if missing := REQUIRED - checked:
        return "Kani の必須ハーネスが未実行です " + ", ".join(sorted(missing))
    expected = f"Complete - {len(checked)} successfully verified harnesses, 0 failures, {len(checked)} total."
    if len(checked) < 20 or summaries != [expected]:
        return f"Kani の終了集計が不正です。期待値 {expected}、実測 {summaries}"
    return None


def self_test():
    ordered = sorted(REQUIRED)

    def make_output(names, *, thread=True, summary=None, crlf=False):
        eol = "\r\n" if crlf else "\n"
        lines = [
            f"{f'Thread {i % 2}: ' if thread else ''}Checking harness {name}...{eol}"
            for i, name in enumerate(names)
        ]
        if summary is None:
            n = len(set(names))
            lines.append(f"Complete - {n} successfully verified harnesses, 0 failures, {n} total.{eol}")
        elif isinstance(summary, list):
            lines.extend(f"{s}{eol}" for s in summary)
        elif summary != "":
            lines.append(f"{summary}{eol}")
        return lines

    cases = 0

    def check(label, lines, expect_ok):
        nonlocal cases
        cases += 1
        err = verify_lines(lines)
        if expect_ok and err is not None:
            sys.exit(f"self-test failed ({label}): expected pass, got {err}")
        if not expect_ok and err is None:
            sys.exit(f"self-test failed ({label}): expected failure, got pass")

    # 正常系 (5件)
    check("valid-20-threaded", make_output(ordered, thread=True), True)
    check("valid-20-no-thread", make_output(ordered, thread=False), True)
    check("valid-20-crlf", make_output(ordered, crlf=True), True)
    check("valid-20-duplicate-line", make_output(ordered + [ordered[0]]), True)
    check("valid-21-extra-harness", make_output(ordered + ["extra::proof"]), True)

    # 必須ハーネス1本ずつ欠落 (20件) + 欠落かつ集計19 (1件)
    for drop in ordered:
        subset = [name for name in ordered if name != drop]
        check(
            f"missing-{drop}",
            make_output(subset, summary="Complete - 20 successfully verified harnesses, 0 failures, 20 total."),
            False,
        )
    check("missing-one-complete-19", make_output(ordered[:-1]), False)

    # 改名・空・偽造・失敗・集計異常・ANSI・プレフィックス・重複同一 (14件)
    check("renamed-harness", make_output(ordered[:-1] + ["work::renamed_harness"]), False)
    check("empty-output", [], False)
    check(
        "forged-summary-only",
        ["Complete - 20 successfully verified harnesses, 0 failures, 20 total.\n"],
        False,
    )
    check("no-harnesses-message", ["No harnesses found.\n"], False)
    check(
        "one-failure",
        make_output(ordered, summary="Complete - 19 successfully verified harnesses, 1 failures, 20 total."),
        False,
    )
    check(
        "two-summaries",
        make_output(
            ordered,
            summary=[
                "Complete - 20 successfully verified harnesses, 0 failures, 20 total.",
                "Complete - 20 successfully verified harnesses, 0 failures, 20 total.",
            ],
        ),
        False,
    )
    check("missing-summary", make_output(ordered, summary=""), False)
    check(
        "extra-harness-but-summary-20",
        make_output(
            ordered + ["extra::proof"],
            summary="Complete - 20 successfully verified harnesses, 0 failures, 20 total.",
        ),
        False,
    )
    check(
        "trailing-text-on-summary",
        make_output(ordered, summary="Complete - 20 successfully verified harnesses, 0 failures, 20 total. extra"),
        False,
    )
    check(
        "indented-summary",
        make_output(ordered, summary="  Complete - 20 successfully verified harnesses, 0 failures, 20 total."),
        False,
    )
    check(
        "ansi-colored-summary",
        make_output(ordered, summary="\x1b[32mComplete - 20 successfully verified harnesses, 0 failures, 20 total.\x1b[0m"),
        False,
    )
    check(
        "ansi-colored-checking",
        [f"\x1b[1mChecking harness {name}...\x1b[0m\n" for name in ordered]
        + ["Complete - 20 successfully verified harnesses, 0 failures, 20 total.\n"],
        False,
    )
    check(
        "crate-prefixed-harness",
        make_output(ordered[:-1] + ["graffix_core::" + ordered[-1]]),
        False,
    )
    check(
        "same-harness-20-times",
        make_output([ordered[0]] * 20, summary="Complete - 20 successfully verified harnesses, 0 failures, 20 total."),
        False,
    )

    print(f"kani-summary: PASS ({cases} cases)")


def main(argv):
    if argv == ["--self-test"]:
        self_test()
        return
    if argv:
        sys.exit("usage: check-kani-summary.py [--self-test]")

    def echo(stream):
        for line in stream:
            print(line, end="", flush=True)
            yield line

    if error := verify_lines(echo(sys.stdin)):
        sys.exit(error)


if __name__ == "__main__":
    main(sys.argv[1:])
