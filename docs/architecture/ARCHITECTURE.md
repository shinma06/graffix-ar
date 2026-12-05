# Graffix AR のアーキテクチャ

一本の線から、壁面への合成、端末の振動、翌日の再生までを追跡できる構造にする。Graffix Core が作品の状態と時間を所有する。Spray Engine はその中の物理・ラスタライザであり、Wall Renderer は端末の光・深度と画素を合わせる。作品は GFXC に保存する。

## 6層と4つの検査境界

| 層 | 所有する処理・配置 | 受け渡す値 |
|---|---|---|
| A　検証カーネル | `core/crates/graffix-verified`。境界の整数演算・決定・キー言語、Verus | 前提を最小にした公開 exec。`smoke` は既に本番時刻加算に結線 |
| B　Graffix Core | `core/src/{engine,spray,canvas,raster,live,serialize,scene,timelapse,work,geo}.rs` と収集規則。センサー量子化、履歴、Spray Engine、GFXC、repository の純粋な遷移 | 解決済み mark、二面の差分、感覚イベント・判定 |
| C　UniFFI | `ffi.rs` と export された Rust record/object、生成 Swift、XCFramework 両 arm64 slice | 値・単位・エラーを保持する生成 ABI |
| D　壁・音・触覚 | Metal/RealityKit Wall Renderer、AVAudioEngine、Core Haptics、ARKit・深度・照度・位置 adapter | フレーム番号で同期する壁、合成済み映像、音・振動 |
| E　薄い Swift 6 UI | MainActor の Street / Spray / Map / Feed & Profile、権限、永続 I/O、ナビゲーション、共有 | 利用者操作を C に送り、結果を日本語・AX で表示 |
| F　受入 | 固定センサーの Simulator、実機の許諾壁・屋外・物理出力 | SHA、fixture、画像・動画、観察票 |

| QA 境界 | 同じ入力で比較するもの | 主な失敗例 |
|---|---|---|
| 1　A ↔ B | kernel と登録済み本番 wrapper の境界値、変異・S2C | 結果の捨て置き、引数交換、上限の桁落ち |
| 2　B ↔ C | 独立 wire fixture、生成 Swift のバイト差分、両 slice のリンク | ID 幅、RGBA 長さ、wire 順序の不一致 |
| 3　C ↔ D/E | フレーム番号・patch revision・時計を注入して画素、音指令、UI を比較 | 乾燥時の転送漏れ、片面だけの更新、二重獲得 |
| 4　D/E ↔ F | 同じ経路を仮想壁で再生し、実機で実際の壁・人・音を観察 | 反射の浮き、人物の前後逆転、振動の遅れ |

## 壁に塗膜を載せる

1. ARKit の垂直面または Virtual Street Wall の平面から同じ壁ローカルの入力を作る。B の Spray Engine は物理値を A で決定し、層ごとに解決済みの形・色・時刻を記録する。ライブ、練習、Scene、Replay は `raster.rs` の印を使う。
2. 層ごとに色と表面の2枚を持つ。各 dirty rectangle は半開区間 `[x,x+w)×[y,y+h)`、左上原点、行は +v から −v、列は +u。正の幅・高さ、矩形をテクスチャ内にクリップ。両方とも行優先・密に並べてストライド `4*w`、正確に `4*w*h` B ずつ。B は幅高さを拡幅検査してから乗じる。
3. 色は線形 RGB の premultiplied RGBA8（`r,g,b≤a`、無色透明は全0）。入力色を sRGB から線形に直して塗り重ね、内部の薄い塗膜を16 bitで蓄積し、公開時の光学被覆と最近接丸めは SPEC-01 に従う。補助面は `rgba8Unorm`。R=wetness、G=metallic/gloss、B=emissive intensity、A=UV Night-Only mask、各0…255。ここでの A は材質の指定であり被覆率は色面の alpha から読む。湿りは u32 の `FrameOutputF.canvas_ms` で減る。[塗膜の係数](../specs/SPEC-01-spray-and-ink-physics.md)
4. 同じ tick の塗り・乾燥で変わった画素の和集合を層・64 px角タイルごとの最小外接矩形にする。画素または層構成が変わればセッション全体の `revision:u64` を1進め、その世代の `DirtyPatchF.revision` を揃える。乾燥だけでも R が変われば進む。変化なしは空列・同じ revision。undo/redo・消去は新旧の領域を含める。可視性や並びだけの変更も層リストと同じ revision でコミットする。u64 上限ではセッション snapshot を保存して新セッションを開始、同一 session 内で wrap しない。
5. B は編集間の dirty rectangle をタイル単位で併合し、次の tick で塗り・乾燥分と合わせて最終画素を返す。FrameOutputF の `base_revision` は直前に成功した tick の世代（初回0）。D は受信済み世代が `base_revision…revision` の範囲なら、最終 revision の全矩形・両面・層リストを検査して一括適用する。区間途中の全層 snapshot を先に受け取っていても、併合済みの差分で最終画素が揃う。古いフレームは frame_id で破棄する。フレームの取りこぼし、受信済み世代より先の base_revision、view の変更、`reset_surface`（途中の寸法変更を含む）、セッション再接続は full_patches() の全層 snapshot で再構築する。部分適用の失敗時も再同期する。乾燥が終わった静止画でテクスチャを送り直さない。環境光・視点が変われば GPU uniform だけを更新する。

Virtual Street Wall の画面入力と Wall Renderer は u・v ともに −1…1 m の表示範囲を共有する。左上は (−1, +1) m。塗膜の `WallViewF` が広がってもタイルをこの範囲内の実座標に置き、同じ座標をタップしたときの表示位置を保つ。表示範囲を指定しない AR の壁メッシュでは `WallViewF` の全域を使う。

### メモリと乾燥転送の上限

