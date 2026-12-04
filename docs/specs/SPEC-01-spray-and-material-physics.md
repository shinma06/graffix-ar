# SPEC-01　噴射、塗膜、音響パラメータ

対象は新たに記録する Spray v3。既存作品は保存済み dab / drip を描画し直す。W1-A は整数の関数 `spray_physics`、W1-B は浮動小数入力・レイと壁の交差・スタンプ、W2-A は出力機器を担当する。

## 入力と数値系

`B=10000`（basis points）、距離・半径・速度は mm・mm/s、時間は ms。非負の整数除算は床、`cl(x,l,h)=min(max(x,l),h)`。B 層で非有限の姿勢・距離を棄却し、その tick の生成数・音量を 0 にする。有限値は単位変換後に半整数を絶対値の大きい側へ丸め、距離 `d=cl(mm,0,10000)`、速度 `s=cl(mm/s,0,100000)`、入射余弦の絶対値 `c=cl(bps,2000,B)`、攪拌・入力圧 `q,p∈[0,B]`。負の dt は 0、単一更新は 100 ms まで。積は u64、時刻差は飽和減算。入力距離の精度は証明対象外。

| cap | 接射半径 n | 傾き k (bps) | 半径上限 m | 流量 f (bps) | 帯域基準 H (Hz) |
|---|---:|---:|---:|---:|---:|
| Fat | 30 | 3800 | 550 | 16000 | 1400 |
| Standard | 15 | 2300 | 350 | 10000 | 2200 |
| Skinny | 8 | 1200 | 200 | 6000 | 3200 |
| Needle | 4 | 500 | 100 | 3000 | 4200 |

```text
minor = min(m, n + k*d/B)
major = min(900, minor*B/c)
D     = max(350,d)
base  = cl(8500*f*350*350/(B*D*D),400,8500)
speed = cl(250*B/max(250,s),2000,B)
shake = jitter + (B-jitter)*q/B
alpha = (((base*speed/B)*shake/B)*p)/B
flow  = min(B, f*p/16000)
```

`jitter=1000+(noise mod 5001)`（各 dab の局所系列、下記）。`0≤alpha,flow≤B`。速度・距離だけを増やして濃度は増えず、入射が浅くなると長軸は短くならない。Standard、d=350、c=B、s=0、q=p=B は短長軸 95 mm、alpha=8500。d=700 なら alpha=2125。Casual は現行 `PRESETS` の半径・opacity・softness・spacing を固定し、速度・角度・攪拌・圧の変化を無視する。

Real の softness は `min(9000,2000+3*d)` bps（既存の `0.2+0.3*距離[m]` に対応）。経路長に沿って `max(3,33*minor/100)` mm 間隔、静止時 150 ms ごとにスタンプする。Casual の Broad/FinePen/Marker/Soft は順に半径 mm＝50/12/35/90、opacity bps＝9000/9500/10000/3500、softness bps＝4500/1500/600/9000。間隔は現行比率 0.33/0.35/0.30/0.50 を掛け、下限 3 mm（B 層の既存プリセット経路）。

**垂れ**　Real の壁ローカル (u,v) を 40 mm で床除算した格子・材質ごとに、当該 stroke 中の `DripState { remainder_bps:u16, total_bps:u32 }` を (0,0) で開始する。閾値 L は MopInk 20000、他 40000。飽和前の累積塗布量の閾値倍数を跨ぐごとに1本生じる。各 dab で `sum=cl(remainder,0,L−1)+cl(alpha,0,B)`、`total'=min(110000,min(total,110000)+cl(alpha,0,B))`。次状態は `(sum mod L,total')`。`sum≥L` なら **最初の閾値からの累積余剰** `over=total'−min(total',L)` を使い、長さ `min(450,80+over*60/B)` mm、幅 `5+word3 mod 5` mm、中心 `(u + (word2 mod 21)−10 mm,v)`、方向 −v、opacity=9000 bps。各剰余を符号付き整数に拡張してから原点へ加算する。たとえば通常材に alpha=10000 を12回置くと4、8、12回目で80、320、450 mm。累積表示用の上限到達後も剰余を更新するため発生判定は続く。Casual は垂れを発生させない。

## 塗膜と再現性

| 材質 ID | 乾燥期間 T (ms) | metallic (u8) | 外観 |
|---|---:|---:|---|
| 0 Matte | 4000 | 0 | 乾燥で鏡面反射を弱める |
| 1 Chrome | 6000 | 240 | 乾燥後も金属反射を残す |
| 2 Fluo | 3000 | 0 | 顔料色を発光色として併用 |
| 3 MopInk | 9000 | 0 | 滞留下の垂れを強める |

塗布 `t` と評価 `now` は `StrokeTiming` と同じ **canvas time（u32 ms）**。Wall/Practice は Engine の累積 tick、Timelapse は評価する再生位置に対応する原稿の canvas time（シークや休止区間圧縮の後も同じ写像）、Lens で開いた作品は常に fully dry（wetness=0）。`age=min(T,now.saturating_sub(t))`、`wet=B*(T-age)/T`。最後に可視 alpha>0 を塗った材質が画素を所有する。補助面は **RGBA8（Metal `rgba8Unorm`、4 B/画素）**、R＝`255*wet/B`、G＝表の metallic、B＝Fluo の発光マスク255（他0）、A＝255（予約）。空画素＝(0,0,0,255)。描画更新と乾燥再評価の双方で `DirtyPatchF.revision`（surface revision）が単調増加し、固定時刻では色面・補助面それぞれが再現する。風化係数は [SPEC-03](SPEC-03-buff-weathering-and-lifespan.md) に従う。

