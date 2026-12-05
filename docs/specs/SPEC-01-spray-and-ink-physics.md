# SPEC-01　Spray Engine の噴射と塗膜

Real と Casual は一つの噴射器とラスタライザを共有する。B は壁ローカルの右を +u、上を +v とし、センサーの有限な距離を mm、上向き傾斜を mdeg、接地点の速度を mm/s に最近接丸め（半整数はゼロから遠い側）する。壁なし・追跡不能・非有限の入力では噴射を止める。圧は押し込み操作の正規化値で、感圧非対応端末では親指のドラッグ量を使う。同じ入力列・seed・履歴なら時刻、印、音・触覚指令は一致する。

## A層シグネチャ

全行は `graffix_verified::spray_physics` の `pub fn`。引数に事前条件はない。bps は万分率、`B(x)=min(x,10000)`、`mul(a,b)=floor(a*b/10000)`。積は u64、符号付きの減算は拡幅後、非負値の除算は切捨て。B の本番 wrapper は `core/src/spray.rs` で同名に `spray_` を付ける（例 `spray_deposition`）。

| 公開 Rust シグネチャ | 呼出側に返す値 |
|---|---|
| `distance_gain(distance_mm:u32) -> u16` | `d=clamp(distance_mm,100,3000)`、`min(10000,10000*200²/d²)` |
| `agitation(previous:u16, impulse:u16, dt_ms:u32) -> u16` | `min(10000,max(0,B(previous)-floor(dt_ms/2))+B(impulse))`。停止中も減衰 |
| `deposition(distance_mm:u32, speed_mm_s:u32, pressure:u16, shake:u16, cap:u8, assisted:bool) -> u16` | 下式の1サンプルの塗料量。未知 cap または圧0なら0 |
| `flare_cone(distance_mm:u32, tilt_mdeg:i32, cap:u8) -> Cone` | `Cone{side_mm:u16,up_mm:u16,down_mm:u16}` は着弾点からの半幅、上幅、下幅。未知 cap は全0 |
| `drip_step(previous:u16, flow:u16, distance_mm:u32, dt_ms:u32) -> DripStep` | 下記のセル負荷と乾燥から `DripStep{count:u8=s/48000,remainder:u16=s%48000}`。最大2本 |
| `wetness(initial:u8, painted_ms:u32, canvas_ms:u32) -> u8` | `max(0,initial-floor(canvas_ms.saturating_sub(painted_ms)/16))`。飽和時計の両端でも巻戻らない |
| `sensory(flow:u16, gain:u16, impulse:u16, cap:u8, assisted:bool, previous_hiss:u16, dt_ms:u32) -> Sensory` | `Sensory{rattle_bps:u16,hiss_bps:u16,pitch_hz:u16,haptic_bps:u16}`、下式。両モードで同一単位 |

| cap / wire u8 | 基準半幅 mm（200 mm 時） | 供給 bps | 基音 Hz |
|---|---:|---:|---:|
| NYFat / 0 | 36 | 10000 | 1800 |
| AstroFat / 1 | 48 | 10000 | 1600 |
| Skinny / 2 | 12 | 8000 | 2600 |
| Needle / 3 | 5 | 6500 | 3200 |
| Calligraphy / 4 | 18 | 9000 | 2100 |

`velocity=max(1500,10000-min(speed_mm_s,1700)*5)`。Real は `p=B(pressure), a=max(2500,B(shake))`。Casual は圧0のとき停止、それ以外は `p=max(5000,B(pressure)), a=max(7500,B(shake))`。`flow=mul(mul(mul(mul(distance_gain(d),velocity),p),a),供給)` の順に丸める。200/400/800 mm の距離利得は10000/2500/625。Real、NYFat、静止、全圧・振り満量ではそれがそのまま塗料量になる。

振り満量10000、追加 impulse=0 のとき、5秒で7500、15秒で2500、20秒で0。Real の供給係数 a は15秒から2500を保つ。B は経過時間の奇数1 msを次 tick に繰り越し、今回の経過と繰越の和から偶数分を agitation に渡す。1 ms 刻みでも2回で1 bps 減る。停止・再開にはキャンバス時計の実際の差を使う。

