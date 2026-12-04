# SPEC-04　指描き一点物と有限ステッカー台帳

保証の範囲は一つのローカルリポジトリ。同じ台帳を読む Wall、Lens、Inventory が同じ答えを返す。再インストール・別端末まで一意にするには将来の共有台帳が必要。Practice Wall・Lens Demo には別 namespace を割り当てる。通常の現地スプレーは消費台帳の対象外。

## Finger Write の同一性

S0 の指入力は core で stroke/dab に変換する。指描きでは drip と飛沫を生成しない。fingerprint は `SHA-256(canonical_v1)` の生32バイト。画面解像度やファイルの UUID をハッシュしない。正規化は並進と配置変換を除く。同一性は以下で得たバイト列で定義する（見た目の類似判定は対象外）。

1. 入力は作成順で空でない finger stroke の列（全体が空なら InvalidDesign）。座標は配置前の壁ローカル m。非有限は拒否する。量子化 `Q(x,k)=round_half_away_from_zero(x*k)`（f32 を先に f64 に拡張）。絶対座標は mm が ±1,000,000 以内。最初の dab の量子化済み中心を全 dab の量子化済み中心から引く。
2. prefix は ASCII `GFXF`、schema `u8=1`、`stroke_count:u32`。続いて各 stroke の `palette:u8, material:u8, dab_count:u32`、各 dab の `u_mm:i32,v_mm:i32,major_mm:u16,minor_mm:u16,rotation_cdeg:u16,gradient_u:i16,gradient_v:i16,opacity_bps:u16,softness_bps:u16`。全て LE、padding なし。半径は Q(m,1000) で 0…10000、回転は Q(rad × 180/π,100) を 36000 で Euclid 剰余、勾配・比率は Q(x,10000) でそれぞれ ±10000、0…10000。範囲外は拒否する。
3. 時刻、押下間隔、公開先、配置 UV・scale・rotation、レイヤー名、各種 ID、タイトルを除外する。配置 transform はレンダリング時にだけ適用する。ダイジェスト一致時に canonical bytes が異なれば Collision を返して元の配置を保つ。SHA の耐衝突性・正規化の描画品質は Verus の仮定外。[GFXC の保存先](SPEC-02-gfxc-v4-codec.md)

| 指描き命令 | 成功条件 | 次状態 |
|---|---|---|
| Place(fp, to) | fp に Active がなく、配置先が有効 | `Active(fp,to)` を1件作成 |
| Move(fp, from, to) | 現在の位置 ID が from、宛先が有効 | 同じ取引で from を外し to に置く |
| Peel(fp, from) / Expire | 一致する Active がある | 空に戻す。原稿と fingerprint は保持 |
| Undo / Redo | 操作対象と世代が一致 | 逆操作 / 再配置にも同じ条件を適用。別の配置が占有中なら Conflict |

全成功遷移の後 `active_count(fp)∈{0,1}`。リクエストの重複は操作 ID で判別する。失効した過去の配置の Expire が、新しい配置を解除しないよう配置 ID も照合する。

## Sticker Pack

在庫キーは `(pack_id, sticker_id)`。初期パックでは柄ごとに `C=5` 枚、回復周期 `P=86400000` ms。パック定義の C は 1…255、P は 1…604800000。状態は `available:u16, anchor_ms:u64`。初期は満タン、anchor は発行時刻。評価前後の不変条件は `0≤available≤C`、`anchor_ms≤now_ms`。破損した永続状態は CorruptData として戻す。時計後退時は最後に観察した時刻で止める。

```text
now = max(ledger.last_observed_ms, supplied_ms)
ticks = (now - anchor_ms) / P
added = min(C - available, ticks)
a = available + added
anchor = if a == C { now } else { anchor_ms + added*P }
next_in_ms = if a == C { None } else { Some(P - (now-anchor)) }
```

全演算は u64 に拡張し、`added*P≤now−anchor_ms`。回復を先に評価し、Place は `a>0` のときだけ `a−1` と配置を commit する。満タンから使うと、その使用時刻に新しい周期が始まる。残数ゼロは OutOfStock(next_in_ms)。Peel/作品失効でステッカーを剥がしても使用済み一枚は戻らない。配置確定前のキャンセルは無消費。確定後の undo は無返却の Peel。redo は別 operationID の新しい Place で、再度1枚消費する。初期5枚から貼付→undo→redo の残数は4→4→3、redo 時に残数0なら OutOfStock のまま再配置しない。貼る前に残数の変化を UI に示す。

成功した履歴の保存則は `available = C + 累積回復 − 累積確定貼付`（累積は仕様上の数学的整数）。満タンの待機で余分な回復を貯蓄しない。5回連続貼付後は0枚、同時刻の6回目は拒否、P−1 ms 後は0枚、P ms で1枚だけ使える。長い休止後も5枚まで。

