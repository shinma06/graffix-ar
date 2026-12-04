# Graffix AR プロジェクト情報

| 項目 | 現在の事実と契約 |
|---|---|
| 目的 | 世界の壁に馴染む昼の顔料・夜の発光、実缶に通じる練習、アートと音楽の WALL DROP を iPhone に届ける。[プロダクト設計](product/PRODUCT_DESIGN.md) |
| 実装契約 | [SPEC-01〜06](specs/README.md) は A 層のシグネチャ、GFXC、UniFFI、画面と受入を規定。[アーキテクチャ](architecture/ARCHITECTURE.md)と[ADR](architecture/ADR/)が担当と理由を記録する |
| 現行アプリ | iOS 27・Swift 6・SwiftUI と RealityKit。端末の壁ロック、スプレー、ローカル作品・地図、シーンとタイムラプスを提供。Simulator の既存 suite は作品詳細4件 |
| 現行コア | `core/` の Rust workspace。Graffix Core は UniFFI 経由で機能を公開する。`graffix-verified::smoke` は実際に保存時刻を飽和加算するコードと caller 定理を検証済み |
| Wave 1 | `graffix-verified` の5モジュールと Graffix Core の保存・描画・収集・地図を並行開発。pending 結線は出荷前に解消 |
| Wave 2 / 3 | Wall Renderer・AVAudioEngine・Core Haptics・Virtual Street Wall、続いて Street / Spray / Map / Feed & Profile とオリジナルの世界カタログ |
| Wave 4 | 実機で缶・壁・人物遮蔽・音を校正し、配信元を接続する段階。権利・位置同意・既存作品の移行を確認 |
| ビルドと合格条件 | [README](../README.md) のコマンドと[受入表](verification/ACCEPTANCE_MATRIX.md)。Kani・Proptest・Miri・iOS 単体テストの導入予定と実機観察を区別する |
| 統合と記録 | worker の feature → develop、独立 reviewer が同一 head の `Rust core (Linux)`・`iOS app (Xcode)`・`Verus PDD and architecture` を確認。develop → main は別 PR。Entire Trail に意図・証跡・所見を記録し、checkpoint は専用非公開 remote に保管 |
