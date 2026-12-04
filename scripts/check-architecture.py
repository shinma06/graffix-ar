#!/usr/bin/env python3
"""Check kernel dependencies, Swift domain ownership and publication boundaries."""

import hashlib
import json
import re
import runpy
import subprocess
import sys
import tomllib
from pathlib import Path
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[1]
KERNEL = ROOT / "core/crates/graffix-verified"
KIT = {
    "pdd-check.py": "a8c20839c2283dd0e87b0261d6ce6029c0f0ff5ec0efdd69cfebeacf14dfe10d",
    "pdd-s2c-guard.py": "aec9e2e16c4f09d637491db4cb382f2805cb391a36417be1a07a7f695c5faf84",
    "pdd-install-verus.sh": "5d98a8e87173e7468852f6902ea5b3fed731010851249c457720cf9f7666e3cc",
    "verus-toolchain.json": "7c761a1cddd044eeba20fa7832a7bb5c91a637fd09ebe6273f6280bd42205c24",
}
REGISTRY = "registry+https://github.com/rust-lang/crates.io-index"
LINK = re.compile(
    r"\b(?:https?://|instagram:|spotify:|twitter:|tiktok:|youtube:|soundcloud:|music:)|"
    r"\b(?:x\.com|twitter\.com|instagram\.com|tiktok\.com|youtube\.com|youtu\.be|"
    r"(?:open\.)?spotify\.com|music\.apple\.com|soundcloud\.com|spoti\.fi|instagr\.am|github\.com)\b", re.I
)
SEED_LINKS = {f'"https://example.com/{key}"' for key in ("sample_tokyo_writer", "midnight_can", "wallrunner")}
# Match definitions, including typed closures and computed properties. Ordinary
# stored fields and assignments from generated Rust calls may use these names.
KERNEL_ENTRIES = (
    "distance_gain", "agitation", "deposition", "flare_cone", "drip_step", "wetness", "sensory",
    "take", "block_len", "compute_lighting_state", "compute_wall_freshness", "can_claim_drop",
    "unlock_reward", "has_entitlement", "cell_key", "normalize_heading", "heading_delta",
    "within_radius_approx", "is_valid_key",
)
DOMAIN_NAME = r"`?(?:" + "|".join(n.replace("_", "_?") for n in (*KERNEL_ENTRIES, "haversine_m")) + r")\b`?"
DOMAIN_DECL = re.compile(
    rf"\bfunc\s+{DOMAIN_NAME}|\b(?:let|var)\s+{DOMAIN_NAME}"
    r"(?:\s*:\s*[^={};\n]+)?\s*(?:=\s*\{|\{(?!\s*(?:didSet|willSet)\b))", re.I
)
PRODUCT = r"(?:Graffix[\s_-]+AR|Spray(?:[\s_-]+Engine)?|GFXC|(?:Rust|Graffix)[\s_-]*(?:Core|コア)|Wall[\s_-]+Renderer|UniFFI)"
SEPARATOR = r"[\s_*(`-]*"
VERSION = r"(?:v(?:ersion\s*)?\d+(?:\.\d+)*|\d+\.\d+(?:\.\d+)*)"
DEPENDENCY = re.compile(r"(?<![a-z0-9_-])(?:UniFFI|graffix-core)[ \t]+v?\d+\.\d+(?:\.\d+)?(?![a-z0-9_]|\.\d)", re.I)
SSOT_LABEL = re.compile(
    rf"(?<![a-z0-9]){PRODUCT}{SEPARATOR}{VERSION}(?![a-z0-9])|"
    rf"(?<![a-z0-9]){VERSION}[\s_*)`-]+{PRODUCT}(?![a-z0-9])|"
    r"\blegacy\s+v\d+(?:/v?\d+)*(?![a-z0-9])|"
    r"(?<![a-z0-9_])v\d+\s*作品|フェーズ\s*[0-9]+|"
    r"(?<![a-z0-9_])(?:Finger[ _-]+Write|Blackbook|1-of-1|ROOTS[ _-]+Zine|(?-i:Lens|Stickers))(?![a-z0-9_])|"
    r"(?:concept/VISION|design/phase2)\.md|docs/legacy-ops/|SHIBUYA-FUN-PROJECT", re.I
)
REACTION_HEAT = re.compile(r"\b50\s*\*[^;\n{}]{1,120}?\+\s*125\s*\*")
SWIFT_TOKEN = re.compile(r'//[^\n]*|/\*|(?P<hash>#*)("{3}|")')


