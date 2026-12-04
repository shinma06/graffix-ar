# Graffix AR アーキテクチャ

作品の意味は Rust が決める。Swift はセンサー・OS・GPU・利用者との境界を担当する。Wall と Practice Wall は入力元だけを交換し、保存・表示・再生に同じ作品と Engine を使う。W0 で稼働する証明の範囲はストローク最終時刻。以下は後続 Wave が守る依存方向である。

```mermaid
flowchart TD
  E["E · SwiftUI / Wall・Lens・Map・Blackbook"] --> C["C · Adapters / UniFFI"]
  IO["ARKit / CoreMotion / Practice 入力"] --> C
  C --> B["B · graffix-core / Engine・Work・LiveRaster"]
  B --> A["A · graffix-verified / pure kernels"]
  B --> OUT["FrameOutputF / DirtyPatchF / SensoryFrameF"]
  OUT --> D["D · RealityKit・Metal / AVAudioEngine・Core Haptics"]
  D --> E
  C --> R["WorkRepository"]
  R --> L["Local / Seeded Street Gallery / 将来の remote"]
  F["F · Xcode / Simulator / 実機"] -. 検査 .-> E
  F -. 受入 .-> D
```

| 層 | 所有物 | 主な検査 |
|---|---|---|
| A 純粋な決定 | `core/crates/graffix-verified`。整数・列・状態の契約。時計、浮動小数、乱数源、I/O を持ち込まない | Verus 全入力、変異、seed 安定性 |
| B 組立・状態 | `graffix-core`。センサー値の検査・量子化、履歴、レイヤー、codec、ラスタ、写真以外の再生計画 | unit/integration。後続で Kani / Proptest / Miri |
| C 言語・ネイティブ境界 | `ffi.rs` と生成コード、AR セッション、保存、位置、外部アプリ起動。秒/ms・符号・optional・エラーを明示 | 両 iOS slice、生成差分、adapter fixture |
| D 描画・感覚 | 壁クアッドとシェーダー、音源ノード・触覚プレイヤー。GPU/音声資源の所有と終了処理 | バッファの比較・仮想出力・実機官能 |
| E SwiftUI | ナビゲーション、ローカライズ、表示状態、アクセシビリティ。ドメイン状態は Engine の値を反映 | architecture guard、ViewModel テスト、画面 E2E |
| F 配布・実行 | Xcode プロジェクト、XCFramework、CI、SDK と実機の組合せ | 署名なし build、Simulator の xcresult、実機記録 |

**4 つの継ぎ目**。X1（A→B）は登録 wrapper の必須呼出と禁止式を S2C guard で検査。X2（B↔C）は v3 fixture と Swift bindings の byte drift・型変換を検査。X3（D/E↔実出力）は同じ入力列を仮想壁で再生し、現地で追跡、音、振動を観察。X4（source→artifact）は lock、生成コード、iOS/sim の arm64 slice とアプリのリンクを CI で確認する。[検証マトリクス](../verification/ACCEPTANCE_MATRIX.md)

## 壁の更新と転送

現行 `LiveRaster` は塗った部分だけを再ラスタ化するが、`renderLiveCanvas()` は全 RGBA を渡し、シェルが CGImage で全体を更新する。W1 は変更部分を `DirtyPatchF` として公開する。基準密度 256 px/m、最長辺 2048 px、画像左上が原点、右が壁の +u、下が −v。2048² RGBA8 の全面転送は 16 MiB であり、実機の転送時間は別に測る。

