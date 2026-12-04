# SPEC-02　GFXC v4 と旧作品の互換性

**形式番号 4 の実装契約**。バイト順はすべて little-endian、隙間・アラインメントなし。識別子の名称は GFXC、実際の magic は `u32(0x47465843)`、先頭バイトは `43 58 46 47`。既存のエンコーダと Swift の独立 fixture はこの並びを使う。[現行 codec](../../core/src/serialize.rs)・[Swift fixture](../../Graffix-ARUITests/WorkFixtures.swift)

## 旧形式を読む

先頭6バイトの版で分岐する。1–3 は既存形式で検証・読込。v3 の固定ヘッダは 20 B、offset 6 の header_len はこの固定部とその拡張の長さであり、任意の PlaneFrame はその**後**に続く。offset 8 は Unix **秒** u64、16 は has_frame、17…19 は予約。frame があれば origin、u、v の順に f32×9。続く u32 は stroke_count。stroke は palette:u8、flags:u8、予約2 B、dab_count:u32、dab_count×36 B、drip_count:u32、drip_count×20 B。flags.bit0 が立つと開始 ms:u32 と、各 dab・各 drip の順に相対 ms:u32 の非減少列を続ける。末尾4 B は CRC。v2 は時刻ブロックなし、v1 は 16 B の円 dab と drip なし。

読込・鑑賞だけで原本を上書きしない。無編集エクスポートは保持した元バイトを返す（拡張・予約・frame 浮動点の再正規化による差を防ぐ）。旧作に後付けする意味は Fill の可視単層、Matte、飛沫無効、台帳・リンクなし。壁位置は旧 JSON の optional として読む。旧版に新しい v4 ファイル容量制限を遡及しない。v4 の容量に収まらない旧作の編集保存は明示エラーとし、原本を残す。

**空の v3 ベクトル**（時刻 0、frame なし、0 strokes、28 B）。

```text
43 58 46 47 03 00 14 00 00 00 00 00 00 00 00 00
00 00 00 00 00 00 00 00 dd 31 19 76
```

## v4 コンテナ

| offset | 型 | 値・意味 |
|---:|---|---|
| 0 | u32 | 上記 magic |
| 4 | u16 | 4 |
| 6 | u16 | 20（未知のヘッダ長は拒否） |
| 8 | u32 | `geometry_len`（埋込 v3 の CRC を含む全長） |
| 12 | u32 | `tlv_len`（全 TLV のヘッダと値を含む） |
| 16 | u16 | chunk_count、4…32 |
| 18 | u16 | flags=0 |
| 20 | bytes[geometry_len] | 完全な v3 ストリーム。created 秒、frame、stroke/timing の唯一の格納先 |
| 20+geometry_len | bytes[tlv_len] | TLV 列。最後の TLV がちょうど末尾に達する |
| 末尾4 B | u32 | CRC-32/ISO-HDLC。最後の4 B を除く先頭から全体を対象 |

CRC は反転多項式 `0xEDB88320`、初期値・final XOR `0xffffffff`、検査文字列 `123456789 → 0xcbf43926`。内外それぞれを検査する。ファイル全体は最大 64 MiB、`size == 20+geometry_len+tlv_len+4`。版の再帰を禁止する。埋込 v3 の writer は flags と予約の未定義 bit を 0 とし、余剰バイトや非有限 f32 を生成しない。v4 reader は埋込部分の全消費・有限性も検査する。W1-B は単独 v3 でも opacity、softness、frame の origin/u/v を含む全 f32 の NaN・±Inf をクランプや正規化の前に CorruptData として拒否する。有限値の既存 v3 は無編集往復で原本を保持する。

## TLV 文法

各 header は **tag:u8[8], length:u32**。大文字 ASCII 名を右側で NUL 埋めする（例 `LAYERS 00 00`）。length は payload のみ。4 個の既知タグは各1個必須。writer の順は次表、reader は順不同で検査後に参照解決する。未知タグは境界を検査して読み飛ばし、コンテナ原本を保持する。鑑賞・無編集書出しは全入力 bytes をそのまま返す（未知タグの順序・長さ・payload も保存）。未知拡張を持つ作品への GFXC 変更はタイトルのみの変更も含め UnsupportedExtension、原本・索引は変更しない。重複タグは拒否。文字列 `S` は `u16 byte_len + UTF-8 bytes`、NUL・制御文字は禁止。すべての count は要素数。

