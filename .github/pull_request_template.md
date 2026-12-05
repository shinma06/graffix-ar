## 変更

対象 SPEC / ADR と影響する層・呼出側

## 確認

- [ ] CI `Rust core (Linux)`（`cargo test` / `clippy` / iOS 向け `cargo check`）
- [ ] CI `iOS app (Xcode)`（`build-xcframework.sh`・バインディング差分なし・`xcodebuild`）
- [ ] CI `Verus PDD and architecture`（receipt・S2C・Swift 境界・公開ドキュメントの検査）
- [ ] CI `Kani, Miri & Stateright`（有界証明・未定義動作・状態探索）
- 実機（AR・触覚）での確認: 未 / 済（内容）
