# SPEC-06　iOS 体験、UniFFI と受入

Swift 6 は権限・センサー・媒体・ストレージ・画面を担当する。公開境界は UniFFI が生成する record / enum / object。Swift に物理式・獲得条件・URL テンプレートを置かない。以下は W1 の接続先と W2–3 の画面契約である。現行の `Engine`、`SavedWork`、`TimelapseReplay` を拡張する。

## A層シグネチャ

この仕様が新設する A 関数は0件。W1-B が以下の入力型で各仕様の公開 kernel へ委譲し、C 層で Swift 向け record に写す。型名の右側は定義元のモジュールに属する。SP が spray_physics、GC が gfxc_codec、LV が lighting_visibility、DC が drop_collection、GL が geo_links を指す。

| 接点 | そのまま使う A 関数の型（引数は順序どおり） |
|---|---|
| tick / 振り | `SP::distance_gain(u32)->u16`、`agitation(u16,u16,u32)->u16`、`deposition(u32,u32,u16,u16,u8,bool)->u16`、`flare_cone(u32,i32,u8)->Cone`、`drip_step(u16,u16,u32,u32)->DripStep`、`wetness(u8,u32,u32)->u8`、`sensory(u16,u16,u16,u8,bool,u16,u32)->Sensory` |
| save / load / replay | `GC::take(u32,u32,u32)->Option<u32>`、`block_len(u32,u32,u32)->Option<u32>`、`smoke::bounded_u32_add(u32,u32)->u32` |
| 環境光 / 鮮度 | `LV::compute_lighting_state(u32,i32)->LightingMix`、`compute_wall_freshness(u64,u32,u32,bool,u64)->WallFreshness` |
| 獲得 / 所持 | `DC::can_claim_drop(u64,u64,u64,u32,u32,bool)->ClaimDecision`、`unlock_reward(u64,u8)->UnlockResult`、`has_entitlement(u64,u8,u8)->bool` |
| 地図 / 外部リンク | `GL::cell_key(i32,i32)->u32`、`normalize_heading(i64)->u16`、`heading_delta(i64,i64)->i16`、`within_radius_approx(u32,u32)->bool`、`is_valid_key(u8,&[u8])->bool` |

## ID と失敗の共通型

| 型 | wire / Swift | 範囲・寿命 |
|---|---|---|
| WorkId、CreatorId、DropId、SpotId、CollectorId | B は `WorkId(String)`、`CreatorId(String)`、`DropId(String)`、`SpotId(String)`、`CollectorId(String)`。UniFFI custom type の基底は String、JSON は string | 新規は小文字 UUID またはカタログの小文字 ASCII slug（1…64 B、`[a-z0-9][a-z0-9_-]*`）。既存のローカル WorkId は取込表で安全な UUID に対応付ける。パスを外部 ID から組み立てない |
| WallId | u64 / UInt64 | Engine セッションの平面 ID。永続化は SpotId、緯経度、任意の高度・方位、壁面 offset |
| LayerId | B は `LayerId(u32)`、UniFFI custom type の基底は UInt32、GFXC は u8 | 1…255、作品内一意。同時32層。空いている最小値から採番、履歴で参照する ID の再利用は履歴解放後 |
| RewardId | B は `RewardId(u8)`、UniFFI custom type の基底は UInt8 | 0…63、種別と slot は SPEC-04。Ink と Cap の所持を独立表示 |
| FrameId、Revision | u64 / UInt64 | 1セッション内の通番。0は開始前。WallId の再利用時もセッションを区別する |

| `CoreError` variant | 発生境界と画面への返し方 |
|---|---|
| `NoWallLocked` | 壁が必要な save / 操作。再選択または仮想壁へ |
| `CorruptData(String)` | CRC、レコード、非有限座標、破損したローカル保存。原本を保ち診断文で分岐しない |
| `UnsupportedSchema` | GFXC の schema 不一致。上書きせず原本を保持 |
| `InvalidInput` | layer の順序、仕上げ、キー、非有限な UI 引数、未知 ID/報酬。入力前の状態へ |
| `InvalidCoordinate` | 地理入力の範囲外。地点を付けずに原稿保存可 |
| `CapacityReached` | 32層・ID・描画上限、GPU の塗膜二面合計32 MiB または CPU の描画用128 MiB の超過。事前判定で操作全体を保留し、層の整理や undo 後に再試行 |
| `Conflict` | 古い session / 更新世代 / revision 枯渇。現在の snapshot を読み直す |
| `NotEntitled` | 未所持の署名道具を選択。該当 DROP または標準道具を表示 |

