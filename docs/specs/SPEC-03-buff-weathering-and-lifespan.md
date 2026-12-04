# SPEC-03　作品の風化と寿命

`compute_visibility(created_at_ms:u64, heart_count:u32, fire_count:u32, now_ms:u64) → VisibilityState` は壁時計を引数で受ける純粋関数。一日は固定 86,400,000 ms。公開面の時間には Unix ms を使い、タイムラプスのキャンバス時間とは混ぜない。GFXC v3 の Unix 秒を使う旧作は `saturating_mul(1000)` で変換する。以下は製品の初期設定値であり、実世界の塗料の寿命を表す値ではない。

```text
hour      = 3_600_000
life_ms   = (168 + 6*min(heart_count,28) + 12*min(fire_count,28)) * hour
age_ms    = now_ms.saturating_sub(created_at_ms)
elapsed   = min(age_ms, life_ms)
remaining = life_ms - elapsed
weathering_bps = elapsed * 10_000 / life_ms
opacity_bps    = 10_000 - weathering_bps
phase = if remaining == 0 { Buffed } else { Visible }
```

先に反応数を制限し、すべて u64 に広げて整数除算（切り捨て）。結果は `{phase, remaining_ms:u64, weathering_bps:u16, opacity_bps:u16}`。期限の加算値で phase を判定しない。作成時刻が u64::MAX 付近でも age は正しく、未来の作成は age=0。索引用の表示期限を必要とする I/O 側は `created.saturating_add(life_ms)` を参考値として持ち、再判定には式を使う。

| 入力（created=0、時刻は ms） | phase | remaining | weathering / opacity |
|---|---|---:|---|
| 反応なし、now=0 | Visible | 604800000 | 0 / 10000 |
| 同、now=302400000 | Visible | 302400000 | 5000 / 5000 |
| 同、now=604799999 | Visible | 1 | 9999 / 1 |
| 同、now=604800000 | Buffed | 0 | 10000 / 0 |
| ❤1、🔥0、now=604800000 | Visible | 21600000 | 9655 / 345 |
| 両反応が u32::MAX、now=0 | Visible | 2419200000 | 0 / 10000 |

**検証命題**　反応一定で now を進めると remaining と opacity は単調非増加。now と created 固定で有効反応を足すと remaining と opacity は単調非減少。life は 7–28 日、`elapsed*10000≤24,192,000,000,000`、除数>0。`phase=Buffed ⇔ remaining=0 ⇔ opacity=0`。変異は cap 除去、`>= → >`、単位誤りを含む。

**永続状態**　リポジトリが `effective_now=max(last_observed_ms, supplied_now_ms)` を、[時計異常の扱い](SPEC-04-scarcity-ledger.md) で受理したサンプルについて永続化し、期限到達を見たら作品 ID に Buffed を一度記録する。反応受付は同じ取引で**既存**カウントの phase を評価してから行う。失効済みは復活せず、作者の原稿は Blackbook に残る。1 作品・1 作者公開鍵につき ❤/🔥 どちらか1件、最初の確定が有効。同一 operationID の再試行は同じ receipt。後続の別種は AlreadyReacted。新規配置には新しい作品 ID と作成時刻を与える。位置の類似だけで他人の作品を消さない。

Lens / Map / リストは共通の VisibilityState を使用する。GPU は `opacity_bps` を掛け、固定 work seed の粒状マスクを `weathering_bps` で単調に侵食する。10000 で完全に消え、保存済みの画素は変えない。実機での見え方は受入表で扱う。

## A層シグネチャ

`graffix_verified::buff_decay::compute_visibility` を `pub fn compute_visibility(created_at_ms:u64, heart_count:u32, fire_count:u32, now_ms:u64) -> VisibilityState` とする。時刻は Unix ms、反応は件数。`VisibilityState { phase:Phase, remaining_ms:u64, weathering_bps:u16, opacity_bps:u16 }`、`Phase::{Visible,Buffed}`。上の式は全入力で定義し、反応を各28件で頭打ち、未来の作成時刻は age=0。失敗値なし。`core/src/visibility.rs` の S2C は `[work_visibility, compute_visibility]`。公開面の永続失効と二重反応は B の取引で扱う。[共通 ID・CoreError 表](SPEC-06-shell-ux-audio-and-acceptance.md)