`q=max(1,floor(基準半幅*clamp(distance_mm,100,3000)/200))`、`t=clamp(tilt_mdeg,-60000,60000)`、`extra=floor(q*abs(t)/30000)`。通常は `side=q`、Calligraphy のみ `side=max(1,q/3)`。`up=q+(t>0 ? extra : 0)`、`down=q+(t<0 ? extra : 0)`。各点は、上側は up、下側は down を縦半径とする半楕円の内側。正面の NYFat は 200 mm で (36,36,36)、+45000 mdeg は (36,90,36)、負角は上下が逆転する。B はこの非対称形を半長径 `(up+down)/2`、中心の上方移動 `(up-down)/2` の単一楕円に置換せず、ラスタライザに上下幅を直接渡す。柔らかさは `1500+2*d` bps（1700…7500、両端に到達）、d はクランプ済み mm。B の画素中心で正規化半径 r を求め、被覆率は `clamp((1-r)/(softness/10000),0,1)`。主軸は壁の +v、垂れは重力を壁面に投影した下向き。

## 時間、蓄積、再現性

押下開始は前のポインタ位置を引き継がず、速度0で1回吐出する。以後 B は未処理時間を保持し、静止・低速では16 msを1回分とする。前の打点からの距離を mm で測り、間隔の目安を `max(3.5 mm, 0.35 × min(side,up,down))` とする。16 ms 周期の打点数でこの間隔を満たせない移動では、現在までの区間を距離÷間隔の切上げ（1 tick 最大64点）に分ける。各点の壁座標と時刻は同一区間を線形補間する。64点を超える瞬間移動にはこの間隔を保証しない。

距離で細分しても吐出量を増やさない。現在の flow × 処理した ms / 16 の整数部をサブステップへ累積差分で按分し、1/16 bps 単位の端数は次回に繰り越す。空間副サンプルの1 mmミストは、薄膜補正後も最大被覆で RGBA8 の半階調に届かない 7 bps 未満を記録しない。通常サンプルでも0 bpsは記録しない。各 dab は按分後の flow と時刻でセルに蓄積し、感覚出力には缶の流量をそのまま渡す。解放で未処理時間と端数を捨てる。1 tick の経過は最大100 ms、バックグラウンド中は加算しない。`canvas_ms` は u32 の飽和加算。乾燥は最後の上塗り時刻との差で評価し、元の初期湿り値と時刻を保持するため、細かく tick しても減衰速度は同じ。時計上限で時間依存の変化が止まる。

### 実缶の挙動を検証する条件

40 mm角のセル `(layer_id,floor(u_mm/40),floor(v_mm/40))` に、余りと最後の dab の canvas_ms を保持する。初回の両値は0。dab 直前の前回との差 `dt_ms=canvas_ms.saturating_sub(last_ms)` で乾かしてから、1サンプル分の負荷を足す。負荷の単位はセル内の累積量で、表示の不透明度とは別に扱う。

`f=B(flow)`、`d=clamp(distance_mm,100,3000)`、`near=max(0,150-d)`。通常は `floor(f/4)` がセルに残る。濃い静止点には `4*max(0,f-9000)`、近すぎる点には `floor(f*near²/512)` を加える。合計が `load`。`s=max(0,min(previous,47999)-12*dt_ms)+load`。1本の閾値は48000。差・積は先に u64 に拡幅し、負になる減算には飽和減算を用いる。`near≤50, load≤55328, s≤103327`、余り≤47999。最大の乾燥積 `12*u32::MAX` も u64 に収まる。4000 ms 以上空けるとどの余りも0から塗り始める。

Real / NYFat、圧と shake を10000に固定した比較。乾いたセルの端から幅40 mmを直進し、開始点を含み隣セルの境界を除く。時刻0、16、32…ms でサンプリングする。表の純累積は `n*load-(n-1)*192`。表は押下直後の初速0の影響を分離して一定速度で測る。近接の例では2点に分けた各半量に整数の負荷則を適用し、半区間ごとの乾燥を引く。

| 速度、距離 | gain / velocity / flow | 滞在時間・サンプル数 n | 1回の load | 純累積 | 垂れ・余り |
|---|---|---|---:|---:|---|
| 0.15 m/s、200 mm（ゆっくり） | 10000 / 9250 / 9250 | 266⅔ ms・17 | 3312 | 53232 | 1本・5232 |
| 0.5 m/s、200 mm（通常） | 10000 / 7500 / 7500 | 80 ms・5 | 1875 | 8607 | **0本・8607** |
| 0.5 m/s、120 mm（近接） | 10000 / 7500 / 7500 | 80 ms・開始1＋2×4 | 開始15058、以降7528 | 74514 | 1本・26514 |
| 0.5 m/s、400 mm（霧） | 2500 / 7500 / 1875 | 80 ms・5 | 468 | 1572 | **0本・1572** |

乾いたセルを距離>150 mm・速度>200 mm/sで直進する場合、対角線でも長さ≤40√2 mm、16 ms の全量換算で最大18回分。flow≤8995、1回分の load≤2248、細分後の合計も閾値に届かない。近接や低速では負荷が増え、濡れたセルに繰り返し戻ると余りから再開する。例として前回の余り47000に16 ms 後、通常の1875を加えると1本・683。4000 ms 後なら0本・1875。100 mm、静止、全圧の最初の1点は1本・7328。Undo/Redo では余りと最後の時刻を一組で復元する。これらは実装の校正目標であり、実缶との比較は実機受入で行う。