各 stroke の `seed:u64` と保存順の親 dab ordinal `i:u32`（0 始まり）から、局所系列の初期状態 `max(1,seed XOR ((u64(i)+1)*0x9E3779B97F4A7C15 mod 2^64))` を作る。遷移は現行 xorshift64*（`x ^= x>>12; x ^= x<<25; x ^= x>>27`、u64）。返値は `x*0x2545F4914F6CDD1D mod 2^64`。第1語は jitter、2・3語は drip の u-jitter・幅に予約し、不発でも飛沫に転用しない。Real の粒数 `min(16,minor/20+major/80)`、Casual は0。粒 j（0始まり）は第 `4+2j` 語と `5+2j` 語で、壁の +u, +v 方向へそれぞれ `(word mod (2R+1))−R` mm ずらす（`R=major+minor`、楕円の回転は作用しない）。半径 `max(1,minor/16)` mm、opacity は親の bps を8で床除算する。wire opacity は `f32(f64(bps)/10000)`、復元は有限性検査後 `floor(clamp(f64(opacity),0,1)*10000+0.5)`。再生では保存軸を m→mm に同様に丸め、保存済み drip は再生成しない。粒から親 dab・追加の滴・台帳イベントは生成しない。

## SensoryFrameF

tick ごとの `frame_id:u64`、`hiss_gain_bps=flow`、`center_hz=cl(H+p/10−min(d,2000)/2,300,6000)`（符号付き中間値）、`q_milli=700+flow/5`、`rattle_gain_bps=cl(impulse_bps,0,B)`、`haptic_intensity_bps=flow`、`haptic_sharpness_bps=base` を返す。未噴射は連続 gain と触覚を 0 にする。単発 rattle は噴射と独立。Casual の噴射中は gain・haptic_intensity_bps・sharpness＝選択プリセットの opacity_bps、q_milli＝700+opacity_bps/5、中心 Hz は Standard の H と p=B で算出する。停止中は両 mode とも q_milli=700、hiss・haptic の gain/intensity/sharpness=0、rattle は impulse に従う。D 層で Hz を実サンプルレートの 0.45 倍以下に制限し、各出力をミュート可能にする。実際の音圧や遅延はモデルの保証に含まない。

**受入**　各 cap の距離端・c=2000/B・p=0/B、T−1/T/T+1、同一 seed の再生、塗布が窓外にある場合を対象にする。Verus は整数範囲・単調性、Proptest は同一 dab 列の増分/全面一致、Swift は frame ID と停止イベントを照合する。

## A層シグネチャ

`graffix_verified::spray_physics` の公開 exec を下表で固定する。距離・軸・間隔は mm、速度は mm/s、時刻は canvas ms、比率は bps。cap/材質/preset は型付き enum（上表の順、wire 値は各0始まり）、mode は Casual/Real。B が未知 ID を InvalidInput として拒否する。A は距離・速度・角度と比率を先の入力域にクランプし（sensory の base/flow/impulse も0…B）、軸引数は minor 0…550、major 0…900。乱数語は B が上記系列から渡す。

| pub fn（Rust） | 返値 / S2C 登録 `[wrapper_fn, kernel_fn]` |
|---|---|
| `pub fn footprint(cap: Cap, d_mm:u16, cos_bps:u16) -> (u16,u16)` | (minor,major)。`[real_axes, footprint]` |
| `pub fn deposit(cap:Cap, d_mm:u16, s_mm_per_s:u32, q_bps:u16, p_bps:u16, word1:u64) -> (u16,u16,u16,u16)` | (alpha,base,flow,softness) bps。`[real_deposit, deposit]` |
| `pub fn spacing_mm(minor_mm:u16) -> u16` | Real の間隔。`[real_spacing, spacing_mm]` |
| `pub fn drip_step(state:DripState, material:Material, alpha_bps:u16, word2:u64, word3:u64) -> (DripState,Option<Drip>)` | `Drip { length_mm:u16,width_mm:u8,u_jitter_mm:i8,opacity_bps:u16 }`、未到達 None。`[advance_drip, drip_step]` |
| `pub fn wetness(material:Material, painted_ms:u32, canvas_ms:u32) -> u16` | wet bps、t 以前は B、乾燥後0。`[paint_wetness, wetness]` |
| `pub fn splatter_count(minor_mm:u16, major_mm:u16) -> u8` | Real の粒数。`[particle_count, splatter_count]` |
| `pub fn splatter_offset(minor_mm:u16, major_mm:u16, word:u64) -> i16` | 軸1本の符号付 mm。`[particle_offset, splatter_offset]` |
| `pub fn sensory(mode:Mode, cap:Cap, preset:Preset, spraying:bool, d_mm:u16, p_bps:u16, base_bps:u16, flow_bps:u16, impulse_bps:u16) -> Sensory` | `Sensory { hiss_gain_bps,center_hz,q_milli,rattle_gain_bps,haptic_intensity_bps,haptic_sharpness_bps }` 全て u16、frame_id は B が付与。`[spray_sensory, sensory]` |

W1-B の登録先は `core/src/spray_physics.rs`。本番の spray と raster が同じ wrapper を使う。
