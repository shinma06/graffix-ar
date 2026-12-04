# SPEC-01　Spray Engine の噴射と塗膜

Real と Casual は一つの噴射器とラスタライザを共有する。B は壁ローカルの右を +u、上を +v とし、センサーの有限な距離を mm、上向き傾斜を mdeg、接地点の速度を mm/s に最近接丸め（半整数はゼロから遠い側）する。壁なし・追跡不能・非有限の入力では噴射を止める。圧は押し込み操作の正規化値で、感圧非対応端末では親指のドラッグ量を使う。同じ入力列・seed・履歴なら時刻、印、音・触覚指令は一致する。

## A層シグネチャ

全行は `graffix_verified::spray_physics` の `pub fn`。引数に事前条件はない。bps は万分率、`B(x)=min(x,10000)`、`mul(a,b)=floor(a*b/10000)`。積は u64、符号付きの減算は拡幅後、非負値の除算は切捨て。B の本番 wrapper は `core/src/spray.rs` で同名に `spray_` を付ける（例 `spray_deposition`）。

| 公開 Rust シグネチャ | 呼出側に返す値 |
|---|---|
| `distance_gain(distance_mm:u32) -> u16` | `d=clamp(distance_mm,100,3000)`、`min(10000,10000*200²/d²)` |
| `agitation(previous:u16, impulse:u16, dt_ms:u32) -> u16` | `min(10000,max(0,B(previous)-5*dt_ms)+B(impulse))`。停止中も減衰 |
| `deposition(distance_mm:u32, speed_mm_s:u32, pressure:u16, shake:u16, cap:u8, assisted:bool) -> u16` | 下式の1サンプルの塗料量。未知 cap または圧0なら0 |
| `flare_cone(distance_mm:u32, tilt_mdeg:i32, cap:u8) -> Cone` | `Cone{side_mm:u16,up_mm:u16,down_mm:u16}` は着弾点からの半幅、上幅、下幅。未知 cap は全0 |
| `drip_surplus(previous:u16, deposit:u16) -> DripStep` | `s=min(previous,7999)+B(deposit)`。`DripStep{count:u8=s/8000,remainder:u16=s%8000}`。最大2本 |
| `wetness(initial:u8, painted_ms:u32, canvas_ms:u32) -> u8` | `max(0,initial-floor(canvas_ms.saturating_sub(painted_ms)/16))`。飽和時計の両端でも巻戻らない |
| `sensory(flow:u16, gain:u16, impulse:u16, cap:u8, assisted:bool) -> Sensory` | `Sensory{rattle_bps:u16,hiss_bps:u16,pitch_hz:u16,haptic_bps:u16}`、下式。両モードで同一単位 |

| cap / wire u8 | 基準半幅 mm（200 mm 時） | 供給 bps | 基音 Hz |
|---|---:|---:|---:|
| NYFat / 0 | 36 | 10000 | 1800 |
| AstroFat / 1 | 48 | 10000 | 1600 |
| Skinny / 2 | 12 | 8000 | 2600 |
| Needle / 3 | 5 | 6500 | 3200 |
| Calligraphy / 4 | 18 | 9000 | 2100 |

`velocity=max(1500,10000-min(speed_mm_s,1700)*5)`。Real は `p=B(pressure), a=2500+floor(3*B(shake)/4)`。Casual は圧0のとき停止、それ以外は `p=max(5000,B(pressure)), a=max(7500,2500+floor(3*B(shake)/4))`。`flow=mul(mul(mul(mul(distance_gain(d),velocity),p),a),供給)` の順に丸める。200/400/800 mm の距離利得は10000/2500/625。Real、NYFat、静止、全圧・振り満量ではそれがそのまま塗料量になる。

