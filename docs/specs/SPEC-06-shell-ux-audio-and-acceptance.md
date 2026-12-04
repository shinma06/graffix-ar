# SPEC-06　Swift シェルと利用者に見える契約

W2 は入力・描画・音響・リポジトリを注入できるようにし、W3 が画面をつなぐ。iOS 27 / Swift 6。W0 の現行 UI は描く・マップ・作品の3タブ、UI 自動試験は作品詳細4件。下記の 4 タブ・Practice Wall・Lens Demo・ROOTS は後続実装の合格条件である。

## Shell の境界

`@MainActor` が表示状態と RealityKit 資源を所有する。フレーム入力は順序を保つ単一 writer で Engine に送る。重い decode・raster・export はメインから外し、結果は session/work/revision を照合して反映する。画面離脱・中断・ロック解除で噴射終了を一度送り、連続音・触覚・センサー購読・未完了 Task を止める。復帰は新しい指示から。音声 callback はロック、I/O、UniFFI を呼ばず、最新の確定係数を読む。

| UniFFI の計画（既存名は維持） | 入出力の意味 | Shell の責務 |
|---|---|---|
| `Engine.tick(FrameInputF) → FrameOutputF` | AR/仮想入力の同一レコード。追加 `sensory: SensoryFrameF` と照準状態 | tick の経過時間と観測を投入、係数で AVAudioEngine と Core Haptics を駆動 |
| `render_patch(base_revision:u64, canvas_ms:u32) → Clear / NoChange / DirtyPatchF` | surface revision、壁配置、色 RGBA8＋補助 RGBA8（rgba8Unorm、4 B/画素、R wetness/G metallic/B Fluo emissive/A=255）、全面/部分 | 同一 revision の素材を Metal へ転送。既存 `renderLiveCanvas` は全面経路 |
| `apply_ledger(command:LedgerCommandF, snapshot:LedgerSnapshotF) → Result<TransitionF,CoreError>` | 取引の提案。確定 receipt と残数・配置・次の回復を分ける | 確定結果を一括永続化。プレビューを台帳へ反映しない |
| `compute_visibility / cell_key / make_external_link` | 時刻・地理・外部参照 → 型付き値または入力エラー | 文言・ピン・メニュー順序を決める。式や host を再定義しない |
| `SavedWork.replay / TimelapseExport` | GFXC → 再生・フレームサイズ・時刻・RGBA | ファイル権限、AVAssetWriter、キャンセル、共有シート |

`DirtyPatchF.revision:u64` は surface revision。paint 更新と乾燥再評価の各回で進める。Wall / Practice の wetness は StrokeTiming と同じ canvas time（u32 ms）、Timelapse は再生位置から得た canvas time、Lens に開いた既存作品は常に fully dry（R=0）。B がこの時刻を選び、Unix ms をここに渡さない。

### 入力側 UniFFI

| 入口（計画） | 単位と確定条件 |
|---|---|
| `FrameInputF.p_bps:u16`、`Engine.tick(input)` | 正規化圧を0…10000に制限。圧なしの押下は10000、離した入力は0。`spraying` が偽なら連続出力を停止 |
| `Engine.shake_with_impulse(impulse_bps:u16)` | 振り1回の強度を0…10000に制限し、次 tick の rattle へ（同一 tick は最大強度）。論理操作 `shake(impulse_bps)` の UniFFI 名。同名 overload を作らず既存 `shake()` は強度10000に委譲 |
| `set_material(material:MaterialF)`、`select_layer(id:u16)` | MaterialF は SPEC-01 の4値。選択層が可視かつ道具と kind が一致するとき描画可 |
| `reorder_layers(back_to_front:Vec<u16>)`、`set_layer_visible(id:u16,visible:bool)` | 現層 ID の完全な順列のみ成功。選択/可視変更時に進行中 stroke を先に終了 |
| `begin_finger_stroke()`、`append_finger_point(u_mm:i32,v_mm:i32,p_bps:u16)`、`end_finger_stroke()` | 壁ローカル +u右/+v上、SPEC-04 の範囲。未開始・二重開始は InvalidInput、空 stroke は捨てる。指を離しても配置は未確定 |
| `prepare_finger_design() → FingerDesignF`、`commit_placement(command:LedgerCommandF,snapshot:LedgerSnapshotF) → Result<TransitionF,CoreError>` | draft を正規化・指紋化。プレビューは台帳を更新しない。確定は apply_ledger と同じ遷移を使い Local writer が永続化する |

`LedgerCommandF` は operation ID、expectedRevision、操作（FingerPlace/Move/Peel/Expire、StickerPlace/Peel）、対象の fingerprint または (pack_id,sticker_id)、必要な from/to と SPEC-02 の配置 transform を持つ。`LedgerSnapshotF` は対象台帳の revision、現在配置・在庫・確定時計。`TransitionF` は更新後の配置・在庫・revision と同一 operation の receipt。空き ID の採番、expectedRevision、移動先の占有、過去の operation の照合は B/C の直列取引内で行う。Swift が台帳算術を再実装しない。

