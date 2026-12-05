# 実装契約と並行開発

Graffix AR の体験は[プロダクト設計](../product/PRODUCT_DESIGN.md)、責務は[アーキテクチャ](../architecture/ARCHITECTURE.md)、数値とバイトは下表の SPEC を正本とする。A は整数の判断、B は Graffix Core の本番処理、C は UniFFI、D は描画・物理出力、E は Swift UI、F は受入。各仕様の「A層シグネチャ」が W1-A と W1-B の合流点になる。

| 正本・担当 | A の証明対象 | B の本番呼出・C/D/E への影響 | 反例・受入の目印 |
|---|---|---|---|
| [SPEC-01　噴射と塗膜](SPEC-01-spray-and-ink-physics.md)　A/B | `spray_physics` の7入口 | `spray.rs`、`engine/canvas/raster/live`、音・触覚、二面 | 上向きフレア、余り47999、通常の一筆は垂れ0、20秒で振り残量0、乾燥だけの世代 |
| [SPEC-02　GFXC](SPEC-02-gfxc-codec.md)　A/B | `gfxc_codec::{take,block_len}`、既設 `smoke::bounded_u32_add` | `serialize.rs`、`canvas::StrokeTiming::end_ms`、保存と読込 | 空47 B、切断、非有限値、時刻最大 |
| [SPEC-03　光と鮮度](SPEC-03-lighting-and-wall-lifecycle.md)　A/B/D | `lighting_visibility` の2入口 | `scene.rs`、Wall Renderer の uniform、Street の鮮度 | 未来の生成時刻、pin 解除、昼夜の端 |
| [SPEC-04　収集](SPEC-04-wall-drops-and-locker.md)　A/B/E | `drop_collection` の3入口 | `drop_collection.rs`、repository の取引と Locker | 距離の等号、期限、同一報酬の同時要求 |
| [SPEC-05　地図とリンク](SPEC-05-street-map-and-media-links.md)　A/B/E | `geo_links` の5入口 | `geo.rs`、Map と外部起動 | 極・日付変更線、i64 最小、末尾 LF |
| [SPEC-06　iOS 境界と画面](SPEC-06-ios-experience-uniffi-and-acceptance.md)　B/C/D/E/F | 既定の入口を参照 | `ffi.rs`、生成 Swift、4体験の AX、Simulator | 同一 frame、原子的 patch、現地判定、撮影取消 |

## W1-A ∥ W1-B の進め方

1. 両担当は同じ SPEC commit を記録し、引数順・単位・戻り型のフィールド名・切捨て規則・エラー優先順位を固定する。シグネチャ変更は SPEC の PR で両担当と独立 reviewer が確認後、双方の base に取り込む。
2. **W1-A** は `graffix-verified/src`、INTENT、TCB、mutants、verified floor を担当する。各 pub exec に全域契約・呼出側定理を付け、モジュールごとに exec/contract/overclaim の変異と witness を登録する。B に未結線の実在入口だけを `docs/pdd/s2c-wrappers.json` の `_project.pending_s2c_wiring` に `module::function` として列記する。宣言予定・既結線・証明専用関数は登録しない。
3. **W1-B** は同時に `core/src` の型・I/O・rasterizer・codec・repository・UniFFI・独立 golden と caller 境界試験を実装する。隔離試験は固定の入出力 fixture で組み立てる。A と重複する本番式、仮の成功値を返す出荷用 stub、証明を省く feature は導入しない。A のマージ前も入出力と統合差分を準備できる。本番リンクの最終確認は A が取り込まれた head で行う。
4. 結線 PR は A の実コードを import し、各 SPEC のファイル・wrapper 名で `required_entries` と禁止式・検査例を登録する。同じコミットで該当 pending を外す。Rust の境界差分試験は本番結果そのものと kernel 結果を比較し、空・ゼロ・上限・overflow・失敗時の無変更を含める。各ファイルが同じ module の登録を共有し、smoke の既存結線は保持する。
5. W1 の完了条件は pending が空で、全公開 exec の wrapper・変異・差分試験・receipt が揃い、独立レビューを通ること。W2 は仮想壁と実壁の renderer/音、W3 は4体験と SNS、W4 は現地校正・配信 adapter とリリース受入を担当する。各ゲートの導入状況は[受入表](../verification/ACCEPTANCE_MATRIX.md)で追う。
