#!/usr/bin/env python3
"""Verify the Release .app binary and bundle metadata against shipping boundaries."""

import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from xml.parsers.expat import ExpatError

POSITIVE_CONTROLS = ("ActivitySheet", "StreetAppStore")
DEBUG_STRINGS = (
    "ShareReceipt",
    "share.received",
    "share.close",
    "openSimulation",
    "isSimulation",
    "StreetSimulation",
    "UITestWorkFixtures",
    "GraffixStreetUITest",
    "GRAFFIX_SIMULATION",
    "5E942233",
    "teleport",
    "GraffixUITestSeedWorks",
    "GRAFFIX_UITEST_WORKS",
    "UITestWorks",
)
EXPECTED_BUNDLE_ID = "app.graffix.ar"
OLD_NAME = "shibuya"
ENCODINGS = ("ascii", "utf-16-le", "utf-16-be")


def _strings_command():
    if shutil.which("xcrun"):
        return ["xcrun", "strings", "-a"]
    return ["strings", "-a"]


def verify_bundle(app: Path) -> list[str]:
    errors: list[str] = []
    if not app.is_dir():
        return [f"Release バンドルが見つかりません: {app}"]

    binary = app / "Graffix-AR"
    if not binary.is_file():
        errors.append(f"Release 実行ファイルが見つかりません: {binary}")
    else:
        # stdin から全バイトを読み、Mach-O のセクション外も検査する。
        with binary.open("rb") as f:
            strings = subprocess.check_output(_strings_command(), stdin=f).lower()
        for name in POSITIVE_CONTROLS:
            if name.lower().encode() not in strings:
                errors.append(f"Release 実行ファイルに陽性対照 {name} がありません")
        for name in DEBUG_STRINGS:
            if name.lower().encode() in strings:
                errors.append(f"Release 実行ファイルに Debug 専用の {name} が含まれます")

    info_plist = app / "Info.plist"
    try:
        with info_plist.open("rb") as f:
            info = plistlib.load(f)
        if not isinstance(info, dict) or info.get("CFBundleIdentifier") != EXPECTED_BUNDLE_ID:
            errors.append("Release の CFBundleIdentifier が違います")
    except (OSError, ValueError, plistlib.InvalidFileException, ExpatError):
        errors.append("Release の Info.plist を読み込めません")

    privacy_plist = app / "PrivacyInfo.xcprivacy"
    try:
        with privacy_plist.open("rb") as f:
            privacy = plistlib.load(f)
        if not isinstance(privacy, dict) or privacy.get("NSPrivacyTracking") is not False:
            errors.append("NSPrivacyTracking に Boolean の false が必要です")
        else:
            domains = privacy.get("NSPrivacyTrackingDomains")
            if domains is not None and (not isinstance(domains, list) or len(domains) > 0):
                errors.append("NSPrivacyTrackingDomains は空配列である必要があります")
    except (OSError, ValueError, plistlib.InvalidFileException, ExpatError):
        errors.append("Release の PrivacyInfo.xcprivacy を読み込めません")

    old_needles = [OLD_NAME.encode(encoding) for encoding in ENCODINGS]
    debug_utf16_needles = [
        (name, name.lower().encode(encoding))
        for name in DEBUG_STRINGS
        for encoding in ("utf-16-le", "utf-16-be")
    ]
    debug_ascii_needles = [(name, name.lower().encode("ascii")) for name in DEBUG_STRINGS]

    for path in sorted(app.rglob("*")):
        if OLD_NAME in path.name.lower():
            errors.append(f"バンドル内のファイル名に旧名があります {path}")
        if not path.is_file():
            continue
        data = path.read_bytes().lower()
        if any(needle in data for needle in old_needles):
            errors.append(f"バンドル内のファイル内容に旧名があります {path}")
        if path == binary:
            for name, needle in debug_utf16_needles:
                if needle in data:
                    errors.append(f"Release 実行ファイルに Debug 専用の {name} (UTF-16) が含まれます")
        else:
            for name, needle in debug_ascii_needles + debug_utf16_needles:
                if needle in data:
                    errors.append(f"バンドル内のファイルに Debug 専用の {name} が含まれます {path}")

    return errors


