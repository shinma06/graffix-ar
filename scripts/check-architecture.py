#!/usr/bin/env python3
"""Check kernel dependencies, Swift domain ownership and publication boundaries."""

import hashlib
import json
import plistlib
import re
import runpy
import subprocess
import sys
import tomllib
from collections import Counter
from pathlib import Path
from types import SimpleNamespace
from xml.parsers.expat import ExpatError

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
    """Yield source spans; interpolated expressions (including nested strings) are Swift code."""
    expr_token = re.compile(SWIFT_TOKEN.pattern + r"|[()]")

    def code(pos, depth=0):
        pattern = expr_token if depth else SWIFT_TOKEN
        while match := pattern.search(source, pos):
            start, end = match.span()
            yield "code", pos, source[pos:start]
            if match[0] in {"(", ")"}:
                depth += 1 if match[0] == "(" else -1
                yield "code", start, source[start:end]
                if not depth:
                    return end
            elif match[0].startswith("//"):
                yield "comment", start, source[start:end]
            elif match[0] == "/*":
                nesting = 1
                for block in re.finditer(r"/\*|\*/", source[end:]):
                    nesting += 1 if block[0] == "/*" else -1
                    if not nesting:
                        end += block.end()
                        break
                else:
                    end = len(source)
                yield "comment", start, source[start:end]
            else:
                hashes, quotes = match.group("hash", 2)
                stop, escape = quotes + hashes, "\\" + hashes
                while end < len(source):
                    if source.startswith(escape + "(", end):
                        end += len(escape) + 1
                        yield "literal", start, source[start:end]
                        start = end = yield from code(end, 1)
                    elif source.startswith(escape, end):
                        end += len(escape) + 1
                    elif source.startswith(stop, end):
                        end += len(stop)
                        break
                    else:
                        end += 1
                yield "literal", start, source[start:end]
            pos = end
        yield "code", pos, source[pos:]
        return len(source)

    yield from code(0)


NETWORK_API = re.compile(
    r"\b(?:URLSession\w*|NSURLSession\w*|NSURLConnection|CFNetwork|CFHTTPStream\w*|"
    r"NWConnection\w*|nw_connection_\w+|FoundationNetworking|AppTrackingTransparency|"
    r"ATTrackingManager|ASIdentifierManager|AsyncImage|NWListener|NWBrowser|NWPathMonitor|"
    r"WKWebView|SFSafariViewController|URLRequest|MCSession|CKContainer|NSUbiquitousKeyValueStore|"
    r"AdSupport|SKAdNetwork|CFSocket\w*)\b|\bimport\s+(?:(?:typealias|struct|class|enum|protocol|let|var|func)\s+)?`?Network\b|"
    r"\bDarwin\s*\.\s*(?:connect|bind|listen|accept|sendto|recvfrom)\b|\b(?:socket|socketpair)\s*\("
)
COLOR_TYPE = r"\b(?:SwiftUI\.|UIKit\.|CoreGraphics\.)?(?:UI|CG)?Color"
RAW_COLOR = re.compile(
    rf"#colorLiteral\s*\(|(?:{COLOR_TYPE}\s*(?:\.\s*init\s*)?|:\s*{COLOR_TYPE}\s*=\s*\.\s*init\s*)\(\s*"
    r"(?:\.\w+\s*,\s*)?(?:red|hue|rgb|white|srgbRed|displayP3Red|gray)\s*:|"
    rf"{COLOR_TYPE}\s*\.\s*(?:red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|white|black)\b"
)
DEBUG_FIXTURE = re.compile(r"\b(?:ShareReceipt|openSimulation|UITestWorkFixtures|GraffixStreetUITest|"
                           r"GraffixUITestSeedWorks|isSimulation|teleport|StreetSimulation|StreetSimulationPanel|"
                           r"UITestClock|GRAFFIX_SIMULATION|GRAFFIX_UITEST_WORKS)\b")
PROCESS_INPUT = re.compile(r"\bProcessInfo`?\s*\.\s*`?processInfo`?\s*\.\s*`?(?:arguments|environment)\b")


def release_condition(expr):
    """Evaluate DEBUG as false. Unknown Swift platform/build predicates can take either value."""
    expr = expr.strip()
    depth = 0
    cuts = {"||": [], "&&": []}
    for i, char in enumerate(expr):
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
        elif depth == 0 and expr[i:i+2] in cuts:
            cuts[expr[i:i+2]].append(i)
    for op in ("||", "&&"):
        if cuts[op]:
            i = cuts[op][0]
            a, b = release_condition(expr[:i]), release_condition(expr[i+2:])
            return {x or y if op == "||" else x and y for x in a for y in b}
    if expr.startswith("!"):
        return {not v for v in release_condition(expr[1:])}
    if expr.startswith("(") and expr.endswith(")"):
        return release_condition(expr[1:-1])
    return {False} if expr == "DEBUG" else {False, True}


