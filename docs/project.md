# Graffix AR プロジェクト情報

| 項目 | 現在の事実と契約 |
|---|---|
| 目的 | 世界の壁に馴染む昼の顔料・夜の発光、実缶に通じる練習、アートと音楽の WALL DROP を iPhone に届ける。[プロダクト設計](product/PRODUCT_DESIGN.md) |
| 実装契約 | [SPEC-01〜06](specs/README.md) は A 層のシグネチャ、GFXC、UniFFI、画面と受入を規定。[アーキテクチャ](architecture/ARCHITECTURE.md)と[ADR](architecture/ADR/)が担当と理由を記録する |
| 現行アプリ | iOS / iPadOS 27.0 以上・Swift 6・SwiftUI と RealityKit。Street・Spray・Map・Feed & Profile が作品、DROP、装備状態を共有する。LiDAR のシーン深度・人物遮蔽は ARKit の対応機能を選択。iPad 横向き対応。仮想壁での Simulator の UI テストは作品スタジオ4件、Street・Spray 4件、タブ横断4件（公開作品の削除・最大文字サイズの操作を含む） |
| 現行コア | `core/` の Rust workspace。Graffix Core は UniFFI 経由で機能を公開する。時刻加算と SPEC-01〜05 の19入口を `graffix-verified` の実行コードに接続し、呼出側の定理を検証 |
| Wave 1 | Graffix Core の保存・描画・収集・地図から20入口を呼び出す。S2C の登録と境界差分試験が全入口を対象とする |
| Wave 2 / 3 | Wall Renderer・AVAudioEngine・Core Haptics・Virtual Street Wall、続いて Street / Spray / Map / Feed & Profile とオリジナルの世界カタログ |
| Wave 4 | 実機で缶・壁・人物遮蔽・音を校正し、配信元を接続する段階。権利・位置同意・既存作品の移行を確認 |
| ビルドと合格条件 | Rust で Proptest、専用 CI で Stateright の削除・装備2モデル、Kani の20ハーネス、Miri のカーネル27件と選定39件を実行する。Xcode CI は iOS 27.0 の 17 Pro と SE で各84件（単体72件・引数展開後78ケース、UI 12件）を実行する。Metal の9構成と湿潤タイル転送量、Release の実行ファイルと Privacy Manifest を検査する。物理センサー・人物遮蔽・音と触覚は実機で観察する。[手順](../README.md)・[受入表](verification/ACCEPTANCE_MATRIX.md) |
| 統合と記録 | worker の feature → develop、独立 reviewer が同一 head の `Rust core (Linux)`・`iOS app (Xcode)`・`Verus PDD and architecture`・`Kani, Miri & Stateright` を確認。develop → main は別 PR。Entire Trail に意図・証跡・所見を記録し、checkpoint は専用非公開 remote に保管 |

## 開発環境と署名

Apple Silicon Mac、Xcode 27 以上、Rust stable を使用する。XCFramework の再生成、UniFFI バイト一致検査、Simulator と実機の実行手順は [README のビルド手順](../README.md#ローカルと実機でビルドする)を参照。実機署名は開発者自身の Team で行い、CLI では Team と Bundle ID をビルド時に指定できる。機能別の権限と LiDAR の有無による違いは [対応端末・OS](../README.md#対応端末os)にまとめた。