**取引境界**　writer を直列化し、operationID の既存 receipt を先に照合（異なる payload は Conflict）。期限と回復を評価、expectedRevision と配置を検証し、作品 bytes・配置・在庫・新 revision・receipt を同一 commit にする。書込失敗・クラッシュ前の世代からの再試行で二重消費しない。読み取りで表示した回復は同じ clock を渡す再計算で再現可能。古い作品ロードから在庫を再発行しない。

**受入**　W1-A は状態遷移ごとの一意性・在庫保存・時刻計算を証明。W1-B は2つの同時 Place、Move 途中の書込失敗、再起動後の同一 operationID、過去の Expire、時計後退・u64 上限で検査する。

## 時計の異常と回復

`last_observed_ms` は SPEC-03 と台帳に共通の、**確定済み**の時刻。B/C は Unix ms と同一 boot の単調時計を組で記録する。後退は上式で停止。同一 boot では経過を単調時計から予測し、壁時計が予測より24時間を超えて先行したら保留する。boot の同一性を確認できない場合は前回確定から30日を超える前進で保留する。保留中は直近の確定時刻で読み取り、失効・回復・時刻の永続化を進めない。端末時刻を直して許容域に戻れば通常評価、長期休止が正しければ利用者の明示確認で新しい基準を採用する。初回は現在時刻を基準にする。

過大な時刻が既に確定した場合、利用者が時計を訂正して修復を確定する。writer は確定済みスナップショットを1取引で新しい時計世代へ移す。失効済み作品・配置・在庫残数はそのまま。未失効作品の age と各柄の周期内経過を最後に評価した状態から引き継ぐ（満タンなら経過0）。新基準を `base=max(訂正後Unix ms,2419200000)` とし、`effective_created=base−age`、`anchor=base−周期内経過`、`last_observed=base` に置換する。年齢は最大28日、周期は最大7日なので減算可能。原本の created_at_ms は来歴として保存する。以後は訂正時からの受理した経過を base に飽和加算した時刻で評価し、SPEC-03 の計算には effective_created を渡す。修復時だけで回復・失効・復活は発生しない。壊れたスナップショットは CorruptData、同一修復 operationID の再試行は同一 receipt。

## A層シグネチャ

`graffix_verified::scarcity` は1柄または1指紋の状態だけを取る。`Stock { available:u16, anchor_ms:u64 }`、`Refilled { stock:Stock, next_in_ms:Option<u64> }`、`StockError::{InvalidState,OutOfStock(u64)}`。`LocationId` は SPEC-06 の識別子の同値判定だけを必要とするため、B が取引内で異なる位置に異なる非ゼロ u64 を割り当てる（同じ位置は同じ値）。`FingerError::{InvalidLocation,Conflict}`。入力違反を丸めない。

| Rust | 成功・失敗 | `core/src/ledger.rs` の S2C 登録 |
|---|---|---|
| `pub fn refill(s:Stock, capacity:u16, period_ms:u64, now_ms:u64) -> Result<Refilled,StockError>` | 上式の a,anchor,next。C/P/available/anchor の不変条件違反は InvalidState | `[refresh_stock, refill]` |
| `pub fn use_one(s:Stock, capacity:u16, period_ms:u64, now_ms:u64) -> Result<Stock,StockError>` | refill 後1枚減算して anchor を継承。0枚なら OutOfStock(next_in_ms) | `[debit_sticker, use_one]` |
| `pub fn place(active:Option<u64>, to:u64) -> Result<Option<u64>,FingerError>` | 空なら Some(to)、占有は Conflict | `[place_finger, place]` |
| `pub fn move_(active:Option<u64>, from:u64, to:u64) -> Result<Option<u64>,FingerError>` | 一致すれば Some(to)、同一場所は成功、不一致は Conflict | `[move_finger, move_]` |
| `pub fn peel(active:Option<u64>, from:u64) -> Result<Option<u64>,FingerError>` | 一致すれば None、空/不一致は Conflict。Expire も同じ照合 | `[peel_finger, peel]` |

位置引数（Some の中身を含む）の 0 は最優先で InvalidLocation。エラー時は未変更。W1-B は RustCrypto の `sha2::Sha256` で canonical bytes を一度だけハッシュし、採用版と checksum を Cargo.lock に固定する。独立 SHA-256 ベクトルと同一 digest/異なる bytes の模擬衝突で検査する。[共通 ID・CoreError 表](SPEC-06-shell-ux-audio-and-acceptance.md)・[RustCrypto sha2](https://docs.rs/sha2/latest/sha2/)