def swift_parts(source):
    """Yield code, literals and comments, preserving offsets for diagnostics."""
    pos = 0
    while match := SWIFT_TOKEN.search(source, pos):
        start = match.start()
        yield "code", pos, source[pos:start]
        end = match.end()
        if match[0] == "/*":
            depth = 1
            for block in re.finditer(r"/\*|\*/", source[end:]):
                depth += 1 if block[0] == "/*" else -1
                if depth == 0:
                    end += block.end()
                    break
            else:
                end = len(source)
            kind = "comment"
        elif match[0].startswith("//"):
            kind = "comment"
        else:
            hashes, quotes = match.group("hash", 2)
            stop = quotes + hashes
            escape = "\\" + hashes
            while end < len(source):
                if source.startswith(escape, end):
                    end += len(escape) + 1
                elif source.startswith(stop, end):
                    end += len(stop)
                    break
                else:
                    end += 1
            kind = "literal"
        yield kind, start, source[start:end]
        pos = end
    yield "code", pos, source[pos:]


def swift_errors(path, root):
    source = path.read_text()
    parts = []
    joined = ""
    for kind, pos, value in swift_parts(source):
        # Preserve newlines/columns; declarations may span comments.
        parts.append(value if kind == "code" else re.sub(r"[^\n]", " ", value))
        if kind == "code" and value.strip() not in {"", "+"}:
            joined = ""
        if kind != "literal":
            continue
        line = source.count("\n", 0, pos) + 1
        joined += value.strip('#"')
        if path == root / "Graffix-AR/Map/WorkPinProvider.swift" and value in SEED_LINKS and joined == value[1:-1]:
            continue
        if LINK.search(joined):
            yield f"{path.relative_to(root)}:{line}: construct the link in graffix-core"
    code = "".join(parts)
    for match in DOMAIN_DECL.finditer(code):
        line = code.count("\n", 0, match.start()) + 1
        yield f"{path.relative_to(root)}:{line}: {match[0]} belongs in Rust"
    for match in REACTION_HEAT.finditer(code):
        line = code.count("\n", 0, match.start()) + 1
        yield f"{path.relative_to(root)}:{line}: use the SPEC-03 reaction heat decision"


def kit_errors(root):
    directory = root / "scripts/pdd"
    if directory.is_symlink() or not directory.is_dir():
        yield "scripts/pdd: expected the pinned directory"
        return
    for path in sorted(directory.iterdir()):
        if path.name not in KIT:
            yield f"{path.relative_to(root)}: unexpected vendored entry"
    for name, expected in KIT.items():
        path = directory / name
        if path.is_symlink() or not path.is_file() or hashlib.sha256(path.read_bytes()).hexdigest() != expected:
            yield f"{path.relative_to(root)}: missing or different from the pinned SHA-256"


def public_entries(pdd, tokens, module):
    """Use Rust tokens to retain inline module paths and ignore comments and literals."""
    i = 0
    while i < len(tokens):
        words = pdd.norm_texts(tokens[i:i + 3])
        if len(words) == 3 and words[0] == "mod" and words[2] == "{":
            close = pdd.match_close(tokens, i + 2, len(tokens))
            yield from public_entries(pdd, tokens[i + 3:close], (*module, words[1]))
            i = close + 1
            continue
        if words[0] == "pub":
            j = i + 1
            while j < len(tokens) and tokens[j].text in {"exec", "const", "async"}:
                j += 1
            if j + 1 < len(tokens) and tokens[j].text == "fn" and tokens[j + 1].kind == "ident":
                yield "::".join((*module, pdd.norm_ident(tokens[j + 1])))
        i += 1