def app_swift_errors(name, code, with_literals):
    for pattern, diagnostic in ((NETWORK_API, "direct networking or tracking API"),
                                (RAW_COLOR, "define screen colors in StreetTheme")):
        if pattern is RAW_COLOR and name == "Graffix-AR/UI/Theme/StreetTheme.swift":
            continue
        for match in pattern.finditer(code):
            yield f"{name}:{code.count(chr(10), 0, match.start()) + 1}: {diagnostic}"

    # Each conditional chain remembers the parent branch and whether a Release
    # build could still reach a later #elseif/#else. Keep launch keys in strings.
    stack = []
    reachable = True
    release_code = []
    for line, (source, literals) in enumerate(zip(code.split("\n"), with_literals.split("\n")), 1):
        directive = re.match(r"\s*#(if|elseif|else|endif)\b(.*)", source)
        if directive:
            kind, expr = directive.groups()
            if kind == "if":
                parent, pending = reachable, reachable
            elif stack:
                parent, pending = stack.pop()
            else:
                yield f"{name}:{line}: unmatched Swift conditional"
                continue
            if kind in {"if", "elseif"}:
                values = release_condition(expr)
                reachable = pending and True in values
                stack.append((parent, pending and False in values))
            elif kind == "else":
                reachable = pending
                stack.append((parent, False))
            else:
                reachable = parent
        if reachable and DEBUG_FIXTURE.search(literals):
            yield f"{name}:{line}: isolate simulation fixtures with DEBUG"
        release_code.append(source if reachable and not directive else "")
    code = "\n".join(release_code)
    for match in PROCESS_INPUT.finditer(code):
        yield f"{name}:{code.count(chr(10), 0, match.start()) + 1}: isolate simulation inputs with DEBUG"


def swift_errors(path, root):
    source = path.read_text()
    parts = []
    with_literals = []
    joined = ""
    for kind, pos, value in swift_parts(source):
        # Preserve newlines/columns; declarations may span comments.
        masked = re.sub(r"[^\n]", " ", value)
        parts.append(value if kind == "code" else masked)
        with_literals.append(masked if kind == "comment" else value)
        if kind == "code" and value.strip() not in {"", "+"}:
            joined = ""
        if kind != "literal":
            continue
        line = source.count("\n", 0, pos) + 1
        joined += value.strip('#"')
        if LINK.search(joined):
            yield f"{path.relative_to(root)}:{line}: construct the link in graffix-core"
    code = "".join(parts)
    name = path.relative_to(root).as_posix()
    if name.startswith("Graffix-AR/"):
        yield from app_swift_errors(name, code, "".join(with_literals))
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
    for name in git_paths("-co", "--", *[f":(icase,glob)**/*.{ext}" for ext in ("pdf", "key", "keynote", "ppt", "pptx")]):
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


def core_dependency_errors(manifest):
    allowed = {"graffix-verified", "serde", "serde_json", "uniffi"}
    direct = manifest.get("dependencies", {})
    for name in sorted(allowed - direct.keys()):
        yield f"core/Cargo.toml: missing production dependency {name}"
    tables = [direct, *(target.get("dependencies", {}) for target in manifest.get("target", {}).values())]
    for table in tables:
        for name, spec in table.items():
            if isinstance(spec, dict) and spec.get("workspace"):
                spec = manifest.get("workspace", {}).get("dependencies", {}).get(name, {})
            detail = spec if isinstance(spec, dict) else {}
            if name not in allowed or detail.get("package", name) != name:
                yield f"core/Cargo.toml: unexpected production dependency {name} ({detail.get('package', name)})"
            elif name == "graffix-verified" and detail.get("path") != "crates/graffix-verified":
                yield "core/Cargo.toml: production dependency graffix-verified must use the workspace kernel"
            elif name != "graffix-verified" and {"git", "path", "registry"} & detail.keys():
                yield f"core/Cargo.toml: production dependency {name} must use crates.io"