- 公開する色・表面は64×64 pxのタイル対（8 B/px、32 KiB/対）で疎に管理する。CPU 内部の色成分は各16 bitで、追加の4 B/pxも下記の予算に含める。全層の非空タイル対合計は1024対以下。W2-A の GPU 塗膜テクスチャ常駐量は合計32 MiB（2048²の一面を全面塗布した二面分）。空タイルは確保せず、全32層に個別の全面テクスチャを予約しない。層ごとの UV・材質は合成直前まで保持する。画面のカメラ画像・最終表示用 render target は別勘定。
- CPU の描画予算は128 MiB。色・表面・湿り値と時刻、セル余り、タイル索引、履歴の描画キャッシュ、未送信パッチ・再同期用 staging の同時確保容量を含む。W1-B は全層 snapshot の返却領域も見積もり、常駐量と一時領域のピークを拡幅検査する。確保前に空タイルや再生成可能なキャッシュを解放し、なお上限を超える操作は `CapacityReached`。既存の作品・描画世代・履歴は操作前の状態を保つ。GPU の色・表面が両方収まることも同じ操作単位で検査する。
- 乾燥専用の転送は canvas_ms で前回から100 ms以上経った tick で1回（最大10 Hz）。非空の湿ったタイルだけを (layer_id, tile_y, tile_x) の巡回順で処理し、1回最大128対、両面で最大4 MiB、毎秒最大40 MiB。100 ms に満たない tick と乾燥完了後は乾燥転送0 B。遅延時の追い付きバーストは行わない。タイル選択時に SPEC-01 の絶対時刻差で湿りを評価し、前回送った R と違う矩形だけを送る。最後の R=0 を反映して巡回集合から外す。塗り・undo・再同期の転送は別に計数する。
- 同一世代の再同期は各タイルの最後の公開時刻の R を返す。転送を待つタイルも新しい dab の計算には現在の時刻で湿りを使う。試験では、全面を塗った1層と離れた2個の湿潤タイルを用い、CPU/GPU の容量上限、未送信タイルの公平な巡回、最終 R=0 と空の転送列を確認する。

### 調光と合成順

壁の撮影色を線形化した `wall`、局所輝度 `Y` と周囲9点平均 `meanY` から `grain=clamp((Y+0.05)/(meanY+0.05),0.6,1.4)` を作る。外周の参照は端画素を複製。露出と壁材の明暗は同じカメラフレームを用いる。仮想壁では同じ位置の生成素材を参照する。以下の係数は色面を0…1、補助面を255、LightingMix を10000で割る。

各表示層を背面から順に `a=color.a`、`reveal=(1-uvMask)+uvMask*uvMix`、`alpha=a*reveal*freshness` とする（freshness は opacity_bps/10000）。`a=0` は透明。`pigment=(color.rgb/a)*grain*ambientMix`。壁法線 N、光 L、視線 V の正規化 half-vector H で `spec=(0.65*metallic+0.35*wetness)*max(0,N·H)^32` とし、層を `dst=dst*(1-alpha)+(pigment+spec)*alpha` で合成する。発光の寄与は `(color.rgb/a)*alpha*emissive*bloomMix`。下の層の発光にも上層の `1-alpha` を掛ける。Plasma の脈動は `0.875+0.125*cos(2π*(canvas_ms%2000)/2000)`、Reduce Motion 時は1。最終発光を足し、半径4 px の分離 Gaussian（σ=2、各軸正規化）を0.35倍して重ねる。撮影・仮想壁はこの表示係数を使う。CPU の作品スタジオとサムネイルでは、独自に照らす下地に合わせて発光を1.65倍、ぼかしの加算係数を0.65とする（SPEC-03）。露出・出力色空間を揃えて表示する。全ての層の UV を隠しても下地が正しく現れるよう、調光は層の合成前に行う。

人物と壁の距離を同一座標に合わせ、深度付き人物マスクで手前の画素を最後にカメラ色へ戻す。写真・Reel は同じ合成済みターゲットから取得する。LiDAR の sceneDepth と人物 segmentation の可用性は個別に照会する。欠測・非対応時は機能状態を明示して通常の壁表示を続ける。[Apple の人物遮蔽](https://developer.apple.com/documentation/arkit/occluding-virtual-content-with-people)

## StreetRepository

読取 snapshot は端末内作品、オリジナルの世界4都市のショーケース、公開メタデータから組み立てる。書込み adapter は SQLite 等の原子的なストアで権利・receipt・反応・索引を同時更新し、B が返した遷移をそのまま適用する。カタログ更新は一時 snapshot に検証してから置換し、重複 ID・無効な報酬・未検証リンクを拒否する。作者名の変更後も ID と獲得済みの道具は維持。外部配信を追加する箇所は同じ読取・取引インターフェースの adapter。ローカル下書きと非公開位置は同期対象から外す。[公開面](../specs/SPEC-06-ios-experience-uniffi-and-acceptance.md)

## 変更の担当と波及

| 変更 | 決定者・実装 | 同時に照合するもの |
|---|---|---|
| 噴射、減衰、鮮度、獲得、地理・key | W1-A はシグネチャ・証明・変異、W1-B は実呼出 | INTENT、差分試験、receipt、S2C 登録 |
| GFXC・保存・再生・patch | W1-B | golden bytes、旧作品取込、二面の全面再構成、生成 Swift |
| シェーダ・音源・実缶入力 | W2 | 同じ frame の実壁/仮想壁、人物を含む撮影、GPU/音の実測 |
| カタログ・SNS・Locker・4画面 | W3 | W1 の repository、AX・オフライン・取消、実機の許可と共有 |
| 配信 adapter、校正・リリース可否 | W4 と独立 reviewer | 既存作品、権利、現地観察、3 CI の同一 head |