1. `PaintSurface` は premultiplied sRGB RGBA8 と補助面 RGBA8（Metal `rgba8Unorm`、4 B/画素。R＝wetness、G＝metallic、B＝Fluo emissive、A＝255 予約）を同じ座標に保持する。StrokeTiming と同じ canvas time（u32 ms）を使い、タイムラプスは再生位置に対応する canvas time、Lens は常に乾燥済み（R=0）とする。各評価時刻に W1 が材質・塗布時刻から補助値を生成し、乾燥中の領域も dirty に含める。風化は作品全体の uniform、露出・グレインは表示側の演出とする。
2. `DirtyPatchF` は `base_revision, revision: u64`、`full_replace: bool`、面の幅・高さ・矩形 `x,y,w,h: u32`、配置フレーム、色と補助のバイト列を持つ。半開区間、行は密詰め。`w≤W−x`、`h≤H−y` を加算前に確認し、両面のバイト長はともに `4wh`（GPU 転送元の行 stride は adapter で必要に応じ整列）。revision は surface revision。paint 更新と乾燥再評価の各回で1増やす。未評価・変更なしは NoChange、再評価して量子化後の bytes が同じなら空矩形の patch で新 revision のみ通知する。空キャンバスへの遷移は Clear(revision)。u64 枯渇時は新しい surface session を作り全面から再同期する。書き換え・範囲変更・undo・履歴欠落は同一 revision の全面画像を取り直す。
3. 受け手は一度に一件だけ転送する。base が最後に適用した revision と一致した部分更新だけを受け入れ、差分の飛びや転送失敗は全面要求。古い完了は捨て、成功後だけ revision を進める。両面を同じ command buffer の完了で公開する。LowLevelTexture の置換先が別バッファなら既存面をコピーまたは保持済みの全面から復元してから、差分を blit する。
4. Wave 2 で `LowLevelTexture` とシェーダーを SDK でコンパイルし、部分更新後の矩形外に同じ画素が残ることを試験する。W2-A は早期に3–9秒の乾燥再転送を計測し、最終塗布時刻から shader で wetness を導く試作と、同じ時刻での画素・転送 bytes・フレーム時間を比較する。対応経路が使えなければ CPU ミラーに同じ patch を反映し、Metal 合成済みテクスチャを `PhysicallyBasedMaterial` に反映する。どちらも作品の色・順序・保存データは同一。[Apple LowLevelTexture](https://developer.apple.com/documentation/realitykit/lowleveltexture)

## 作品リポジトリ

`WorkRepository` は Swift の I/O 境界。`list(cell?, cursor?) → Page<WorkIndexEntry>`、`body(id) → WorkBody`、`commit(command, expectedRevision, operationID) → Receipt` を契約とする。索引には ID・title・セル・作者公開鍵・作成時刻・反応・アンカー種別を置く。本文は GFXC と別レコードの WallAnchor。地図の一覧で全作品をデコードしない。

- **Local** は既存の `Documents/works/<id>.json` と `.gfxc` を読み、位置なし旧作も一覧に残す。保存時は本文と台帳を同一世代へ書き、成功した index の切替を commit 点にする。中断後は最後の確定世代から読む。重複 operationID には同じ receipt を返す。世代違いは Conflict で再読込する。
- **Seeded Street Gallery** は署名や許諾を装わない架空作品の読み取り専用カタログ。反応等の端末差分は Local に持つ。ID は source と組にし、実在ピンとの衝突を防ぐ。Demo・練習用の台帳とファイルは通常作品から分ける。
- **Remote** は将来の実装点。ページングと書込競合は同じ契約を使い、公開時に壁の許諾・署名・通報/非表示・枠の再検証をサーバーで行う。F1 鍵一覧・移動履歴は要求に含めない。セル問い合わせから地域を推測できる点も公開前の審査対象とする。

## 変更の所有者と影響

| 変更 | 一次担当 | 影響する利用者・同時に確認するもの |
|---|---|---|
| 時間単位・閾値・整数の境界 | W1-A 証明 ∥ W1-B 呼出側 | INTENT・変異・S2C、UI に返る単位、旧作の再生 |
| GFXC のフィールド・レイヤー参照 | W1-B codec、W1-A 境界 | 旧 fixture・未知 chunk・タイムラプス・共有。識別子を再利用しない |
| DirtyPatch / 材質面 | W1-B raster ↔ W2-A renderer | 全画素一致・矩形外保持・undo・退避経路・生成 Swift |
| セッション/仮想入力と時計 | W2-B ↔ W2-A | 同一 tick 列、画面離脱時の停止、W3 の Demo |
| 作品索引・希少性・公開範囲 | W1-B 契約 ↔ W3 Shell | 世代更新の原子性、位置なし作品、重複操作、プライバシー |
| 画面・読み上げ・Zine | W3 各タブ | 安定 AX ID、動的文字サイズ、ROOTS 3章のオフライン閲覧、Simulator 画像 |
| workflow・配布 | 統合担当 | develop と main の head checks、生成差分、独立レビュー |

仕様に影響する修正は参照する SPEC と ADR を先に改訂し、証明済みの意思決定を Swift に複製しない。