def proof_coverage(pdd):
    kit_path = ROOT / "docs/pdd/pdd-kit.json"
    raw = json.loads(kit_path.read_text())
    kit = pdd.parse_config(raw, kit_path, ROOT)
    if kit.root != ROOT or kit.crate_dir != KERNEL or kit.lockfile != ROOT / "core/Cargo.lock":
        yield "pdd-kit.json: proof inputs must match the shipped workspace kernel"
        return
    if kit.installer != ROOT / "scripts/pdd/pdd-install-verus.sh" or kit.toolchain != ROOT / "scripts/pdd/verus-toolchain.json":
        yield "pdd-kit.json: proof must use the pinned installer and toolchain"
        return
    config = json.loads((ROOT / raw["s2c_config"]).read_text())
    wired = {
        f"{wrapper['kernel_module']}::{entry}"
        for wrapper in config["wrappers"].values()
        if wrapper.get("kernel_crate", config["kernel_crate"]) == "graffix_verified"
        for _, entry in wrapper["required_entries"]
    }
    pending = config.get("_project", {}).get("pending_s2c_wiring")
    if not isinstance(pending, list) or not all(isinstance(entry, str) for entry in pending):
        yield "s2c-wrappers.json: expected _project.pending_s2c_wiring list"
        return
    kinds = {}
    for path in kit.mutants_dir.glob("*.json"):
        doc = json.loads(path.read_text())
        for mutant in doc["mutants"]:
            module = pdd.module_path(mutant["file"])
            if module != doc.get("kernel"):
                yield f"{path.name}: mutant source {mutant['file']} does not belong to declared kernel"
            else:
                kinds.setdefault(mutant["file"], set()).add(mutant["kind"])
    public = set()
    src = KERNEL / "src"
    for path in sorted(src.rglob("*.rs")):
        rel = path.relative_to(src)
        module = pdd.module_path(rel.as_posix())
        if rel.as_posix() != "lib.rs":
            missing = {"exec", "contract", "overclaim"} - kinds.get(rel.as_posix(), set())
            if missing:
                yield f"{rel}: missing mutant kinds {sorted(missing)}"
        tokens, _, _ = pdd.strip_test_items(pdd.tokenize(path.read_text()))
        public.update(public_entries(pdd, tokens, (module,) if module else ()))
    for entry in sorted(public - wired - set(pending)):
        yield f"{entry}: missing production S2C wrapper or pending_s2c_wiring entry"
    for entry in sorted(set(pending) - (public - wired)):
        yield f"{entry}: stale or already wired pending_s2c_wiring entry"
    for entry in sorted(wired - public):
        yield f"{entry}: registered S2C kernel has no public executable function"


def publication_errors(root):
    def git_paths(*args):
        result = subprocess.check_output(["git", "ls-files", "-z", *args], cwd=root)
        return sorted(set(result.decode().split("\0")) - {""})

    # Check excluded and untracked decks too, without reading binary contents.
    for name in git_paths("-co", "--", *[f":(icase,glob)**/*.{ext}" for ext in ("pdf", "key", "pptx")]):
        path = root / name
        if path.exists() or path.is_symlink():
            yield f"{name}: PDFs and source decks must stay out of the repository"
    archive = root / "docs/legacy-ops"
    if archive.exists() or archive.is_symlink():
        yield "docs/legacy-ops: retired directory"
    for name in git_paths("-co", "--exclude-standard"):
        path = root / name
        if not path.is_file():
            continue
        if SSOT_LABEL.search(name):
            yield f"{name}: use the canonical document name"
        if path.suffix.lower() not in {".md", ".rs", ".swift", ".py", ".json", ".yml", ".yaml", ".xcstrings"}:
            if not name.startswith(("docs/product/", "docs/architecture/", "docs/specs/", "docs/verification/")):
                continue
        # The guard and its executable test corpus intentionally spell prohibited names.
        if name in {"scripts/check-architecture.py", "scripts/test-architecture.py"}:
            continue
        source = path.read_bytes().decode("utf-8", errors="replace")
        masked = DEPENDENCY.sub(lambda m: " " * len(m[0]), source)
        for match in SSOT_LABEL.finditer(masked):
            line = source.count("\n", 0, match.start()) + 1
            yield f"{name}:{line}: use the canonical product or document name ({match[0]})"
        if path.suffix == ".swift" and name != "Graffix-AR/Generated/graffix_core.swift":
            if Path(name).parts[0] not in {"Graffix-ARTests", "Graffix-ARUITests"}:
                yield from swift_errors(path, root)