位置・会期による通常の獲得結果は `ClaimDecision` で返す。カメラ・写真の権限、OS の URL 起動失敗、ストア I/O、共有キャンセルは Swift 側で扱う。権限拒否でも原稿・Feed・仮想壁は利用できる。

## 公開面

| オブジェクト・操作（Rust 表記） | 入力 / 戻り値と順序 |
|---|---|
| `Engine.tick(FrameInputF) -> Result<FrameOutputF,CoreError>` | `FrameInputF` は現行の camera_position/ray_origin/ray_dir/plane_upserts/plane_removals/lidar_center_depth_m/tracking/spraying/dt_seconds を保持し、`pressure_bps:u16,tilt_mdeg:i32,material:WallMaterialF,cap:SprayCapF,finish:FinishF,layer_id:LayerId,ambient_lux:Option<u32>,sun_elevation_mdeg:Option<i32>` を追加。mode と選択色は Engine 状態。材質は Concrete/Brick/MetalShutter。入力の material は同じフレームの出力に載せ、Wall Renderer が下地の合成に使う。噴射時の cap は入力値を採用する。B が速度を接地点間差分から求める |
| `shake_with_impulse(impulse_bps:u16)` | Motion または仮想の振る操作。次 tick までの入力を飽和和で合算し一度消費。現行 `shake()` は固定 impulse=3400 の委譲 |
| `FrameOutputF` | 現行のロック・距離・信頼度・UV・dabs_added・canvas_dirty・stroke_active・spray に `frame_id:u64,canvas_ms:u32,base_revision:u64,revision:u64,reset_surface:bool,patches:Vec<DirtyPatchF>,audio:AudioSensoryF,lighting:LightingMixF` を追加。base_revision は直前に成功した tick の revision（初回0）。受信済み世代と一致すれば、複数編集と乾燥を含む全差分を一括適用できる。base_revision 不一致、view 変更、reset_surface（tick 間の寸法変更を含む）、再接続は full_patches() で再同期する |
| `DirtyPatchF` | `layer_id:LayerId,revision:u64,x:u32,y:u32,width:u32,height:u32,color_rgba:bytes,surface_rgba:bytes`。二面とも4wh B。surface は wetness,metallic,emissive,uv_night。左上原点 |
| `full_patches()->CanvasSurfaceF` | 同じロックから `{revision:u64,view:Option<WallViewF>,layers:Vec<LayerF>,patches:Vec<DirtyPatchF>}` を返す。FrameOutputF にも同じ view と layers を載せる。全層共通の `WallViewF{frame:CanvasFrameF,min_u_m:f32,min_v_m:f32,width_m:f32,height_m:f32,width_px:u32,height_px:u32}` は現行 live.rs の外接範囲（余白0.10 m、外向き0.25 m 刻み、基準256 px/m、最長辺2048 px）を用いる。範囲変更は全層・全面更新。空の view=None で前の壁画を消す |
| `AudioSensoryF / LightingMixF` | audio は `frame_id:u64,canvas_ms:u32,rattle_bps:u16,hiss_bps:u16,pitch_hz:u16,haptic_bps:u16`。lighting は `ambient_bps:u16,bloom_bps:u16,uv_bps:u16`。音・触覚と画面で同じ frame を消費。ロック・噴射を維持した16 ms未満の tick では、空間サンプルの間も直前の flow/gain を維持し、振った瞬間の impulse は一度消費する。離した tick で gain=0 の減衰を開始し、追跡喪失で停止する |
| `lock_wall(id) / unlock() / set_mode(mode) / undo() / redo() / clear()` | 既存の壁と履歴操作。仮想壁は同じ plane/frame 入力を供給し、同じ tick/render 路を通る |
| `add_layer(role:RoleF,finish:FinishF)->LayerId`、`select_layer(id)`、`remove_layer(id)`、`move_layer(id,index:u8)`、`set_layer_visible(id,visible:bool)`、`layers()->Vec<LayerF>` | 背面 index=0。`LayerF{id,role,finish,visible}`。初回描画は Base/Matte、既存の層を選んで描く。別 finish の選択は対応層を選ぶか追加する。削除・並替・表示を含めて undo。最終層削除で空。selected_layer() と FrameOutputF.selected_layer_id は選択中の LayerId、空のとき None。噴射中は選択済み層と input.layer_id の一致を要求し、不一致は InvalidInput。finish 不一致・空の層リストでは吐出を止める |
| `set_spray_color_rgb(color:ColorF)`、`preview_flare_cone(cap,distance_mm,tilt_mdeg)->FlareConeF` | Locker の reward.color（alpha=255）を装填する。set_color でパレットに戻る。対応する仕上げ層を選択し reward.cap を tick に渡す。FrameOutputF.flare_cone は距離推定があるときの同じ `{side_mm,up_mm,down_mm}`（u16）、距離未取得なら None |
| `preview_full_flow_drips(distance_mm:u32)->u8` | 液だれ警告のプレビュー。新しいセルへの全圧1サンプルを既存の `spray_drip_step(0,10000,distance_mm,0)` に渡し、その本数を返す。Swift は1本以上なら警告を表示する |
| `serialize_canvas()->bytes / load_canvas(bytes)`、`SavedWork.new(bytes)` | SPEC-02 に従う。保存失敗時は原稿を保持。`render_scene(config,distance_m)` は3照明×3素材、0.5…30 m。`timelapse_export(request)` は fps・時刻・フレーム画像を B で決める |
| `wall_replay_frame(work_id:WorkId,t_ms:u32)->WallReplayFrameF` | `{work_id,t_ms:u32,duration_ms:u32,canvas_ms:u32,patches:Vec<DirtyPatchF>,complete:bool}`。時刻を期間にクランプ。同じ場所で再生し、後方 seek は全層を再構築。再生が編集用 revision を消費しない |
| `SavedWork.wall_replay_player(work_id)->WallReplayPlayer`、`advance_to(time_ms)->WallReplayFrameF` | プレイヤーごとに直列に呼ぶ。初回と後方 seek の reset_surface=true は全層を透明にしてから適用。前進では前回以降の mark と湿りの変化を含む差分、同時刻は空列。stateless の wall_replay_frame は常に全面。各プレイヤーの差分は返却順に適用する |
| `feed(after:Option<WorkId>,limit:u16)->FeedPageF`、`profile(id:CreatorId)->ProfileF`、`locker(id:CollectorId)->LockerF` | repository snapshot から生成。feed は更新時刻降順・同値 WorkId 昇順、limit は1…100。`FeedPageF{items,next:Option<WorkId>}`。項目は WorkId、種別、作者、再生参照、任意の DropId。profile は作者名、検証済みの参照、公開作品。locker は RewardId・獲得元・選択状態 |
| `feed_for_collector(after,limit,collector_id:Option<CollectorId>)`、`reaction_summary(work_id,collector_id)->ReactionSummaryF` | 同一 snapshot の heart_count / fire_count（u32）と reacted_heart / reacted_fire（bool）を FeedItemF または単一作品の要約で返す。匿名 feed は総数を表示し両フラグは false。参照だけでは保存しない |
| `spots(filter,center)->Vec<SpotF> / spot(id)->SpotF`、`external_url(kind:u8,key:bytes)->String` | spot は SpotId、座標、種別、作者、任意の作品・DROP・報酬。無効な key は InvalidInput。Swift は確定タップで開く |
| `react(work_id:WorkId,collector_id:CollectorId,kind:ReactionKind)->ReactionF`、`claim_drop(drop_id:DropId,collector_id:CollectorId,now_ms:u64,fix:Option<LocationFixF>)->ClaimReceiptF` | repository が時刻の高水位を永続化して取引を直列化し、B は SPEC-04 の effective_now_ms で判定。反応は heart/fire の別で各1件。`ReactionF{hearts:u32,fires:u32,already_set:bool}`。`ClaimReceiptF{drop_id,decision,reward_id:Option<RewardId>,unlocked:bool}`、再試行で同一 receipt |
| `publish(work_id,spot_id:Option<SpotId>) / unpublish(work_id)` | 所有原稿から公開索引を原子的に更新。取り下げてもローカル作品を保つ |
| `delete_draft(work_id) -> Result<(),CoreError>` | 同梱作品は InvalidInput。原稿の登録、公開状態・地点、反応を同じ compare-exchange で除去する。未登録・削除済みの自作 ID は成功し、再試行で副作用を増やさない |

