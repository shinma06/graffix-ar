# Graffix AR プロジェクト情報

| 項目 | 現在の事実と参照先 |
|---|---|
| 目的 | iPhone でグラフィティを体験する。地域を問わず、壁との距離・角度、塗膜の変化、噴射音・触覚から描く手応えを得る |
| 文化と作法 | Blackbook の ROOTS はヒップホップの4要素、Street Code & Legal Walls、Craft Philosophy を扱う。全章を端末内で読める |
| 設計の正本 | [プロダクト設計](product/PRODUCT_DESIGN.md) が目的と体験、[仕様書群](specs/README.md) が実装契約を定める |
| 設計の判断記録 | [アーキテクチャと責任分界](architecture/ARCHITECTURE.md)、[ADR](architecture/ADR/) |
| 実装の現在地 | Rust workspace `core/`。`graffix-core` は UniFFI 経由で現行の描画・保存・再生・地図計算を提供。`graffix-verified` はストローク終了時刻の飽和加算を証明。iOS 27 の Swift 6 / SwiftUI / RealityKit ARView は現行3タブ |
| 次の Wave | Spray v3 / GFXC v4、Lens・Practice Wall・Blackbook と ROOTS の実装。W0 で固定した仕様・受入条件から着手 |
| ビルド | `scripts/build-xcframework.sh`、Xcode スキーム `Graffix-AR`。詳細は [README](../README.md) |
| head の検査 | CI の `Rust core (Linux)` と `iOS app (Xcode)`、PDD の `Verus PDD and architecture`。Verus/変異と S2C は登録 kernel と wrapper の範囲 |
| 受入 | 現行 Simulator はシードした作品詳細を試験。後続の機械ゲートと、LiDAR iPhone で人が観察する条件は[受入表](verification/ACCEPTANCE_MATRIX.md) |
| 統合 | `shinma06/graffix-ar`。作業前に specs を読み、担当 worker が feature → develop へ PR、独立 reviewer が検査・統合し、develop → main は別 PR で昇格。全セッションで自己マージ禁止 |
| 記録 | コーディネーターが Entire Trail に意図・担当・PR・証跡を対応させる。セッション checkpoint は private `shinma06/entire-checkpoints`。運用は [AGENTS.md](../AGENTS.md) |