def rust_network_errors(root, pdd):
    for directory in (root / "core/src", root / "core/crates/graffix-verified/src"):
        modules = {path.relative_to(directory).as_posix(): pdd.strip_test_items(pdd.tokenize(path.read_text()))
                   for path in directory.rglob("*.rs")}
        if not modules:
            continue
        _, test_only = pdd.module_files(modules)
        for module in sorted(modules.keys() - test_only):
            path = directory / module
            tokens = modules[module][0]
            words = pdd.norm_texts(tokens)
            aliases = {"std"} | {words[i+2] for i in range(len(words)-2) if words[i:i+2] == ["std", "as"]}
            for i, word in enumerate(words[:-2]):
                if word not in aliases or words[i+1] != "::":
                    continue
                j = i + 2
                if words[j] == "{":
                    # Only root imports count in use std::{io::{self, Read}, net as network}.
                    end = pdd.match_close(tokens, j, len(tokens))
                    j += 1
                    while j < end:
                        if words[j] == "net" and words[j-1] in {"{", ","}:
                            break
                        if words[j] == "{":
                            j = pdd.match_close(tokens, j, end)
                        j += 1
                if words[j] == "net":
                    yield f"{path.relative_to(root)}:{tokens[j].line}: std::net in production Rust"


def privacy_errors(root):
    path = root / "Graffix-AR/PrivacyInfo.xcprivacy"
    try:
        manifest = plistlib.loads(path.read_bytes())
    except (OSError, ValueError, plistlib.InvalidFileException, ExpatError):
        yield "Graffix-AR/PrivacyInfo.xcprivacy: missing or invalid plist"
        return
    if not isinstance(manifest, dict) or manifest.get("NSPrivacyTracking") is not False:
        yield "PrivacyInfo.xcprivacy: NSPrivacyTracking must be the boolean false"


def notice_errors(root, packages):
    expected = Counter()
    for pkg in packages:
        name, version = pkg["name"], pkg["version"]
        if name in {"graffix-core", "graffix-verified"} and "source" not in pkg:
            continue
        if pkg.get("source") != REGISTRY or not re.fullmatch(r"[0-9a-f]{64}", pkg.get("checksum", "")):
            yield f"core/Cargo.lock: {name} {version} requires crates.io source and SHA-256"
        expected[name, version] += 1
    path = root / "THIRD_PARTY_NOTICES.md"
    if not path.is_file():
        yield "missing THIRD_PARTY_NOTICES.md"
        return
    row = re.compile(r"\| \[([\w-]+)\]\(https://crates\.io/crates/\1/([^\s)]+)\) \| \2 \| `[^`|]+` \|")
    actual = Counter()
    for line in path.read_text().splitlines():
        if match := row.fullmatch(line):
            actual[match.groups()] += 1
        elif re.match(r"^\s*\|\s*\[", line):
            yield "THIRD_PARTY_NOTICES.md: malformed crate notice"
    for label, difference in (("missing", expected - actual), ("unexpected", actual - expected)):
        for name, version in sorted(difference):
            yield f"THIRD_PARTY_NOTICES.md: {label} {name} {version}"


def check():
    yield from publication_errors(ROOT)
    yield from privacy_errors(ROOT)
    preflight = [*kit_errors(ROOT), *cargo_config_errors(ROOT)]
    if preflight:
        yield from preflight
        return
    # Run the verified source outside the module search path, without writing a bytecode cache.
    pdd = SimpleNamespace(**runpy.run_path(str(ROOT / "scripts/pdd/pdd-check.py")))
    yield from proof_coverage(pdd)
    yield from rust_network_errors(ROOT, pdd)
    if not pdd.has_forbid_unsafe(pdd.tokenize((KERNEL / "src/lib.rs").read_text())):
        yield "graffix-verified/src/lib.rs requires #![forbid(unsafe_code)]"
    manifest = tomllib.loads((ROOT / "core/Cargo.toml").read_text())
    yield from core_dependency_errors(manifest)
    if {"patch", "replace"} & manifest.keys():
        yield "core/Cargo.toml: patch and replace sections are forbidden"
        return
    version = json.loads((ROOT / "scripts/pdd/verus-toolchain.json").read_text())["vstd_version"]
    lock = tomllib.loads((ROOT / "core/Cargo.lock").read_text())
    yield from notice_errors(ROOT, lock["package"])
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
        tests["run"](publication_errors, kit_errors, cargo_config_errors, core_dependency_errors, rust_network_errors,
                     privacy_errors, notice_errors, KERNEL_ENTRIES, ROOT)
    elif sys.argv[1:]:
        sys.exit("usage: check-architecture.py [--self-test]")
    else:
        errors = list(check())
        for error in errors:
            print(error, file=sys.stderr)
        print(f"architecture: {'FAIL' if errors else 'PASS'} ({len(errors)} violations)")
        sys.exit(bool(errors))
