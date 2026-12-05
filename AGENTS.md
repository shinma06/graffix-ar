# Graffix AR

Graffix AR is a region-agnostic iOS 27 app for making street art on walls and discovering artists, music and WALL DROPs. The four experiences are Street, Spray, Map and Feed & Profile. The authoritative product design and implementation contracts are `docs/product/PRODUCT_DESIGN.md` and `docs/specs/`. Before changing behavior, read the product design, the spec index and applicable numbered specs, the related ADRs, and `docs/verification/ACCEPTANCE_MATRIX.md`. Product facts and build instructions are in `docs/project.md` and `README.md`.

## Work and integration

- One coordinator scopes each task to one worker, worktree, feature branch from `develop` and PR targeting `develop`. The coordinator records intent, scope, specs, evidence and findings on the corresponding Entire Trail/change. Keep checkpoints private.
- A worker may push its own feature branch. Workers never push to `main`, `master` or `develop`, force-push shared branches, or merge. A reviewer independent of the PR author reviews and integrates the green head. This applies to every session and provider, including the coordinator's own PRs.
- Feature integration and the separate `develop → main` promotion PR require green `Rust core (Linux)`, `iOS app (Xcode)`, `Verus PDD and architecture`, and `Kani, Miri & Stateright` on the reviewed head. Repair failing checks. Report which gates ran, which planned gates do not yet exist, and which device observations are pending.
- Stay within task scope. Explain any additional files needed in the PR. Escalate unresolved product choices to the owner with alternatives; use the accepted ADRs for settled decisions.
- Write PRs, UI, README and engineering docs in Japanese. Agent-only instructions are English. Use the canonical names Graffix AR, Graffix Core, Spray Engine, Wall Renderer and GFXC in prose, source comments and UI. Keep PDFs and source decks outside the repository. Bundle only original showcase art and audio.

## Proof-driven development

Put discrete rules and bounds in `core/crates/graffix-verified` with `#![forbid(unsafe_code)]` and only exactly pinned `vstd`. Before implementing a new rule, write its INTENT and caller-facing contract with minimal preconditions. Verify the same executable code that `graffix-core` calls. Register its production wrapper, forbidden spellings and exec/contract/overclaim mutants. Every S2C wrapper must have boundary differential tests asserting that its production result equals its kernel result, including overflow and empty or zero cases where applicable. Use the agreed A-layer signatures and pending wiring protocol in docs/specs/README.md. Keep the verified-count floor current. Review the receipt and TCB with the spec. S2C=0 is scoped to the registered production entry points.

Keep sensor conversion, pure rendering and orchestration in their assigned layers. The Swift shell handles OS I/O and presentation. Use the existing rasterizer for AR, practice, preview and replay. Use the single GFXC layout and independent wire fixtures. Preserve existing works through the separately tested import before switching storage. Keep the ordinary Rust toolchain and dependencies stable and current. Update Verus, vstd, rustc for proofs, hashes and lockfile together.

## Build and test

From the repository root:

```bash
python3 scripts/pdd/pdd-check.py --config docs/pdd/pdd-kit.json --verify --mutations --seeds 1..20
python3 scripts/pdd/pdd-s2c-guard.py --config docs/pdd/pdd-kit.json
python3 scripts/check-architecture.py --self-test
python3 scripts/check-architecture.py
python3 scripts/check-kani-summary.py --self-test
python3 scripts/check-release-bundle.py --self-test
cargo test --manifest-path core/Cargo.toml --locked --workspace
cargo test --manifest-path core/Cargo.toml --locked --test state_machine -- --nocapture
cargo kani --manifest-path core/Cargo.toml --lib --workspace --default-unwind 5 --output-format terse | python3 scripts/check-kani-summary.py
./scripts/check-miri.sh
cargo clippy --manifest-path core/Cargo.toml --locked --workspace --all-targets --all-features -- -D warnings
cargo check --manifest-path core/Cargo.toml --locked -p graffix-core --lib --target aarch64-apple-ios
cargo check --manifest-path core/Cargo.toml --locked -p graffix-core --lib --target aarch64-apple-ios-sim

# macOS + Xcode 27
./scripts/build-xcframework.sh
git diff --exit-code -- Graffix-AR/Generated
xcodebuild build -project Graffix-AR.xcodeproj -scheme Graffix-AR \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
xcodebuild build -configuration Release -project Graffix-AR.xcodeproj -scheme Graffix-AR \
  -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO
xcodebuild build -project Graffix-AR.xcodeproj -scheme Graffix-AR \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

Commit `Graffix-AR/Generated/graffix_core.swift` byte-for-byte as generated, including trailing whitespace. When bumping UniFFI regenerate inside `core/` as the build script does. Run `scripts/check-release-bundle.py` (with `--self-test`) on the Release app bundle and all 72 unit tests (78 parameter-expanded cases) and 12 UI tests on both iOS 27.0 Simulator models, iPhone 17 Pro and iPhone SE (3rd generation). The suites cover Street, Spray, Map and Feed & Profile, including claims, locker equipment, imported works, Metal pixels and tile uploads, timelapse export and a deterministic Reel share destination. Device acceptance covers ARKit vertical planes, LiDAR, outdoor geotracking, physical sound and haptics.

## Entire Trails and credentials

In a new worktree, enable Entire capture for the active provider using its supported session hooks and the existing private checkpoint remote. Check `entire status --detailed` for the dedicated private `shinma06/entire-checkpoints` destination and `entire session current` for agent capture. If a newer Entire CLI reports a conflict with the already configured dedicated remote, preserve that remote and verify the active agent's hooks/session. Keep `.devin/hooks.v1.json`, `.entire/.gitignore` and `.entire/settings.json` tracked; keep local settings and transcripts out of the app repository. Never send checkpoints to `origin` or commit credentials.
