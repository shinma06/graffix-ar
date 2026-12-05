"""Temporary-repository regression cases for check-architecture.py --self-test."""

import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path


def run(publication_errors, kit_errors, cargo_config_errors, privacy_errors, notice_errors, kernel_entries, repo):
    count = 0

    def expect(errors, diagnostic=""):
        nonlocal count
        result = list(errors)
        if (diagnostic and not any(diagnostic in e for e in result)) or (not diagnostic and result):
            raise AssertionError(f"case {count + 1}: expected {diagnostic or 'PASS'}, got {result}")
        count += 1

    with tempfile.TemporaryDirectory(prefix="graffix-guard-") as temp:
        root = Path(temp)
        subprocess.run(["git", "init", "-q", str(root)], check=True)

        def file_case(name, contents, diagnostic="", check=publication_errors):
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(contents)
            try:
                expect(check(root), diagnostic)
            finally:
                path.unlink()

        names = ("Spray v2", "Spray v3", "Rust コア v2", "Rust Core v2", "Wall Renderer v2",
                 "UniFFI v2", "GFXCv4", "GFXC (v4)", "GFXC version 4", "v4 GFXC",
                 "Spray 3.0", "Spray　**v3**", "legacy v1/v2/v3", "v3 作品", "フェーズ2",
                 "Finger Write", "Blackbook", "1-of-1", "ROOTS Zine", "Lens", "Stickers",
                 "docs/concept/VISION.md", "docs/design/phase2.md", "SHIBUYA-FUN-PROJECT")
        extensions = ("md", "py", "json", "yml", "yaml", "xcstrings", "swift", "rs")
        for i, label in enumerate(names):
            file_case("candidate." + extensions[i % len(extensions)], label, "canonical")
        for label in ("UniFFI v0.31", "graffix-core v0.1.0", "pdd-kit v1.0.0", "vstd 0.0.0-2026",
                      "Shipped with UniFFI v0.31.", "依存先はUniFFI v0.31です",
                      "timedV3 legacyV2 encode_v1 UITEST-V2-LEGACY", "Spray Engine", "GFXC"):
            file_case("README.md", label)
        file_case("docs/specs/Spray-v3.md", "file name", "canonical")
        file_case("docs/legacy-ops/state.bin", "", "retired directory")
        (root / "docs/legacy-ops").rmdir()
        (root / ".gitignore").write_text("ignored/\n")
        for name in ("deck.PdF", "Graffix-AR/sample.KEY", "ignored/build/slides.pPtX"):
            file_case(name, "", "decks")
        link = root / "docs/missing.PDF"
        link.symlink_to("missing")
        expect(publication_errors(root), "decks")
        link.unlink()

        swift = "Graffix-AR/Model.swift"
        signatures = set()
        for spec in (repo / "docs/specs").glob("SPEC-0[1-5]-*.md"):
            signatures.update(re.findall(r"^\| `(?:pub fn )?(\w+)\([^|`]*?\) ->", spec.read_text(), re.M))
        if signatures != set(kernel_entries) or len(signatures) != 19:
            raise AssertionError(f"domain guard disagrees with the 19 kernel signatures: {signatures ^ set(kernel_entries)}")
        count += 1
        for entry in kernel_entries:
            words = entry.split("_")
            camel = words[0] + "".join(w.capitalize() for w in words[1:])
            file_case(swift, f"func {camel}() {{}}", "belongs in Rust")
            file_case(swift, f"let {entry} = {{ 1 }}", "belongs in Rust")
        for contents in ("let cellKey = core.cellKey()", "struct Pin { let cellKey: UInt32 }",
                         "var cellKey: UInt32 { didSet { update() } }",
                         "var cellKey: UInt32 { /* stored */ willSet(newKey) {} }",
                         "var cellKey = core.cellKey() { didSet {} }",
                         "let computeVisibility = { 1 }", '// func wetness() {}'):
            file_case(swift, contents)
        for contents in ("var cellKey: UInt32 { get { 1 } }", "var cellKey: UInt32 { 1 }",
                         "let wetness: (Int) -> UInt8 = { _ in 0 }", "var `dripStep` = { 1 }",
                         "var /* split */ cellKey: UInt32\n { return 1 }"):
            file_case(swift, contents, "belongs in Rust")
        for prefix in ("Graffix-ARTests", "Graffix-ARUITests"):
            file_case(prefix + "/Fixture.swift", "func take() {}")
            file_case(prefix + "/Fixture.swift", "// GFXC v4", "canonical")
            file_case("Nested/" + prefix + "/Fixture.swift", "func take() {}", "belongs in Rust")
        file_case(swift, 'let s = "https://example.org/"', "construct the link")
        file_case("Graffix-AR/Map/WorkPinProvider.swift", 'let url = "https://example.com/sample_tokyo_writer"', "construct the link")
        file_case(swift, "let heat = 50 * hearts + 125 * fires", "reaction heat")

        for api in ("URLSession.shared", "NSURLSession()", "import CFNetwork", "NWConnection(",
                    "nw_connection_create(", "NSURLConnection(", "ATTrackingManager.requestTrackingAuthorization"):
            file_case(swift, api, "networking or tracking")
        file_case(swift, '// NWConnection\nlet message = "URLSession.shared"')
        file_case(swift, r'let s = "task \(URLSession.shared)"', "networking or tracking")
        file_case(swift, r'let s = #"task \#(URLSession.shared)"#', "networking or tracking")
        file_case(swift, r'let s = "escaped \\(URLSession.shared)"')
        file_case(swift, r'let s = "message \(label("URLSession.shared"))"')
        file_case(swift, "import MapKit\nUIApplication.shared.open(verifiedURL)")
        file_case("Graffix-ARTests/Fake.swift", "URLSession.shared")
        for expr in ("Color(red: 1, green: 0, blue: 0)", "UIColor(red: 0.1)", "Color(hue: 0.4)",
                     "SwiftUI.Color /* note */ (\n .sRGB, red: 1)", "Color.init(rgb: 0xabcdef)"):
            file_case(swift, expr, "colors in StreetTheme")
        file_case("Graffix-AR/UI/Theme/StreetTheme.swift", "Color(red: 1)")
        file_case("Graffix-AR/Fake/StreetTheme.swift", "Color(hue: 0)", "colors in StreetTheme")
        file_case(swift, "Color(ink: reward.color)\nlet tint = StreetTheme.cyan")
        for token in ("ShareReceipt()", "openSimulation()", "UITestWorkFixtures.self",
                      'let key = "-GraffixStreetUITest"', 'env["GRAFFIX_SIMULATION"]'):
            file_case(swift, token, "isolate simulation")
            file_case(swift, f"#if DEBUG && targetEnvironment(simulator)\n{token}\n#endif")
        for src in ("#if DEBUG\n#else\nShareReceipt()\n#endif",
                    "#if DEBUG || canImport(UIKit)\nShareReceipt()\n#endif",
                    "#if DEBUG\n#elseif canImport(XCTest)\nShareReceipt()\n#endif",
                    '#if !DEBUG\nlet s = #"GRAFFIX_SIMULATION"#\n#endif'):
            file_case(swift, src, "isolate simulation")
        for src in ("#if !DEBUG\n#else\nShareReceipt()\n#endif",
                    "#if DEBUG\n#if canImport(XCTest)\n#else\nShareReceipt()\n#endif\n#endif",
                    "#if INTERNAL\n#elseif DEBUG\nShareReceipt()\n#endif", "/* ShareReceipt() */"):
            file_case(swift, src)

        privacy = "Graffix-AR/PrivacyInfo.xcprivacy"
        expect(privacy_errors(root), "missing")
        file_case(privacy, "not a plist", "invalid plist", privacy_errors)
        for value in (True, 0, "false", None, False):
            data = {} if value is None else {"NSPrivacyTracking": value}
            file_case(privacy, plistlib.dumps(data).decode(),
                      "" if value is False else "boolean false", privacy_errors)

        pkg = {"name": "sample", "version": "1.2.0", "checksum": "a" * 64,
               "source": "registry+https://github.com/rust-lang/crates.io-index"}
        row = "| [sample](https://crates.io/crates/sample/1.2.0) | 1.2.0 | `MIT` |"
        def notices(contents, diagnostic="", packages=(pkg,)):
            file_case("THIRD_PARTY_NOTICES.md", contents, diagnostic,
                      lambda path: notice_errors(path, packages))
        expect(notice_errors(root, [pkg]), "missing THIRD_PARTY")
        notices(row)
        notices("", "missing sample")
        notices(row + "\n" + row, "unexpected sample")
        notices(row, "missing sample 2.0", [pkg, dict(pkg, version="2.0")])
        notices(row.replace("| 1.2.0 |", "| 1.3.0 |"), "missing sample")
        notices(row + "\n| [junk](https://invalid) |", "malformed crate notice")
        notices(row, "crates.io source", [dict(pkg, source="git+file:///local")])
        notices(row, "SHA-256", [dict(pkg, checksum="abc")])
        notices("", packages=[{"name": "graffix-core", "version": "0.1.0"}])

        kit = root / "scripts/pdd"
        shutil.copytree(repo / "scripts/pdd", kit)
        expect(kit_errors(root))
        file_case("scripts/pdd/extra.py", "", "unexpected vendored entry", kit_errors)
        (kit / "__pycache__").mkdir()
        expect(kit_errors(root), "unexpected vendored entry")
        (kit / "__pycache__").rmdir()
        for path in sorted(kit.iterdir()):
            original = path.read_bytes()
            path.write_bytes(original + b"\n")
            expect(kit_errors(root), "SHA-256")
            path.write_bytes(original)
        path = kit / "pdd-check.py"
        path.unlink()
        expect(kit_errors(root), "SHA-256")
        path.symlink_to(repo / "scripts/pdd/pdd-check.py")
        expect(kit_errors(root), "SHA-256")

        for name in (".cargo/config.toml", "core/.cargo/config.toml", "core/.cargo/config"):
            for contents in ('[source.crates-io]\nreplace-with="mirror"', '[patch.crates-io]',
                             'source.crates-io.replace-with="mirror"'):
                file_case(name, contents, "overrides", cargo_config_errors)
            file_case(name, '[net]\nretry = 2', check=cargo_config_errors)
            file_case(name, '[invalid', "invalid Cargo", cargo_config_errors)

    print(f"architecture self-test: PASS ({count} cases)")