| tag | payload の順序と制限 |
|---|---|
| LAYERS | `count:u8` (1…32)、背面→前面順に `id:u16, name_id:u8, kind:u8, visible:u8`。ID は非ゼロ・一意、name_id は Background, Fill, Outline, Highlight, Tag, Stickers, FingerWrite＝0…6。name_id は表示名なので複数層で重複可（最大32層）、参照・選択は id で行う、kind は Spray, FingerWrite, Sticker＝0…2、visible は 0/1。指描きの初回は専用の FingerWrite 層を作り Tag の直前に挿入する。描く対象と層の kind を一致させる |
| MATERIAL | `count:u32` は stroke_count と同じ。幾何の index 順に `layer_id:u16, material:u8, flags:u8, seed:u64`。材質 0…3 は SPEC-01、bit0＝飛沫有効、他 bit は 0。各 stroke は Spray または FingerWrite 層に所属。旧作・指描きは飛沫 OFF |
| STICKERS | `count:u16` (0…4096)。順に `placement_id:u32, layer_id:u16, kind:u8, u_mm:i32, v_mm:i32, scale_bps:u32, rotation_cdeg:i16`、続く union は下記。placement_id は非ゼロ・一意。UV の絶対値 ≤1,000,000、scale 100…100000、回転 −18000…17999 |
| META | `title:S`（0…256 B）、`social:u8`（0=なし、1=X,2=Instagram,3=TikTok,4=YouTube。非ゼロなら handle:S）、`music:u8`（0=なし、1=Apple Music,2=Spotify,3=SoundCloud。非ゼロなら key:S）、`fp_count:u16`、続いて一意の `fingerprint:[u8;32]`。key は SPEC-05 の ASCII 表現。fp_count ≤4096 かつ以下の指描き集合に一致 |

STICKERS の kind=0 は Sticker 層に `pack_id:u16, sticker_id:u16`（0 は予約）を置く。未搭載柄は位置と ID を保持し代替図柄を表示。kind=1 は FingerWrite 層に `first_stroke:u32, stroke_count:u32, fingerprint:[u8;32]` を置く。count>0、参照は同じ層の連続範囲内、範囲は重複せず全 FingerWrite stroke を一度ずつ覆う。指描きの幾何は配置前のローカル座標で記録し、この変換を一度だけ適用する。fingerprint の再計算と重複を検査する。同層の配置は payload 順に描く。異なる kind の重なりは層順が決める。台帳の残数・鍵・WallAnchor は別レコードとする。[台帳と正規化](SPEC-04-scarcity-ledger.md)・[L2](SPEC-05-geo-anchor-and-external-links.md)

**配置座標**　壁面の +u は右、+v は上。FingerWrite の pivot は first_stroke の最初の dab の中心、Sticker の pivot は素材の設計矩形の中心（パック定義の実寸 mm、画像の下向き y を先に +v 上向きへ変換）。ローカル点 x と pivot を mm に揃え、`wall(x)=translation + R(θ)·((x−pivot)*scale_bps/10000)`。Scale → Rotate → Translate の順に一度だけ適用する。θ は rotation_cdeg/100 度、正は +u から +v へ反時計回り。pivot は常に (u_mm,v_mm) に一致し、+90°/2倍なら pivot の右10 mm は壁上で上20 mm に来る。dab 軸・勾配も回転、半径はスケールする。指紋の計算は配置前座標を使う。

v4 のタイトルの正本は `META.title`、index JSON は検索用キャッシュであり再構築時は META から投影する。名前変更は同一世代で両方を書き換える。旧作は META がないため既存 index のタイトルを移行時に読む。

## A層シグネチャ

`graffix_verified::gfxc_codec` の単位は byte（count は要素数）。B は入力長を u64 に検査変換し、成功後だけ usize へ戻して slice/確保する。クランプしない。

| Rust | 成功条件と返値 | `core/src/serialize.rs` の S2C 登録 |
|---|---|---|
| `pub fn take(cursor:u64, limit:u64, len:u64) -> Option<u64>` | `cursor≤limit && len≤limit−cursor` なら次 cursor、他 None | `[advance_cursor, take]` |
| `pub fn block_len(count:u64, stride:u64, remaining:u64) -> Option<u64>` | 数学的な積が remaining 以下なら積、他 None。いずれか 0 なら Some(0) | `[checked_block_bytes, block_len]` |

None は不正な格納長として CorruptData。版・未知拡張・配置 ID の扱いは [共通 ID・CoreError 表](SPEC-06-shell-ux-audio-and-acceptance.md) に従う。

## 安全性と受入

**空の v4 ベクトル**。上の空 v3 を包み、Fill（ID=1、可視 Spray 層）のみを持つファイルは 118 B。geometry_len=28、tlv_len=66。既知タグの payload を順に hex で表すと `01 01 00 01 00 01`、`00 00 00 00`、`00 00`、`00 00 00 00 00 00`。外側 CRC の末尾バイトは `62 fc f3 fa` となる。

`cursor≤limit≤size` を各読取の前後で維持し、`len≤limit−cursor` を確認してから進める。count×stride は checked_mul、allocation は実在する残り長を確認して try_reserve。旧版同様 ≤4096 strokes、各 stroke の dab と drip は各 ≤2²⁰。v4 の geometry 内全 mark 数は ≤2²⁰。各 TLV は自身の limit で全消費。変換不能、参照切れ、予約値、重複、CRC、UTF-8、時刻順、不足・過長は型付きエラー。全検査後に新 Canvas と置換する。任意 byte 列で panic・無限ループ・失敗時の部分適用を起こさない。

W1-A は cursor と count の算術を証明し、W1-B は固定 v1/v2/v3 と v4 4タグの fixture、CRC を直した重複・過長・欠損・未知タグ、全切断位置を検査。Proptest は decode/encode と任意入力、Kani は短い任意バッファの境界を調べる。W0 では v4 の writer/reader を追加しない。