StreetRepository は新しいストアの初回生成時に `first_run_ms` を compare-exchange で一度だけ保存する。同梱4都市の作品の作成時刻と DROP 開始はその時刻、終了は28日後。既存ストアに初回時刻がない場合は元の開催窓と receipt を引き継ぐ。初期化の I/O 失敗は呼び出し側へ返す。wall_freshness と drop_status は時刻の高水位が進むときに保存し、同時刻と巻戻しでは読み取った snapshot で判定する。

UniFFI の `bytes` は Vec<u8>、Swift は Data。B の各 ID は個別の Rust newtype とし、隣接引数の取り違えをコンパイル時に防ぐ。C の UniFFI custom type で妥当性を検査して lift/lower する。LayerId は1…255を検査してから GFXC の u8 に変換する。B の `is_entitled(owned:u64,kind:RewardKind,slot:RewardSlot)` は `RewardKind`（Ink/Cap）と `RewardSlot(u8)`（0…31）を別型で受け、最後の A 呼出でのみ kind、slot の順に u8 へ変換する。ARC オブジェクトはセッションごとに破棄する。エンジンの tick は直列キュー、UI 反映は MainActor。タブ退出・割込・追跡喪失で噴射、録画、音と振動を止め、古い session の非同期結果を破棄する。