### 共通 ID とワイヤ表現

| 型 | Rust / UniFFI・保存表現 | 一意性と互換 |
|---|---|---|
| WorkId | `{source:Source, id:String}`。source は Local/Seeded/Practice/Demo | Local 新規は UUID、既存 JSON の id は原表記を保持。Seeded は `sample-work-01` 等のカタログ ID。索引キーは常に組を使い、任意入力をファイルパスに結合しない |
| PlacementId | 非ゼロ u32、GFXC STICKERS は LE 4 B | work 内で一意。台帳は採番の上限を世代間で保持し、撤去済み ID を再利用しない |
| OperationId | UUID 16 B、UniFFI/JSON はハイフン付小文字 ASCII | 利用者の1回の確定ごとに発行し再試行で再利用。payload 不一致は Conflict |
| LedgerRevision | u64、UniFFI UInt64、永続ストアは精度を失わない整数 | 初期0、成功取引で checked_add(1)、尽きれば Conflict。重複 receipt は元の世代 |
| LocationId | `{work:WorkId,placement:PlacementId}` | 指紋が占有する配置。緯度経度は識別に使わない。移動先には未使用 ID を割り当てる |
| Fingerprint32 | Rust `[u8;32]`、UniFFI bytes の長さ32を検査、wire は生32 B | W1-B が RustCrypto sha2 の SHA-256 を SPEC-04 canonical_v1 bytes に適用。A は同一性・遷移のみ。digest 一致時は原データ照合 |

### CoreError の統一対応

| variant（既存2種を維持。残りは後続 Wave） | 発生境界 / 戻し方 |
|---|---|
| `NoWallLocked` | 既存 Engine の壁未固定。選択へ戻す |
| `CorruptData(String)` | CRC・切断・不正 UTF-8・非有限幾何・破損台帳（StockError::InvalidState）。原本保持 |
| `UnsupportedVersion` | 未対応の GFXC 版。原本保持 |
| `UnsupportedExtension` | 未知 TLV を保持する作品の編集。鑑賞・無編集書出しは可能 |
| `InvalidInput` | L2 key/enum、層 ID・順序、操作引数、InvalidLocation、入力上限違反。変更前の状態を保持 |
| `InvalidCoordinate` | 非有限/範囲外の地理座標・WallAnchor。位置なしでの保存可 |
| `InvalidDesign` / `Collision` | 空・量子化不能の指描き / 同一 digest で異なる正規形。既存配置維持 |
| `Conflict` | 競合、陳腐化した世代/位置、異なる payload の operationID、ID/世代枯渇。snapshot を再取得 |
| `OutOfStock { next_in_ms:u64 }` | 有効な柄の残数0。次の回復を表示 |
| `AlreadyReacted` / `WorkExpired` | 同一作者鍵による重複反応 / 確定済み失効。初回 receipt は同一 operation で再利用 |

エラー表示は種別から日本語化し、CorruptData の診断文字列は分岐に使わない。ファイル I/O、権限、外部アプリ起動失敗、利用者のキャンセルは各 Swift adapter が扱う。wire 型を変更した PR で Rust と生成 Swift を同時更新する。

## ナビゲーションとアクセシビリティ

初期タブ Wall。タブの安定 ID は `tab.wall`、`tab.lens`、`tab.map`、`tab.blackbook`。遷移時は現在の作品 ID を渡す。位置やカメラが未許可でも Blackbook、Practice、Lens Demo を開ける。

| 入口・操作 | 安定 AX ID（子 ID の前置詞は同一） | テストの観測点 |
|---|---|---|
| Wall で固定→キャップ→押下/離す | `wall.lock` `wall.capWheel` `wall.shakeRing` `wall.reticle` `wall.spray` `wall.layers` | 固定した面だけに mark、離した次 tick で停止。距離・材質・選択層を読む |
| 指描き/貼付・ステッカー | `wall.fingerPad` `wall.place` `wall.move` `wall.stickerPack` | 二度目は移動、キャンセルは無消費。Peel 動作に「選択」「貼る」の代替 |
| Lens / Demo | `lens.demo` `lens.anchorTier` `lens.heart` `lens.fire` `lens.musicBadge` `lens.capture` `lens.credit` `lens.share` | 風化・残り時間、曲のサービス、作者クレジットを確認。共有前に写真を確認 |
| Map の種別と徒歩案内 | `map.filters` `map.pin.<source>.<id>` `map.walk` `map.openLens` | 権限拒否でも一覧、選択作品を Lens で開く。経路は OS adapter に委譲 |
| Blackbook 練習・在庫・巻末 | `blackbook.practice` `practice.surface` `blackbook.inventory` `blackbook.roots` `roots.pillars` `roots.code` `roots.craft` | 壁材3種切替、作品/台帳への反映、オフラインで ROOTS 3章を読み終える |
| Scene / Timelapse | 現行 `worksList.row.<id>`、`workDetail.scene.*`、`workDetail.timelapse.*` を継承 | 視距離変更、シーク、1080p H.264 MP4。キャンセルと一時ファイルの後始末 |

