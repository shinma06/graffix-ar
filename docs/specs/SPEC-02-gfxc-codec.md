# SPEC-02　GFXC 保存契約

GFXC は、同じ作品を再編集・壁上で再生・書き出しできる単一のバイナリ表現である。拡張子は `.gfxc`。ファイル自体は座標・個人 ID・外部 URL を含まない。壁上の位置、公開範囲、作者と曲は `StreetRepository` が WorkId に結び付ける。

## オクテット配置

整数はすべてリトルエンディアン。パディングなし。先頭から順に読む。ファイル上限は CRC を含め 64 MiB（67,108,864 B）。ヘッダ長は12 B。

| オフセット | 幅 | 値 |
|---:|---:|---|
| 0 | 4 | 固定 magic `43 58 46 47`（`0x47465843_u32.to_le_bytes()`） |
| 4 | 1 | 内部 wire schema 固定 `01` |
| 5 | 1 | コンテナ識別 byte `A5` |
| 6 | 2 | 予約。0のみ |
| 8 | 4 | `payload_len`。直後の全 TLV をヘッダ込みで合計した長さ |
| 12 | payload_len | 下表の3個を指定順に各1回 |
| 12 + payload_len | 4 | 先頭から payload 末尾までの CRC-32/ISO-HDLC。反転多項式 `0xEDB88320`、初期・最終 XOR `0xFFFFFFFF` |

TLV は `tag:u8, length:u32, value:[u8;length]`。未知・重複・欠落・順序違反・余分なバイト・CRC 不一致は `CorruptData`。schema が固定値以外は `UnsupportedSchema`（診断順は最小16 B・総上限 → magic/識別 byte → schema → 予約/長さ → CRC → 内容）。本番 codec に別形式の読み分けを入れない。

| tag | value の全内容 |
|---|---|
| `01 LAYERS` | `n:u8`（0…32）、背面から n 個の層。各層は `id:u8,role:u8,visible:u8,finish:u8,stroke_count:u32` とその stroke 列。id は1…255、作品内で一意。role は Base/Fill/Outline/Highlight/Tag/Accent の順に0…5。visible は0か1 |
| `02 FINISHES` | `n:u8`（0…6）、続く n 個の `finish:u8` は昇順・重複なし。LAYERS が実際に参照する ID の集合と厳密一致。ID と材質係数は [SPEC-01](SPEC-01-spray-and-ink-physics.md) |
| `03 META` | `created_at_ms:u64, canvas_ms:u32, title_len:u16, title:[u8;title_len]`。UTC epoch ms、キャンバス経過 ms、UTF-8 正規列。title は0…256 B、NUL と制御文字 U+0000…001F・007F を拒む。正規化で原文を書き換えない |

作品全体で stroke ≤4096、mark ≤1,048,576。層数0は空の作品に限る。各 stroke は `ordinal:u32,start_ms:u32,cap:u8,color:[u8;3],mark_count:u32` の16 Bと1個以上の mark。color は straight sRGB の RGB。cap は SPEC-01 の番号。ordinal は作品全体で0から欠番なし、同一層内は昇順。再生順は (絶対時刻,ordinal,mark の格納順)。ordinal 順で start_ms は非減少。時刻の加算は `smoke::bounded_u32_add`、最終時刻 ≤ canvas_ms。

各 mark は `kind:u8,offset_ms:u32,u_m:f32,v_m:f32,side_mm:u16,up_mm:u16,down_mm:u16,flow_bps:u16,softness_bps:u16` の23 B。kind は dab=0、drip=1、mist=2。stroke 内で offset 非減少。壁面座標は IEEE 754 binary32、有限、絶対値 ≤1000 m。writer は −0 を +0 にし、reader は負のゼロ表記を拒む。NaN、±Inf、範囲外は読み書きとも失敗。mm 値は dab で各1…4096、drip は side=幅1…4、up=0、down=長さ1…70、mist は三幅すべて1。flow/softness は0…10000。drip は (u,v) を上端中央とする幅 side の線、mist は円。dab 内の柔らかさ0は r≤1 の硬いエッジ。drip・mist の softness は0。塗り順は各時刻で dab、生成順の drip、生成順の mist。B はこの格納順をライブと一致させる。

## A層シグネチャ

`graffix_verified::gfxc_codec`。全 u32 に対する純関数。cursor はスライス先頭からのバイト数。`None` は呼出元で `CorruptData`、cursor を進めず割当もしない。B は reader の全ブロック読み・長さ積にこの入口を使う。

| 公開 Rust シグネチャ | 正確な結果 | 本番 wrapper（core/src/serialize.rs） |
|---|---|---|
| `pub fn take(cursor:u32, len:u32, limit:u32) -> Option<u32>` | 数学的に `cursor≤limit && len≤limit-cursor` のときだけ `Some(cursor+len)`。終端で長さ0は成功 | `take_end` |
| `pub fn block_len(count:u32, stride:u32, limit:u32) -> Option<u32>` | 数学的な積 ≤limit のときだけ `Some(count*stride)`。片側0は常に Some(0) | `checked_block_len` |

B はファイル長を検査後に u32 化し、TLV の子 cursor を value に制限する。個数・合計上限・残量を検証してから領域を確保する。読込みは仮の作品上で完了させ、一部の破損で開いている作品を置換しない。保存は別ファイルに書き、検算・同期後に原子的に置換する。

## 固定 fixture と既存作品

空のキャンバス、生成時刻・経過時間0、無題の **47 B**。末尾4 B は格納順。writer から期待値を作らない。

```text
43 58 46 47 01 a5 00 00 1f 00 00 00
01 01 00 00 00 00
02 01 00 00 00 00
03 0e 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00 00
0d e2 07 0a
```

W1-B はこの列の decode/encode 完全一致、独立作成の複数層・時刻同値・全仕上げの fixture、全 prefix 切断、CRC 再計算後の過大 count・非有限座標・時間逆転を試す。既存インストールの作品は原本を保持する。形式切替を配布する前に、既存 reader を使う独立した取込工程で別ファイルに変換し、元の単位・順序・時刻・表示結果を fixture で比較する。原本と変換記録を保持し、中断後は同じ WorkId を再試行できる。表現できない作品は読める既存環境とバックアップを残し、移行の受入を保留する。GFXC の通常の読書きは上表の一経路に限定する。
