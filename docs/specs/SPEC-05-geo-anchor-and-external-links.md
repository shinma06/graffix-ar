# SPEC-05　地理セル、壁アンカー、外部リンク

## 座標と照合

位置を扱う入口で有限の WGS84 緯度 [−90,90]、経度 [−180,180] 度を要求し、範囲外は InvalidCoordinate。整数への変換は f64 の `degree*10⁷` を最も近い整数へ丸める（半端 .5 はゼロから遠い側）。整数 E7 で +180° を −180° に畳み、極では経度を 0 とする。以降の加減算は i64。`S=100000` E7 単位（0.01°）、セルは西・南の境界を含む。

```text
row = min(17999, (lat_e7 + 900000000) / S)
col = (lon_e7 + 1800000000) / S
cell_key:u32 = row * 36000 + col
heading_cdeg = input_cdeg.rem_euclid(36000)
delta_cdeg = (target_normalized - current_normalized + 18000).rem_euclid(36000) - 18000
```

`row∈[0,17999]`、`col∈[0,35999]`。例として (0,0) は (9000,18000)、(0,+180) と (0,−180) は (9000,0)、(+90,任意) は (17999,18000)。差の範囲は [−18000,17999]、正反対は −18000。負の heading も wrap する。°→cdeg も同じ丸め。方位なしは None のままとする。

距離は B 層の f64。`R=6371000 m`、入力を rad にし、最短経度差 λ と緯度差 φ から `h=clamp(sin²(φ/2)+cos(lat1)cos(lat2)sin²(λ/2),0,1)`、`d=2R asin(sqrt(h))`。同一点 0、対称、結果は有限で `[0,πR]`（丸め許容 1 µm）。極・日付変更線・対蹠点を property/fixture で検査する。整数 grid と heading の保証を Haversine の数値実装や実測精度まで広げない。

## WallAnchor と Tier

`WallAnchor{schema=1, lat_e7:i32, lon_e7:i32, altitude_mm:i32?, heading_cdeg:u16?, offset_u_mm:i32, offset_v_mm:i32, preferred_tier:A|B}`。offset は壁面上の基準点から右・上、各 ±1,000,000 mm、heading は外向き法線の水平投影の真北基準時計回り。高度基準は Core Location の海抜、高度精度無効なら None。world transform・平面 UUID を永続 ID にしない。位置なし原稿は `anchor=None` として一覧に出す。GPS/heading の精度値は観察値で記録し、未取得を 0 としない。

