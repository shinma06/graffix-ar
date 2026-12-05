"""Temporary-repository regression cases for check-architecture.py --self-test."""

import re
import shutil
import subprocess
import tempfile
from pathlib import Path


def run(publication_errors, kit_errors, cargo_config_errors, kernel_entries, repo):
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
