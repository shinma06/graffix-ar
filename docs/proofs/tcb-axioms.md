# 証明の信頼境界

証明対象は時刻加算と SPEC-01〜05 の19個の A 層入口。全域の整数算術、bit 操作、バイト列の文法について、実行コードの事後条件と呼出側定理を Verus で検査する。プロジェクト固有の公理は0件。[INTENT-001](../pdd/INTENT-001-graffix-verified.md)・[6 層と 4 境界](../architecture/ARCHITECTURE.md)

| ID | 検証系が前提とすること | ずれを検出する別経路 |
|---|---|---|
| TCB-01 | Verus 0.2026.11.29.f823b28、Z3 4.16.0 の意味論と判定 | 配布物の SHA-256、独立に書いた呼出側定理と変異、20 seed で照合 |
| TCB-02 | rustc 1.100.0 向け Verus と固定 vstd の整数型・ghost 消去 | exact pin と lock 一致、Cargo の通常ビルドで境界値を実行 |
| TCB-03 | 証明と出荷物のソースが同じ | 全 crate の anti-cheat、wrapper の必須エントリ・禁止式、iOS 両 slice の生成 |
| TCB-04 | 呼出側はデコード済みの時刻列から最後の値を選ぶ | 時刻あり・なしの独立 fixture と再生テスト。定理は時刻列の取得まで含まない |
| TCB-05 | ファイルの永続化、時刻供給、浮動小数変換、SDK 出力、センサーは境界の外にある | Wave 1 の property/harness、Wave 2–3 の adapter・実機受入に割り当てる |
| TCB-06 | 通常ビルドの crates.io vstd と Verus 配布物同梱 vstd が同じ版で意味的に一致する | version は照合する。両ソースの同一性は仮定。Cargo.lock の registry/checksum と配布 zip の SHA-256 を別々に検査 |
| TCB-07 | scripts/pdd の4ファイル、scripts/check-architecture.py、PDD 設定と .github/workflows/pdd-verus.yml / ci.yml が意図した gate を実行する | vendor の固定 SHA-256、両 checker の self-test、CI receipt と独立レビュー。変更時は guard 自身と required checks もレビュー |
| TCB-08 | 端末の時計・位置は未認証。高水位は永続ストアの連続性に依存する | SPEC-04 の時計巻戻し・再起動・並行照会を試す。時計の先送り・ストア復元はローカル保証外。共有権利はサーバー検証時刻で確定 |

数値の証明、構造検査、サンプル試験、実機観察は各々対象を記して報告する。既知の失敗や時間切れを証明成功として集計しない。[受入表](../verification/ACCEPTANCE_MATRIX.md)

LCG の語消費と霧の座標、GFXC の wire fixture と CRC、緯度経度の浮動小数変換と球面距離、HTTPS 宛先の生成、収集の永続取引は B の責務。A の境界ベクトル・分布試験と、B の本番呼出を通す検査は証跡を分ける。S2C=0 の対象は時刻加算と SPEC-01〜05 の19入口を合わせた登録済み20入口である。[結線表](../pdd/s2c-wrappers.json)
