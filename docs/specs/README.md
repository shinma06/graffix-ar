# 仕様索引と実装責任

[プロダクト設計](../product/PRODUCT_DESIGN.md) が iPhone での描画・鑑賞体験を定め、この仕様書群がその実装契約を定める。担当者は着手前にこの表と対象 SPEC、その入出力を使う隣の SPEC を読む。層とデータの所有者は [アーキテクチャ](../architecture/ARCHITECTURE.md)、採用の理由は [ADR](../architecture/ADR/) に記録する。歴史的な比較資料 [phase2](../design/phase2.md) の D1–D12 は下表の ADR で解決した。

承認: オーナー一任（2026-12-04）。D5 の実在壁の提携・許諾と remote backend の選定は **ローカル先行採用・将来接続時確認** とする。

## 仕様 → 証明 → 本番 → 受入

| 契約 | A 層で証明する命題 / 主担当 | B/C/D/E の実装点 / 引継ぎ | 合格証跡 |
|---|---|---|---|
| [01 噴射・材質](SPEC-01-spray-and-material-physics.md) | `spray_physics` の比率・単調性・有限な粒数 / W1-A | `spray.rs, live.rs, raster.rs` W1-B → W2-A の壁材・音響 → W3 Wall | 増分＝全面、固定 seed、音・触覚共通 frame |
| [02 GFXC](SPEC-02-gfxc-v4-codec.md) | `gfxc_codec` の cursor/長さ/終端 / W1-A | `serialize.rs, canvas.rs` W1-B → C 保存/再生 | 旧版 fixture、全切断点、未知 TLV、誤 CRC |
| [03 風化](SPEC-03-buff-weathering-and-lifespan.md) | `buff_decay` の期限・反応上限・単調性 / W1-A | B の visibility → W2-A shader / W3 Lens・Map | 固定時計の境界、失効永続化 |
| [04 台帳](SPEC-04-scarcity-ledger.md) | `scarcity` の遷移と保存則 / W1-A | W1-B 一点物・ステッカー → W3 Local / Wall / Inventory | 同時実行・失敗再試行・再起動 |
| [05 位置・参照](SPEC-05-geo-anchor-and-external-links.md) | `geo_links` の整数格子・heading・文字集合 / W1-A | W1-B `geo.rs` → W2-B adapter → W3 Map / Lens | 日付変更線・固定 host・権限拒否 |
| [06 シェル・受入](SPEC-06-shell-ux-audio-and-acceptance.md) | 01–05 の確定値を利用、Swift に証明対象を移植しない | W2-A 描画/感覚、W2-B Practice/Demo、W3 4タブ | 生成差分、adapter assertions、XCUITest、実機票 |

W0 の稼働例は `StrokeTiming::end_ms → smoke::bounded_u32_add`。上表に挙げた5個の機能カーネルとネイティブ画面は計画であり、W0 の証明件数に含まれない。[実行対象と未検証範囲](../verification/ACCEPTANCE_MATRIX.md)・[稼働中の INTENT](../pdd/INTENT-001-graffix-verified.md)

## 判断事項との対応

| 判断 | 採用 | 記録 |
|---|---|---|
| D1 / D2 | A＋対応地 B、Google の VPS/Cloud Anchors は採用を見送る | [ADR-001](../architecture/ADR/ADR-001-dual-tier-spatial-anchor.md) |
| D3 / D4 / D5 | Local＋Seeded、公開は P1、許諾確認済みとローカルの私設・サンプルを区別 | [ADR-006](../architecture/ADR/ADR-006-local-first-repository-and-privacy-links.md) |
| D6 / D7 / D8 / D9 | M1、X→Instagram→TikTok→YouTube、L2、N2＋F1 | [ADR-006](../architecture/ADR/ADR-006-local-first-repository-and-privacy-links.md) |
| D10 / D11 / D12 | S0/S2/S3、写真 S1 は保留、オリジナルのベクター/手続き素材 | [ADR-005](../architecture/ADR/ADR-005-scarcity-ledger-and-buff-decay.md)・[ADR-004](../architecture/ADR/ADR-004-gfxc-v4-multilayer-materiality.md) |
| 表示・音・検証 | DirtyRect と材質面、手続き音響、Verus と共通 Practice Wall | [ADR-002](../architecture/ADR/ADR-002-dirty-rect-wall-shader.md)・[ADR-003](../architecture/ADR/ADR-003-procedural-acoustic-spray-engine.md)・[ADR-007](../architecture/ADR/ADR-007-verus-first-pdd-and-practice-wall-verification.md) |

## 並行開発で契約を変えるとき

SPEC-01〜05 の「A層シグネチャ」で Rust 型・単位・失敗値・本番 wrapper と S2C ペアを凍結した。**W1-A ∥ W1-B は同時に着手できる。** A は INTENT・実行関数・変異、B は指定パスの wrapper・利用箇所・境界差分テストと既存 fixture を担当する。独立ブランチでの A 未結線項目は `s2c-wrappers.json` の `_project.pending_s2c_wiring` に `module::entry` で明示する。B の結合時に同一エントリを実 wrapper へ移し、同じ seed/fixture で両者を確認する。W2/W3 は決定的 fixture を用いて adapter/UX を開発し、結合時に本物の Engine で同じケースを再実行する。境界値や永続形式を変える PR には影響する SPEC と移行例、独立 reviewer、変更前に失敗する証跡を添える。