`q=max(1,floor(基準半幅*clamp(distance_mm,100,3000)/200))`、`t=clamp(tilt_mdeg,-60000,60000)`、`extra=floor(q*abs(t)/30000)`。通常は `side=q`、Calligraphy のみ `side=max(1,q/3)`。`up=q+(t>0 ? extra : 0)`、`down=q+(t<0 ? extra : 0)`。各点は、上側は up、下側は down を縦半径とする半楕円の内側。正面の NYFat は 200 mm で (36,36,36)、+45000 mdeg は (36,90,36)、負角は上下が逆転する。B はこの非対称形を半長径 `(up+down)/2`、中心の上方移動 `(up-down)/2` の単一楕円に置換せず、ラスタライザに上下幅を直接渡す。柔らかさは `min(9500,1500+2*d)` bps、d はクランプ済み mm。B の画素中心で正規化半径 r を求め、被覆率は `clamp((1-r)/(softness/10000),0,1)`。主軸は壁の +v、垂れは重力を壁面に投影した下向き。

## 時間、蓄積、再現性

B は追跡中の保持時間を積算し16 ms ごとに1サンプル生成する。押下開始時にも1回生成し、区間内の接地点は時刻で線形補間する。解放で未満分を捨てる。1 tick の経過は最大100 ms、バックグラウンド中は加算しない。`canvas_ms` は u32 の飽和加算。乾燥は最後の上塗り時刻との差で評価し、元の初期湿り値と時刻を保持するため、細かく tick しても減衰速度は同じ。時計上限で時間依存の変化が止まる。

垂れの余りを `(layer_id,floor(u_mm/40),floor(v_mm/40))` ごとに初期0で持ち、押し直しても同じセルに蓄積する。Undo はストローク直前、Redo は直後の余りも復元する。例として全圧の近接サンプル10000は即座に1本・余り2000。400 mm から同じセルへ2500を4回足すと余りは2500、5000、7500、最後に1本・2000。直前7999に10000を足すと2本・1999。1本の閾値到達で余分な塗料を消さない。

B の PRNG は u32 LCG、`state=state.wrapping_mul(1664525).wrapping_add(1013904223)` の更新後の値を1語とする。入力 seed は全 u32 有効。塗料量が正の各サンプルで、クリップ前に常に8語消費する。

| 語（0始まり） | 使い方 |
|---|---|
| 0,1 と 2,3 | 最大2本の drip に順番に割当。長さ `10+word_even%61` mm、幅 `1+word_odd%4` mm、着弾点から下へ。不要な組も消費 |
| 4,5 と 6,7 | 霧の2点。`u=(word_even%2001-1000)*side/800`、`v=(word_odd%2001-1000)*(符号に応じupまたはdown)/800` mm。符号付き拡幅、ゼロ向き丸め。半径1 mm、濃度 `flow/12` |

ライブ、Virtual Street Wall、保存後の再生は同じ解決済み mark 列を使う。再生で乱数を振り直さない。ストローク開始時に PRNG を `seed=ordinal` で初期化する。セルの余りは保存済みの dab の座標と flow を時刻順に再投入して復元し、drip・mist は蓄積対象外とする。座標は格納時と同じ binary32 m に揃えてからセルを決める。湿りの初期値は各被覆画素 `max(現在のwet, floor(255*局所被覆率*flow/10000))`。各層の仕上げは1種類。次表の G/B/A は被覆画素の材質係数で、未塗装画素は四成分とも0。UV の発光は A が制御する。[Wall Renderer](../architecture/ARCHITECTURE.md)

| finish / wire u8 | metallic・gloss G | emissive B | UV mask A |
|---|---:|---:|---:|
| Matte / 0 | 0 | 0 | 0 |
| Chrome / 1 | 255 | 0 | 0 |
| Gloss / 2 | 128 | 0 | 0 |
| NeonLuminous / 3 | 0 | 200 | 0 |
| UvNight / 4 | 0 | 255 | 255 |
| Plasma / 5 | 32 | 255 | 0 |

`rattle=B(impulse)`。有効 cap は `hiss=mul(B(flow),5000+B(gain)/2)`、`pitch=基音+floor((10000-B(gain))/10)`、`haptic=max(rattle/2,mul(hiss,assisted ? 6500 : 10000))`。未知 cap は rattle のみ有効、hiss・pitch は0、haptic は rattle/2。離すと次フレームの flow は0。音量・触覚をミュートしても描画と HUD は同じ。音源、出力遅延と実缶に対する校正は A の証明範囲外。[音響・触覚 ADR](../architecture/ADR/ADR-003-procedural-acoustic-and-haptic-can.md)
