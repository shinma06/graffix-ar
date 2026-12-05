# SPEC-04　WALL DROP の現地獲得と Locker

DROP は作者・作品・開催地点・開催窓・報酬1件に結び付く。権利は利用者のローカル収集記録に属する。開催中は [SPEC-03](SPEC-03-lighting-and-wall-lifecycle.md) の pinned 表示とする。地図上のビーコンをタップするだけでは所持品は増えない。

## A層シグネチャ

`graffix_verified::drop_collection`。時刻は UTC epoch ms、距離と半径は整数 m。全域で決定する。B の本番 wrapper は `core/src/drop_collection.rs` に置く。

| 公開 Rust シグネチャ | 出力と意味 | wrapper |
|---|---|---|
| `pub fn can_claim_drop(drop_start_ms:u64, drop_end_ms:u64, now_ms:u64, distance_m:u32, radius_m:u32, already_claimed:bool) -> ClaimDecision` | 下表で最初に一致した variant | `claim_decision` |
| `pub fn unlock_reward(owned:u64, reward_id:u8) -> UnlockResult` | `UnlockResult{owned:u64,status:UnlockStatus}`。id≥64 は InvalidReward、同じ bit が1なら AlreadyOwned、他はその bit を立てて Granted | `apply_unlock` |
| `pub fn has_entitlement(owned:u64, kind:u8, slot:u8) -> bool` | kind=0 は ink、1 は cap。slot<32 かつ kind≤1 のときだけ bit `32*kind+slot` を返す。範囲外は false | `is_entitled` |

`UnlockStatus={Granted,AlreadyOwned,InvalidReward}`。異常・重複の owned は入力と同一。各種32枠、計64枠で満杯なら全有効報酬が所持済み。64以上のシフトを評価しない。例として (0,63) → Granted と `0x8000000000000000`、同じ報酬を何度受けても同じ owned。kind=1,slot=31 だけがその最上位 bit に対応する。標準の道具は常時選択可。報酬カタログは slot を既存 finish/cap と作者固有の色・プリセットに対応付け、別作者に再割当しない。

| 優先順 | 条件 | ClaimDecision |
|---:|---|---|
| 1 | start≥end、radius=0 または radius>500 | InvalidDrop |
| 2 | already_claimed | AlreadyClaimed |
| 3 | now<start | Upcoming |
| 4 | now≥end | Ended |
| 5 | distance_m>radius_m | TooFar |
| 6 | その他（距離・開始の等号を含む） | Eligible |

`distance_m=u32::MAX` は有効な距離がないことを示す。位置の未許可・欠測・30秒より古い観測・水平精度が非有限、負、または半径より悪い場合、B はこの値を渡す。新規獲得には有効な実測位置が要る。仮想壁でのデバッグ収集は専用テストストアに限定する。[地図の距離契約](SPEC-05-street-map-and-media-links.md)

## 時刻の信頼と巻戻し

オフラインの位置と端末時計は利用者の端末から得た観測値。B の repository はストア単位で `last_observed_ms:u64`（初回0）を永続化する。Street・Map・通知の状態表示と claim は一つの直列化した取引で `effective_now_ms=max(now_ms,last_observed_ms)` を算出し、高水位を更新してからこの値で窓・pin を評価する。Ended や TooFar、既存 receipt の返却でも高水位を commit してから結果を公開する。永続化失敗時は観測結果を公開しない。例えば end=2000 を観測後に再起動して時計が1500になっても判定は Ended。並行要求は保存済みの高水位を読み直す。

Street の定常表示は60秒周期でこれを問い合わせる。獲得、反応、作品切替では操作時に再照会する。残り時間の表示にはメモリ上の開催窓と時計を使う。

巻戻し対策は同じストアの連続性に依存する。時計を進める操作、ストアの消去・復元、位置の真正性はオフラインでは検証できない。配信バックエンド接続時はサーバーが検証した時刻・現地判定で共有権利を発行し、端末の高水位はローカル表示にのみ使う。30秒の位置鮮度は観測からの単調経過時間で測る。

## 再試行と同時操作

取引キーは (CollectorId,DropId)。一つの書込み取引の中でカタログを検査し、既存 receipt があれば保存した成功結果を返す。初回は同じ snapshot の窓・位置で Eligible を確認し、unlock_reward の結果、receipt、永続 bit 集合を同時に commit する。別 DROP が同じ報酬を持つ場合は AlreadyOwned でも新しい DROP の receipt は作る。キャンセル・容量範囲外・I/O 失敗は全変更をロールバックする。並行タップとアプリ再起動後の再試行で receipt は1枚、所持 bit は1つ。ネットワークは不要。将来アカウント間で共有する場合は配信側にも同じ一意制約を設ける。

初回の成功 receipt は decision=Eligible、reward_id=対象 ID、unlocked は Granted のときだけ true。不成立は判定どおりの decision、reward_id=None、unlocked=false。高水位のみ保存し、receipt と所持品は変更しない。取引の再試行では記録した receipt をそのまま返す。獲得済みの表示照会には already_claimed=true を渡し AlreadyClaimed を表示する。Street のボタンは Upcoming → 開催中（現地で獲得可能／範囲外）→ Ended を返す。獲得済み作品からは終了後も Locker を開ける。境界試験は start−1/start/end−1/end、距離 r/r+1、時計最大、radius 0/500/501、bit 0/31/32/63/64/255、同時2回と更新中断を含む。

Locker の色・仕上げは装備中のインク、噴射形状は装備中のキャップを優先する。片方だけを装備したときはその報酬のプリセットを使う。獲得時・再装備時・再起動時も同じ2枠から缶を構成する。