B の PRNG は u32 LCG、`state=state.wrapping_mul(1664525).wrapping_add(1013904223)` の更新後の値を1語とする。入力 seed は全 u32 有効。按分後の塗料量が正の各 dab で、クリップ前に常に8語消費する。

| 語（0始まり） | 使い方 |
|---|---|
| 0,1 と 2,3 | 最大2本の drip に順番に割当。長さ `10+word_even%61` mm、幅 `1+(word_odd>>30)` mm、着弾点から下へ。不要な組も消費 |
| 4,5 と 6,7 | 霧の2点。`u=(word_even%2001-1000)*side/800`、`v=(word_odd%2001-1000)*(符号に応じupまたはdown)/800` mm。符号付き拡幅、ゼロ向き丸め。半径1 mm、濃度 `按分後の flow/12`（0の霧は記録しない） |

PRNG の回帰試験は seed=0…3999 から各200サンプルを引く。各 seed の語1・語3がそれぞれ全4幅を含むこと。1/2/3/4 mm の合計回数は語1が199963/200006/200121/199910、語3が200235/200269/199903/199593。

内部の線形 premultiplied RGBA は16 bitで蓄積し、細かな打点が個別の丸めで消えないようにする。RGBA8 を公開するとき、蓄積した被覆率 a に対する薄膜の光学係数を `1 + 2 × max(0, 1 − a/0.08)²` とし、4成分に一度だけ掛けて最近接に丸める。8%以上の塗膜の係数は1。セルの余り、湿り、GFXC の flow は物理量を保持する。

ライブ、Virtual Street Wall、保存後の再生は同じ解決済み mark 列を使う。再生で乱数を振り直さない。ストローク開始時に PRNG を `seed=ordinal` で初期化する。セルの余りは保存済みの dab の座標、flow、距離、時刻を再投入（距離は `clamp(softness_bps.saturating_sub(1500)/2,100,3000)` mm。新規 dab の保存値では d に厳密一致）して復元し、drip・mist は蓄積対象外とする。座標は格納時と同じ binary32 m に揃えてからセルを決める。湿りの初期値は各被覆画素 `max(現在のwet, floor(255*局所被覆率*flow/10000))`。各層の仕上げは1種類。次表の G/B/A は被覆画素の材質係数で、未塗装画素は四成分とも0。UV の発光は A が制御する。[Wall Renderer](../architecture/ARCHITECTURE.md)

| finish / wire u8 | metallic・gloss G | emissive B | UV mask A |
|---|---:|---:|---:|
| Matte / 0 | 0 | 0 | 0 |
| Chrome / 1 | 255 | 0 | 0 |
| Gloss / 2 | 128 | 0 | 0 |
| NeonLuminous / 3 | 0 | 200 | 0 |
| UvNight / 4 | 0 | 255 | 255 |
| Plasma / 5 | 32 | 255 | 0 |

1 tick で複数サンプルを処理したときは最後のサンプルの flow と `gain=distance_gain(distance_mm)` を使う。有効距離の gain は最低44。カーネルは `gain == 0` で無サンプルのフレームを識別し、この場合の `flow` を無視する。サンプルが0個なら `flow=gain=0` とし、`hiss=max(0,B(previous_hiss)-250*dt_ms)`、haptic=0、rattle=B(impulse)、pitch は残響中かつ有効 cap なら基音、それ以外0。初回 previous_hiss=0。経過は実際のキャンバス時計差で、最大40 ms で残響が消える。画面退出・割込みでは adapter と履歴を即停止・初期化する。

120 Hz などで噴射を保持したまま時間・距離のどちらの条件も満たさず、新しいサンプルが生じない場合、B は直前の flow と gain を音・触覚に再利用し、dab を追加しない。

サンプルありでは `rattle=B(impulse)`。有効 cap は `hiss=mul(B(flow),5000+B(gain)/2)`、`pitch=基音+floor((10000-B(gain))/10)`、`haptic=max(rattle/2,mul(hiss,assisted ? 6500 : 10000))`。未知 cap は rattle のみ有効、hiss・pitch は0、haptic は rattle/2。離すと次フレームの flow は0。音量・触覚をミュートしても描画と HUD は同じ。音源、出力遅延と実缶に対する校正は A の証明範囲外。[音響・触覚 ADR](../architecture/ADR/ADR-003-procedural-acoustic-and-haptic-can.md)