W1-B は確保済みの容量と要求容量を照合し、W2-A は同じ GPU タイル上限を使う。乾燥だけの更新は canvas 時計で100 ms以上間隔を空け、最大4 MiB/回（40 MiB/s）、湿ったタイル内の変更矩形に限る。通常描画・全面同期とは分けて転送量を記録する。[単位・転送順](../architecture/ARCHITECTURE.md)

## 画面と AX ID

固定タブは Street（起動）、Spray、Map、Feed & Profile。`{a,b}` は各 ID に展開、`<id>` は永続 ID、`<key>` は小文字 ASCII の列挙名。画面名・操作名は VoiceOver 向けに日本語化し、AX ID はロケールから独立させる。

| 場面・観測する操作 | 安定した accessibilityIdentifier |
|---|---|
| タブ移動 | `tab.street`、`tab.spray`、`tab.map`、`tab.feed` |
| Street の面選択、補正、作品・リプレイ、反応、音楽、獲得、缶 | `street.{camera,permission,virtualWall,anchorTier,align,confirm,can,wall,pieces,freshness}`（pieces の値は WorkId）、`street.piece.<id>`、`street.replay.{start,pause,seek,close}`、`street.replay.speed.<n>`（1・2・4）、`street.{heart,fire,musicLink,claimDrop,claimStatus,creator}`、`street.drop.{claim,close,location,teleport}`、`street.light.auto`、`street.music.open`、`street.align.{horizontal,vertical,rotation,reset,apply}` |
| AR Photo / Reel | `capture.{photo,reel,start,stop,preview,creditArtist,creditTrack,occlusion,share,save,cancel}`。初期クレジットは両方 ON。共有前にプレビュー、キャンセルで一時ファイル削除 |
| Spray の操作と選択 | `spray.{lock,virtualWall,trigger,pressure,tilt,shake,shakeRing,distance,flareReticle,capWheel,undo,redo,clear,adjust,save,saved}`、`spray.mode.<key>`、`spray.cap.<key>`、`spray.finish.<key>`、`spray.color.<key>`、`spray.{audio,haptics}`、`spray.save.{title,confirm,close}`、`spray.{tools,controls,layers}.close` |
| 層と仮想入力 | `spray.layers.{list,rows,add}`、`spray.layer.<id>.{select,visible,forward,backward,remove}`、`spray.role.<key>`、`virtual.{pointer,distance,tilt,pressure,exit}`、`virtual.light.<key>`、`virtual.material.<key>` |
| Map の選択、地点・報酬・徒歩案内・通知 | `map.{list,filters,region,locate,subscribe,unsubscribe}`、`map.filter.<key>`、`map.filters.expand`、`map.city.<key>`、`map.pin.<id>`、`map.row.<id>`、`map.spot.{detail,works,reward,window,walk,openStreet,openDrop,close,retry,teleport}` |
| Feed、プロフィール、公開、Locker | `feed.{section,list,scope,refresh,retry,more,offline}`、`feed.item.<id>`、`feed.{replay,drop,profile,musicLink}`、`feed.{heart,fire}.<id>`、`profile.{name,verified,works,follow,locker,retry,publish,unpublish}`、`profile.publish.{spot,confirm,cancel}`、`profile.link.<key>`、`profile.work.<id>`、`locker.reward.<id>`、`locker.{equip,source}` |
| 自作の保存作品の削除と確認 | `profile.delete.<id>`、`workDetail.delete`、`work.delete.{confirm,cancel}` |
| 作品詳細、Scene Lighting Preview、タイムラプス・動画 | `worksList.row.<id>`、`workDetail.{mode,retry}`、`workDetail.scene.{lighting,material,distance,preview,caption}`、`workDetail.scene.wallColor.<id>`、`workDetail.timelapse.{preview,playPause,scrubber,speed,status,timingNote,progress,export,cancel,credit}` |

