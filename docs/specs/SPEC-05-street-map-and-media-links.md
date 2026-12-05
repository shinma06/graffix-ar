# SPEC-05　Street Map と音楽・作者リンク

現在地を許可しなくても世界のカタログを探索できる。セルは候補検索、精密な距離は地図の順序と現地獲得、外部リンクは作者・曲の検証済み構造体を開くために使う。

## A層シグネチャ

`graffix_verified::geo_links`。すべての引数値に対して定義する。B wrapper は `core/src/geo.rs`。`mod_e(x,k)` は正定数 k に対し、Rust の剰余 `r=x%k` を取り、負なら r+k、他は r とする。Verus で未定義の外部演算を仮定しない。

| 公開 Rust シグネチャ | 結果 | wrapper |
|---|---|---|
| `pub fn cell_key(lat_e7:i32, lon_e7:i32) -> u32` | 範囲外 `u32::MAX`、有効値0…647999999 | `work_cell_key` |
| `pub fn normalize_heading(input_cdeg:i64) -> u16` | `mod_e(input_cdeg,36000)` | `normalized_heading` |
| `pub fn heading_delta(current_cdeg:i64, target_cdeg:i64) -> i16` | 各方位を先に正規化し i64 で `mod_e(target-current+18000,36000)-18000`。正反対は −18000 | `signed_heading_delta` |
| `pub fn within_radius_approx(distance_m:u32, radius_m:u32) -> bool` | `distance_m!=u32::MAX && distance_m≤radius_m`。半径0での距離0を含む。無効な距離は最大半径でも false | `in_map_radius` |
| `pub fn is_valid_key(kind:u8, key:&[u8]) -> bool` | 下表のバイト言語に全体一致。その他 false | `validate_external_key` |

B が有限な WGS84 度を緯度 [−90,90]、経度 [−180,180] で検査し、10⁷倍して最近接整数（半整数はゼロから遠い側）へ変換する。A は E7 の範囲を再検査。極の経度を0、他は+180°を−180°と同一視する。i64 に拡幅して `row=min(17999,(lat+900000000)/100000)`、`col=mod_e(lon+1800000000,3600000000)/100000`、`key=row*36000+col`。(0,0) は324018000、日付変更線は同じ行の col=0、北極は647982000、(899999999,1799999999) は647999999。

B は半径6371000 m の球面で、最短の経度差を使い `h=sin²(Δlat/2)+cos(lat1)*cos(lat2)*sin²(Δlon/2)`、`d=2*6371000*asin(sqrt(clamp(h,0,1)))`（rad、f64）。同じ正規化座標は厳密に0、距離整数は `ceil(d)`、有効範囲0…20015087 m。対称性は f64 で1 µm 以内。日付変更線・極・対蹠点を別 fixture で確認する。`within_radius_approx` はこの球面近似を丸めた整数で比較する。DROP も同じ整数を用い、位置品質を加味する。[獲得条件](SPEC-04-wall-drops-and-locker.md)

## リンクの入力言語

検証する単位は URL 文字列ではなく、サービス kind と key の生バイト。キーは最大129 B。ASCII 以外、空白、改行（末尾 LF・CR 含む）、NUL、%、query、fragment、スラッシュ、バックスラッシュを拒否。前後を trim しない。大小を保存する。`slug=[a-z0-9][a-z0-9_-]{0,63}`。ドットを許す handle も先頭・末尾のドット、連続ドットを拒む。

| kind | key（ASCII の全体文法） | Rust が組み立てる HTTPS の唯一の行先 |
|---:|---|---|
| 1 Instagram | `[A-Za-z0-9._]{1,30}` | `https://www.instagram.com/{key}/` |
| 2 TikTok | `[A-Za-z0-9._]{2,24}` | `https://www.tiktok.com/@{key}` |
| 3 X | `[A-Za-z0-9_]{1,15}` | `https://x.com/{key}` |
| 4 YouTube | `[A-Za-z0-9._-]{3,30}` | `https://www.youtube.com/@{key}` |
| 17 Apple Music | `[a-z]{2}:[1-9][0-9]{0,18}`（storefront:songID） | `https://music.apple.com/{storefront}/song/{songID}` |
| 18 Spotify | `[A-Za-z0-9]{22}`（track ID） | `https://open.spotify.com/track/{key}` |
| 19 SoundCloud | `slug:slug`（artist:track、区切りは1個） | `https://soundcloud.com/{artist}/{track}` |

プロフィール4種の key と SoundCloud の先頭 slug は ASCII 小文字で `home,settings,logout,login,explore,accounts,search,share,help,i,intent,p,reel,reels,stories,discover,upload,feed,watch,direct,messages,notifications,signup,compose,about,privacy,tos` のいずれかと完全一致すれば拒む。`HOME` は拒否、`home_art` は X で受理。各サービスの全機能に依存せず、表のサブセットだけを扱う。Swift は検査済み宛先を利用者のタップ時に OS へ渡す。URL の構文検査と本人の検証は別工程で、プロフィールの verified はカタログに保存した確認記録を必要とする。

## 地図・通知

地点の種別は LIVE DROP / Night Neon / Legal Wall / My Pieces。絞り込み後、位置ありは距離昇順・同距離は SpotId 昇順、位置なしは SpotId 昇順。地点シートから報酬の見本、会期、徒歩案内、Street の同じ WorkId へ進める。位置精度と照合の結果を保存作品の識別子に使わない。購読時だけ最寄りのセルから順に OS の利用可能枠（アプリ上限20）まで監視し、進入時に端末内で実距離・会期を再判定する。通知は (CollectorId,DropId) ごとに一度。許可取消・購読解除で登録を外す。精密位置の履歴や移動経路を配信元へ渡さない。

## 保存作品の削除

自作の WorkId を削除するときは、公開中なら公開を取り消し、端末の原稿を削除して登録を解除する。Feed・作者の公開作品・My Pieces の地点・反応は同じ WorkId とともに消える。他の作品・収集記録は保持する。端末で中断しても同じ削除を再開する。同梱ショーケースは削除不可。[iOS と Graffix Core の境界](SPEC-06-ios-experience-uniffi-and-acceptance.md)
