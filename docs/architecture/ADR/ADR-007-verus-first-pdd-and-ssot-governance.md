# ADR-007　仕様から同じ実行コードを証明する

承認: オーナー一任（2026-12-05 ゼロベース SSOT 方針）

## 背景

再実装された条件式と、本番から到達しない証明では、二つの意図がずれても検出できない。製品名に刷新の世代名を加えると契約の正本も分裂する。

## 決定

正式名は Graffix AR、Graffix Core、Spray Engine、Wall Renderer、GFXC。製品・コメント・UI で刷新世代を表す接尾辞を使わない。先に INTENT・公開シグネチャ・反例を書き、Verus exec を本番 wrapper から呼ぶ。S2C=0 は登録入口に限定し、境界差分試験と変異3種を併用する。

## 影響と確認

W1-A と W1-B の並行作業には公開シグネチャと一時結線リストを使用する。Kani は有界モデル、Proptest は生成サンプル、Miri は選んだ Rust 実行、Virtual Street Simulator E2E は擬似センサーを担当する。実機の質感と音は別途観察し、CI receipt と独立レビューを head に紐付ける。[仕様索引](../../specs/README.md)・[受入表](../../verification/ACCEPTANCE_MATRIX.md)
