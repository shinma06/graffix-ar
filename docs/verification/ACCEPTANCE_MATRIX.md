# Graffix AR 受入マトリクス

提出物の各結果に commit SHA、入力、期待値、実測値、再試行数を付ける。下表の「稼働」は既存のゲート、「予定」は導入を担う Wave を表す。作品詳細の既存4件に加え、Street と Spray は iOS 27 Simulator 上で画素と操作結果を検査する。

## 機械で合否を決める

| 対象・状態 | 入力と観測 | 合格条件・証跡 |
|---|---|---|
| Verus・変異　稼働 | pinned Verus/vstd、静的 anti-cheat、`--self-test` と `--verify --mutations --seeds 1..20` | 時刻加算と5モジュールの検証件数が floor 以上、error 0、各変異が指定 witness で落ち、rlimit-only 0、全 seed 緑。receipt 添付 |
| S2C=0　稼働 | `pdd-s2c-guard.py`、同 self-test、production wrapper と kernel の境界差分 | 時刻加算と SPEC-01〜05 の20入口すべてで引数・呼出・戻り値の違反0、pending 0件 |
| Architecture & SSOT Guard　稼働 | `scripts/check-architecture.py` と `--self-test`、閉じた vendor 4 SHA、Cargo.lock、Cargo source/patch 禁止、各 module の3種変異・公開関数、Swift 所有境界、資料名・PDF | 本番呼出や普通の Swift の値束縛は通過。独自計算宣言・禁止名称・大小混在の PDF・Keynote・PowerPoint を含む作業コピーは失敗 |
| Rust　稼働 | locked workspace test、Clippy 全 target/feature、aarch64 iOS/device と sim check | 現行描画・保存・再生・地図・wrapper の回帰成功。ignored の性能プローブは件数を別記 |
| XCFramework・Xcode　稼働 | 両 slice 生成、生成 Swift 差分検査、device と Simulator 汎用ビルド | コンパイル・リンク成功、生成物がバイト一致 |
| Graffix-ARUITests　稼働 | iOS 27 Simulator。固定作品の一覧、Scene の照明/材質/距離、時刻付きの再生・シーク・速度、時刻のない作品の再生 | 作品詳細4件をすべて保持。Street の44 pt枠端、UV 発光色、再生時刻、反応、獲得・再装備、Reel 共有後の取消と Spray の Undo/Redo 画素・層順・保存を検査し、xcresult に画像を保存 |
| Kani　ローカル稼働 | GFXC の cursor/length、矩形 clip、色の premultiply に小さな有界 harness | 上限・unwind・探索条件とともに panic/overflow/越境0を報告 |
| Proptest　稼働 | ランダムな GFXC 往復・破損、二面の差分対全面、undo/redo、照度単調性、二重請求、許可 key | 固定 golden も併用。失敗 seed を保存し縮小した反例を再現 |
| Miri　ローカル稼働 | 純 Rust の reader と raster/patch 組立の選択テスト | 対象と toolchain を記録し未定義動作診断0。GPU/FFI は別ゲート |
| Graffix-ARTests　W2–3 予定 | 偽 clock/store/音・触覚 adapter、二面の長さ、世代の欠落、権限取消、共有の取消、同時 claim | 同じ frame の音/触覚、停止後の出力0、古い非同期結果の無効化、再起動後に receipt は1件 |
| Day/Night の Simulator 画像　W2 予定 | 同一の stroke・時刻・視点で Virtual Street Wall の3素材×3照明。下地→Matte→UV を重ねて乾燥・undo→redo | 各状態の AX 値・二面の bytes・基準画像を検査して xcresult に添付。Day の UV は下地一致、Dusk は中間、Night は全発光。乾燥 tick で色面不変・R 低下・世代更新。湿潤タイルのみ最大10 Hz・4 MiB/回、全乾燥後0 B |
| 仮想壁の速描き・CPU 夜景　稼働 | Rust は5キャップ、Metal は NY Fat・Skinny・Needle。幅402 ptで250・700・1500 pt/s。CPU は3 m・6 m・作品にフィットで昼夕夜を比較 | 打点間隔は短半径の半分以下、Metal は中心線の各270画素が下地から変化。夜の裸壁は夕方より暗く、夜の発光塗膜と周囲の光を検出。昼の UV は下地一致 |
| 全4体験 E2E　W2–3 予定 | カメラ拒否→仮想壁→保存・再生。Map→Street→現地 claim→Locker→装備。Feed→Profile→Scene→Timelapse。人物 fixture で AR Reel→取消/共有 | 保存スナップショット、同一 WorkId、重複0、許可先1件、クレジットとマスクの画像。動画をデコードして SPEC-06 の寸法・fps・長さ・完成画を照合 |
| カタログ・配信　W3–4 予定 | 全4都市の権利記録・報酬・作者リンク、端末オフライン、公開取消・取込失敗 | 権利未確認の素材は同梱しない。全都市を閲覧でき、私的な位置を送らず原本を保持 |

## 実機で記録する

すべて実機待ち。許可された壁で、端末・OS build・アプリ SHA・素材・照明条件・合否を記録する。観察用映像から無関係な顔・位置を除く。

| 実機対象 | 操作 | 合格観察 |
|---|---|---|
| ARKit 垂直面 | 壁を選んで側方移動し、一度追跡を失って戻す | 塗膜が凹凸に沿い、別面に描き足さない。再調整で同じ作品を再発見 |
| LiDAR sceneDepth と人物遮蔽 | 実測距離を変え、手前・奥を人が横切るシーンを Photo と Reel でも確認 | 前の人は壁画を隠し、奥の人は隠さない。深度欠測で勝手に噴射しない。距離誤差を記録 |
| 屋外 ARGeoTracking | 対応地域で再訪し、非対応・圏外・権限拒否も試す | A/B の切替、手動の補正、観測したずれ・再取得時間を記録 |
| Wall Renderer | 朝夕のコンクリート・煉瓦・シャッターで艶と陰影を斜めから観察 | 濡れ→乾き、粒子・反射・UV の読みやすさ、発光境界と人物の輪郭に浮き・継ぎ目がない |
| Core Haptics と物理スピーカー | 振り、圧、キャップ、距離を変え、離す・割込・ミュート・出力切替 | 打音と hiss を区別できる。同一 frame を基準に実遅延とフレーム周期を測り1フレーム以内。停止後の鳴動・音割れなし |
| 実缶への技能移行 | 許諾壁で経験者の監督下、練習前後で同じ距離の線・フレア・静止点を実缶で描く | 距離に伴う幅、傾きの上下差、速度による薄まり、余剰による垂れを別々に記録。事前に比較条件を固定し、結果を校正に戻す |
| 街での利用 | 明暗の切替、徒歩案内、VoiceOver・大きい文字、周囲の人物を含む共有の中止 | 必要な操作を文字か読み上げで選べ、キャンセルと権限取消が反映される |

独立 reviewer は同じ head の `Verus PDD and architecture`、`Rust core (Linux)`、`iOS app (Xcode)` を照合する。予定・実機待ちを機械ゲートの合格数に含めない。