def _write_valid_bundle(app: Path, *, binary_extra: bytes = b"", info: dict | None = None,
                        privacy: dict | None = None) -> None:
    app.mkdir(parents=True, exist_ok=True)
    payload = b"\x00".join(s.encode("ascii") for s in POSITIVE_CONTROLS) + b"\x00" + binary_extra + b"\x00"
    (app / "Graffix-AR").write_bytes(payload)
    with (app / "Info.plist").open("wb") as f:
        plistlib.dump({"CFBundleIdentifier": EXPECTED_BUNDLE_ID} if info is None else info, f)
    with (app / "PrivacyInfo.xcprivacy").open("wb") as f:
        plistlib.dump({"NSPrivacyTracking": False} if privacy is None else privacy, f)
    (app / "PkgInfo").write_bytes(b"APPL????")


def self_test() -> None:
    cases = 0

    def run_case(label: str, expect_ok: bool, setup) -> None:
        nonlocal cases
        cases += 1
        with tempfile.TemporaryDirectory() as tmp:
            app = Path(tmp) / "Graffix-AR.app"
            setup(app)
            errors = verify_bundle(app)
            if expect_ok and errors:
                raise SystemExit(f"self-test failed ({label}): expected pass, got {errors}")
            if not expect_ok and not errors:
                raise SystemExit(f"self-test failed ({label}): expected failure, got pass")

    # 正常系
    run_case("valid-minimal", True, lambda app: _write_valid_bundle(app))
    run_case(
        "valid-empty-tracking-domains",
        True,
        lambda app: _write_valid_bundle(app, privacy={"NSPrivacyTracking": False, "NSPrivacyTrackingDomains": []}),
    )
    run_case(
        "valid-benign-short-fragments",
        True,
        lambda app: _write_valid_bundle(app, binary_extra=b"tel\x00rec\x00sim\x00"),
    )

    # 実行ファイル欠落・陽性対照欠落
    run_case("missing-bundle", False, lambda app: None)
    run_case("missing-binary", False, lambda app: (_write_valid_bundle(app), (app / "Graffix-AR").unlink()))
    for control in POSITIVE_CONTROLS:
        other = [c for c in POSITIVE_CONTROLS if c != control]
        run_case(
            f"missing-positive-{control}",
            False,
            lambda app, keep=other: (
                _write_valid_bundle(app),
                (app / "Graffix-AR").write_bytes(b"\x00".join(s.encode() for s in keep) + b"\x00"),
            ),
        )

    # Debug 専用 14 文字列（実行ファイル ASCII、大文字混在、UTF-16LE/BE、別ファイル）
    for token in DEBUG_STRINGS:
        run_case(
            f"debug-binary-{token}",
            False,
            lambda app, t=token: _write_valid_bundle(app, binary_extra=t.encode("ascii")),
        )
    run_case(
        "debug-binary-mixed-case",
        False,
        lambda app: _write_valid_bundle(app, binary_extra=b"TeLePoRt"),
    )
    run_case(
        "debug-binary-utf16le",
        False,
        lambda app: _write_valid_bundle(app, binary_extra="ShareReceipt".encode("utf-16-le")),
    )
    run_case(
        "debug-binary-utf16be",
        False,
        lambda app: _write_valid_bundle(app, binary_extra="openSimulation".encode("utf-16-be")),
    )
    run_case(
        "debug-other-file",
        False,
        lambda app: (_write_valid_bundle(app), (app / "notes.txt").write_text("GraffixStreetUITest")),
    )

    # Info.plist / Bundle ID
    run_case("missing-info-plist", False, lambda app: (_write_valid_bundle(app), (app / "Info.plist").unlink()))
    run_case("corrupt-info-plist", False, lambda app: (_write_valid_bundle(app), (app / "Info.plist").write_bytes(b"<broken")))
    run_case("wrong-bundle-id", False, lambda app: _write_valid_bundle(app, info={"CFBundleIdentifier": "app.graffix.ar.dev"}))
    run_case("uppercase-bundle-id", False, lambda app: _write_valid_bundle(app, info={"CFBundleIdentifier": "APP.GRAFFIX.AR"}))
    run_case("missing-bundle-id", False, lambda app: _write_valid_bundle(app, info={}))

    # PrivacyInfo.xcprivacy
    run_case("missing-privacy", False, lambda app: (_write_valid_bundle(app), (app / "PrivacyInfo.xcprivacy").unlink()))
    run_case(
        "corrupt-privacy",
        False,
        lambda app: (_write_valid_bundle(app), (app / "PrivacyInfo.xcprivacy").write_bytes(b"not-a-plist")),
    )
    run_case(
        "privacy-only-in-subdir",
        False,
        lambda app: (
            _write_valid_bundle(app),
            (app / "sub").mkdir(),
            (app / "PrivacyInfo.xcprivacy").rename(app / "sub/PrivacyInfo.xcprivacy"),
        ),
    )
    run_case("privacy-tracking-true", False, lambda app: _write_valid_bundle(app, privacy={"NSPrivacyTracking": True}))
    run_case("privacy-tracking-string", False, lambda app: _write_valid_bundle(app, privacy={"NSPrivacyTracking": "false"}))
    run_case("privacy-tracking-int", False, lambda app: _write_valid_bundle(app, privacy={"NSPrivacyTracking": 0}))
    run_case("privacy-tracking-missing", False, lambda app: _write_valid_bundle(app, privacy={}))
    run_case(
        "privacy-tracking-domains-nonempty",
        False,
        lambda app: _write_valid_bundle(
            app, privacy={"NSPrivacyTracking": False, "NSPrivacyTrackingDomains": ["track.example"]}
        ),
    )
    run_case(
        "privacy-tracking-domains-not-list",
        False,
        lambda app: _write_valid_bundle(
            app, privacy={"NSPrivacyTracking": False, "NSPrivacyTrackingDomains": "track.example"}
        ),
    )

    # 旧名 (ASCII / UTF-16LE / UTF-16BE / ファイル名 / ディレクトリ名)
    run_case(
        "old-name-filename",
        False,
        lambda app: (_write_valid_bundle(app), (app / f"{OLD_NAME}.txt").write_bytes(b"ok")),
    )
    run_case(
        "old-name-dirname",
        False,
        lambda app: (_write_valid_bundle(app), (app / OLD_NAME.capitalize()).mkdir()),
    )
    for enc in ENCODINGS:
        for variant, sample in (("lower", OLD_NAME), ("upper", OLD_NAME.upper())):
            run_case(
                f"old-name-binary-{enc}-{variant}",
                False,
                lambda app, e=enc, s=sample: _write_valid_bundle(app, binary_extra=s.encode(e)),
            )
            run_case(
                f"old-name-resource-{enc}-{variant}",
                False,
                lambda app, e=enc, s=sample: (
                    _write_valid_bundle(app),
                    (app / "asset.bin").write_bytes(b"hdr" + s.encode(e) + b"end"),
                ),
            )

    print(f"release-bundle: PASS ({cases} cases)")


def main(argv: list[str]) -> int:
    if argv == ["--self-test"]:
        self_test()
        return 0
    if len(argv) != 1 or argv[0].startswith("-"):
        sys.exit("usage: check-release-bundle.py [--self-test | <path-to-Release.app>]")
    errors = verify_bundle(Path(argv[0]))
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    print("Release の陽性対照、Debug 専用文字列、Bundle ID、PrivacyInfo、旧名の検査に合格")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