操作別の子 ID を以下で固定する。`<id>` は表示順に依存しない永続 ID、`<key>` は小文字 ASCII の enum case（例 `chrome`）。リスト行は残数・残り時間・選択を accessibilityValue としても公開する。

| 操作 | 追加 AX ID |
|---|---|
| Wall の作画と履歴 | `wall.mode.<key>`、`wall.cap.<key>`、`wall.preset.<key>`、`wall.color.<key>`、`wall.material.<key>`、`wall.undo`、`wall.redo`、`wall.clear`、`wall.save` |
| 層・配置 | `wall.layer.<id>`、`wall.layer.<id>.visible`、`wall.layer.<id>.forward` / `.backward`、`wall.design.scale`、`wall.design.rotation`、`wall.sticker.<pack>.<id>`、`wall.unlock`、`wall.fingerFinish`、`wall.peel`、`wall.cancelPlacement` |
| 練習 | `practice.surface.<key>`、`practice.pointer`（調整可能）、`practice.distance`、他の作画操作は共通 Wall ID |
| Lens の整列と撮影 | `lens.work.<id>`、`lens.remainingTime`、`lens.manualAdjust`、`lens.confirmAlignment`、`lens.photoPreview`、`lens.credit.artist`、`lens.credit.music`、`lens.cancelCapture`、`lens.openArtist` |
| Map の一覧・位置・通知 | `map.list`、`map.list.<source>.<id>`、`map.region`、`map.filter.<key>`、`map.notificationOptIn`、`map.followKey`、`map.unfollowKey` |
| Blackbook の台帳と巻末 | `inventory.sticker.<pack>.<id>`、`inventory.finger.<hexDigest>`、`inventory.move`、`inventory.artistLink`、`inventory.musicBadge`、`roots.contents`、`roots.previous`、`roots.next`、`roots.done` |
| Scene / Studio と音響設定 | `workDetail.mode`、`workDetail.scene.{lighting,material,distance,preview,caption}`、`workDetail.scene.wallColor.<id>`、`workDetail.timelapse.{preview,playPause,scrubber,speed,status,legacyNote,credit,export,cancel}`（中括弧は各選択肢に展開）。`settings.audio`、`settings.haptics` |

チェックは ID と値で行い、日本語・英語の文言や座標タップに依存しない。通常/大きい文字、Reduce Motion、音/振動 OFF の操作代替を持つ。写真共有の作者・曲クレジットは既定 ON、位置と鍵を除く。

## 再現可能な実行と実機との境界

1. Debug の明示的な引数で固定時計・seed・専用ディレクトリ・疑似センサー・外部 open/share の記録 adapter を注入する。通常のユーザーデータへ書き込まない。Release からテストフックを除く。
2. Practice に入りコンクリート→レンガ→シャッター、同じ stroke 入力で描く。別実装のブラシを作らず、Wall と同じ `Engine.tick`、材質・DirtyPatch・感覚イベントを通す。Undo→Redo 後の hash と保存後の再読込を検査。
3. Lens Demo に決定的な旧作/新作・時計・位置・曲・反応を用意し、時刻を進めて部分風化と Buffed、1回の反応で延命、外部参照の宛先、写真のクレジットを検査。テスト中の実外部投稿は行わない。
4. 保存作品を Map と Blackbook で開き、Scene・Timelapse（1920×1080、H.264、30 fps、最大60秒、最後の1.5秒に完成画とクレジット）を確認。旧作品の比率は中央配置し letterbox、描画の歪みは許容しない。デコードした動画の寸法・長さ・最終画も検査する。
5. Blackbook から ROOTS の目次を開き、通信・カメラ・位置情報が使えない状態で「4 Pillars & Street Craft」「Street Code & Legal Walls」「Craft Philosophy」を順に読む。前章に戻り、再度最終章で「読了」を選ぶと Blackbook に戻る。本文と挿絵はバンドルから読み、外部 open とネットワークへの呼出回数はともに0。
6. 遷移後の識別子を待ち、選択状態・画像・値を assert してから xcresult にスクリーンショットを添付。Simulator で確認した AR 入力は fixture に限る。現地の壁・LiDAR・屋外アンカー・実際の音と触覚は実機票に記録する。[受入表](../verification/ACCEPTANCE_MATRIX.md)