Profile の保存作品と自作の作品スタジオに削除操作を置く。確認後、公開中なら公開取消 → 原稿（旧形式の原本・取込コピーを含む）の削除 → 登録解除を1件の削除として実行する。未完了の WorkId は端末に記録し、再起動時に表示前に再開する。完了時にサムネイルを破棄し、Profile・Feed・Map に反映する。同梱ショーケースに削除操作は表示しない。

Feed の Profile から保存作品を選ぶと作品スタジオが開く。記録時刻のない作品は `workDetail.timelapse.timingNote` で再構成した時刻を説明する。Debug の共有先は実際の非空ファイルを受け取り、`share.received` と `share.close` で受領・復帰を確認する。

仮想入力のスライダーは VoiceOver の増減に対応。Scene と Virtual は Day/Dusk/Night × Concrete/Brick/MetalShutter。AR Reel は取得に遅延があるとき、次の壁画像を取得時刻のコマに置き、間のコマを直前の画像で埋める。停止後の尺には最後の表示を使う。AR Reel は縦1080×1920、30 fps、最大30秒の H.264、権利確認済みのアプリ生成音のみ任意で含む。Timelapse MP4 は横1920×1080、30 fps、最大60秒、末尾45フレームは完成画。作品の縦横比を保ち余白を入れる。×1/2/4/8 再生・シーク、書出しの進捗・取消を備える。音楽リンクの再生音や周囲のマイク音を自動収録しない。

Simulator は Debug 引数で専用ストア・固定時計・壁・照度・位置・人物マスク・共有先記録を注入する。Day/Night の画像、パッチ二面、音指令、獲得前後、動画のデコード結果を assert して xcresult に付ける。実写の壁、人物遮蔽、音・手応えの観察条件は[受入表](../verification/ACCEPTANCE_MATRIX.md)に従う。

Street への要求は WorkId、DROP シートの表示指定、壁上再生の開始指定を持つ。初期 Feed の範囲外も解決し、対象作品の読込後に指定を一度だけ適用する。Feed の「壁上で再生」は同じ作品の先頭から自動再生する。仮想壁は距離200 mmを初期値とする。ドラッグの最初の標本を単調時計に対応させ、以後は同じジェスチャー内の時刻差を使う。移動後の60〜90 msの配送途切れでは中間点を静止噴射せず、次の移動標本で補間する。同じ位置の押下を再観測した時点、または押下のまま最後の移動標本から150 ms以上が過ぎた時点で静止とみなし、60 Hzのフレーム時計で終点に吐出する。終点・解放も時刻順に渡し、同じ正方形に表示と入力を対応させる。