def cargo_config_errors(root):
    for directory in (root / ".cargo", root / "core/.cargo"):
        for filename in ("config.toml", "config"):
            path = directory / filename
            if not path.exists():
                continue
            try:
                config = tomllib.loads(path.read_text())
            except (ValueError, OSError) as error:
                yield f"{path.relative_to(root)}: invalid Cargo configuration: {error}"
                continue
            if {"source", "replace-with", "patch", "replace"} & config.keys():
                yield f"{path.relative_to(root)}: source and patch overrides are forbidden"


def check():
    yield from publication_errors(ROOT)
    preflight = [*kit_errors(ROOT), *cargo_config_errors(ROOT)]
    if preflight:
        yield from preflight
        return
    # Run the verified source outside the module search path, without writing a bytecode cache.
    pdd = SimpleNamespace(**runpy.run_path(str(ROOT / "scripts/pdd/pdd-check.py")))
    yield from proof_coverage(pdd)
    if not pdd.has_forbid_unsafe(pdd.tokenize((KERNEL / "src/lib.rs").read_text())):
        yield "graffix-verified/src/lib.rs requires #![forbid(unsafe_code)]"
    manifest = tomllib.loads((ROOT / "core/Cargo.toml").read_text())
    if {"patch", "replace"} & manifest.keys():
        yield "core/Cargo.toml: patch and replace sections are forbidden"
        return
    version = json.loads((ROOT / "scripts/pdd/verus-toolchain.json").read_text())["vstd_version"]
    lock = tomllib.loads((ROOT / "core/Cargo.lock").read_text())
    locked = [p for p in lock["package"] if p["name"] == "vstd"]
    if len(locked) != 1 or locked[0]["version"] != version or locked[0].get("source") != REGISTRY or not re.fullmatch(
        r"[0-9a-f]{64}", locked[0].get("checksum", "")
    ):
        yield "core/Cargo.lock: expected one pinned crates.io vstd with SHA-256 checksum"
        return
    metadata = subprocess.check_output([
        "cargo", "metadata", "--manifest-path", str(ROOT / "core/Cargo.toml"),
        "--format-version", "1", "--locked", "--no-deps",
    ])
    kernel = next(p for p in json.loads(metadata)["packages"] if Path(p["manifest_path"]).parent == KERNEL)
    deps = kernel["dependencies"]
    if len(deps) != 1 or not all((
        deps[0]["name"] == "vstd", deps[0]["req"] == "=" + version,
        deps[0]["kind"] is None, deps[0]["target"] is None, not deps[0]["optional"],
        deps[0]["source"] == REGISTRY,
    )):
        yield "graffix-verified: the only dependency must be unconditional, exactly pinned crates.io vstd"


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        tests = runpy.run_path(str(ROOT / "scripts/test-architecture.py"))
        tests["run"](publication_errors, kit_errors, cargo_config_errors, KERNEL_ENTRIES, ROOT)
    elif sys.argv[1:]:
        sys.exit("usage: check-architecture.py [--self-test]")
    else:
        errors = list(check())
        for error in errors:
            print(error, file=sys.stderr)
        print(f"architecture: {'FAIL' if errors else 'PASS'} ({len(errors)} violations)")
        sys.exit(bool(errors))