A は位置から近隣候補を引き、方位がある場合は法線との角度差の絶対値（≤4500 cdeg）で候補を絞る。位置・向き候補を提示し、検出した垂直面を選びスナップ、手動調整を確定する。方位欠測・候補なしは手動選択へ。B は実行時可用性・位置権限・屋外の `localized`、accuracy が medium/high のときだけ使う。追跡喪失時は表示を保留し、A の再調整へ。非同期判定は work/session ID の一致を確認する。現地精度は未測定。[Apple ARGeoTrackingConfiguration](https://developer.apple.com/documentation/arkit/argeotrackingconfiguration)

## N2＋F1

現在地に近い索引内の作品セルを中心距離、次に cell_key で整列し、アプリ全体の監視枠の空きまで（最大20）登録する。円形条件はセル中央と四隅の最大距離を半径とし、入域は候補再照合のきっかけに限る。権限が足りなければアプリ起動時にローカル更新する。F1 の Ed25519 公開鍵は生32 B。フォロー鍵集合と新着を端末内で照合し、N2 と F1 の両条件に一致しても `(source,work_id)` 当たり初回だけ通知する。解除すると監視・該当購読を取り除く。W1–3 は端末内の索引を使う。将来の remote にセルを照会すると地域が推測されるため、送信項目と同意を再設計する。[Apple 地域監視](https://developer.apple.com/documentation/corelocation/monitoring-the-user-s-proximity-to-geographic-regions)

## L2 の文法

入力は enum と ASCII key。下表は**アプリが受理する部分集合**。文字列全体を case-sensitive で照合し、入力を URL として解決しない。前後の空白、先頭 @、%、バックスラッシュ、query、fragment、改行、非 ASCII を拒否する。`A=[A-Za-z0-9]`、`slug=[a-z0-9][a-z0-9_-]{0,63}`。ドットを許可する handle でも先頭・末尾のドット、連続ドットは禁止。scheme は常に https、出力に port、userinfo、任意の host は持たない。

| enum | key（全体一致） | 固定出力 |
|---|---|---|
| X | `[A-Za-z0-9_]{1,15}` | `https://x.com/{key}` |
| Instagram | `[A-Za-z0-9._]{1,30}` | `https://www.instagram.com/{key}/` |
| TikTok | `[A-Za-z0-9._]{2,24}` | `https://www.tiktok.com/@{key}` |
| YouTube | `[A-Za-z0-9._-]{3,30}` | `https://www.youtube.com/@{key}` |
| AppleMusic | `[a-z]{2}:[1-9][0-9]{0,18}`（storefront:songID） | `https://music.apple.com/{storefront}/song/{songID}` |
| Spotify | `[A-Za-z0-9]{22}`（track ID） | `https://open.spotify.com/track/{key}` |
| SoundCloud | `slug:slug`（artist:track permalink） | `https://soundcloud.com/{artist}/{track}` |

検査と生成は core、一回のタップで OS に渡すのは生成済み URL だけ。旧 author_url は構造化参照に完全一致して往復可能な場合だけ移行し、他は表示テキストのみ。L2 は利用者が選ぶ作者プロフィール・音楽参照に使う。ROOTS の章送りはアプリ内の画面遷移だけで完結する。参照先の実在、権利、本人性や将来の URL 可用性は別事項。外部アプリを開けない場合は宛先名を示す。[Spotify の URI と ID](https://developer.spotify.com/documentation/web-api/concepts/spotify-uris-ids)・[YouTube のチャンネル URL](https://support.google.com/youtube/answer/6180214)

プロフィール4種は ASCII 小文字化して `home`、`settings`、`logout`、`explore`、`accounts` と完全一致する予約パスも拒否する。`HOME` は拒否、`home_art` は X で有効。全種で文法に合う key の末尾に LF（0x0a）または NUL（0x00）を1バイト加えた入力は拒否する。末尾を trim しない。

**受入**　各 enum の最短・最長・長さ+1、ドットのみ、encoded slash、別ホスト、音楽 key の余計な区切りを検査。全成功 URL を独立した URL parser で解析し、scheme/host/path の想定値を照合する。

## A層シグネチャ

`graffix_verified::geo_links` は整数・バイト列だけを受ける。上式の Euclid 剰余は `checked_rem_euclid`（正の定数 36000）または `r=x%36000; if r<0 {r+36000} else {r}` で定義し、整数の床除算を明示する。未仕様の `i64::rem_euclid` や `assume_specification` は使わない。

| Rust | 返値・失敗 | `core/src/geo.rs` の S2C 登録 |
|---|---|---|
| `pub fn cell_key(lat_e7:i32, lon_e7:i32) -> u32` | 上表の E7 範囲を検査した後に日付変更線・極を正規化。範囲外は u32::MAX → InvalidCoordinate | `[work_cell_key, cell_key]` |
| `pub fn normalize_heading(input_cdeg:i64) -> u16` | 全 i64 で 0…35999 cdeg | `[normalized_heading, normalize_heading]` |
| `pub fn heading_delta(current_cdeg:i64, target_cdeg:i64) -> i16` | 両入力を個別に正規化してから差を計算、−18000…17999 cdeg | `[signed_heading_delta, heading_delta]` |
| `pub fn is_valid_key(kind:u8, key:&[u8]) -> bool` | social 1…4 は表順、music は 0x11…0x13（wire の music 番号+0x10）。未知 kind または文法不一致は false → InvalidInput | `[validate_external_key, is_valid_key]` |

B が成功した key にのみ固定 host/path を付ける。[共通 ID・CoreError 表](SPEC-06-shell-ux-audio-and-acceptance.md)
