# Graffix AR 受入マトリクス

提出物の各結果に commit SHA、入力、期待値、実測値、再試行数を付ける。iOS 27 Simulator では作品スタジオ4件、Street・Spray 4件、作品の削除と最大文字サイズを含むタブ横断4件の UI テストを実行する。

## 機械で合否を決める

| 対象・状態 | 入力と観測 | 合格条件・証跡 |
|---|---|---|
| Verus・変異　稼働 | pinned Verus/vstd、静的 anti-cheat、`--self-test` と `--verify --mutations --seeds 1..20` | 時刻加算と5モジュールの検証件数が floor 以上、error 0、各変異が指定 witness で落ち、rlimit-only 0、全 seed 緑。receipt 添付 |
| S2C=0　稼働 | `pdd-s2c-guard.py`、同 self-test、production wrapper と kernel の境界差分 | 時刻加算と SPEC-01〜05 の20入口すべてで引数・呼出・戻り値の違反0、pending 0件 |
| Architecture & SSOT Guard　稼働 | `scripts/check-architecture.py` と `--self-test`、閉じた vendor 4 SHA、Cargo.lock、Cargo source/patch 禁止、各 module の3種変異・公開関数、Swift 所有境界、資料名・PDF | 本番呼出や普通の Swift の値束縛は通過。独自計算宣言・禁止名称・大小混在の PDF・Keynote・PowerPoint を含む作業コピーは失敗 |
| Rust　稼働 | locked workspace test、Clippy 全 target/feature、aarch64 iOS/device と sim check | 現行描画・保存・再生・地図・wrapper の回帰成功。ignored の性能プローブは件数を別記 |
| XCFramework・Xcode　稼働 | 両 slice 生成、生成 Swift 差分検査、device と Simulator 汎用ビルド | コンパイル・リンク成功、生成物がバイト一致 |
| Graffix-ARUITests　稼働 | iOS 27 Simulator。固定作品の一覧、Scene の照明/材質/距離、時刻付きの再生・シーク・速度、時刻のない作品の再生 | Feed の Profile から作品スタジオを開く4件を含む。Street の44 pt枠端、UV 発光色、再生時刻、反応、獲得・再装備、Reel 共有後の取消と Spray の Undo/Redo 画素・層順・保存を検査し、xcresult に画像を保存。iPhone SE の CI でも Street の獲得、Spray の描画・保存、最大文字サイズの Map・Feed の操作を実行 |
| Kani　ローカル稼働 | GFXC の cursor/length、矩形 clip、色の premultiply に小さな有界 harness | 上限・unwind・探索条件とともに panic/overflow/越境0を報告 |
| Proptest　稼働 | ランダムな GFXC 往復・破損、二面の差分対全面、undo/redo、照度単調性、二重請求、許可 key | 固定 golden も併用。失敗 seed を保存し縮小した反例を再現 |
| Miri　ローカル稼働 | 純 Rust の reader と raster/patch 組立の選択テスト | 対象と toolchain を記録し未定義動作診断0。GPU/FFI は別ゲート |
| Graffix-ARTests　稼働 | 偽 clock/store/音・触覚 adapter、二面の長さ、世代の欠落、権限取消、共有の取消、同時 claim | 同じ frame の音/触覚、停止後の出力0、古い非同期結果の無効化、再起動後に receipt は1件 |
| Day/Night の表示・乾燥　稼働 | Simulator の Street 昼夜画像、作品スタジオの UV 画素、Metal の素材と照明、Rust の全壁・複数湿潤タイル | 昼の UV は下地と一致し、夜は背景が暗く発光画素が増える。乾燥差分は最終の湿り0まで届き、乾ききると止まる |
| 仮想壁の速描き・CPU 夜景　稼働 | Rust は5キャップ、Metal は NY Fat・Skinny・Calligraphy・Needle。幅402 ptで250・700・1500 pt/s。CPU は3 m・6 m・作品にフィットで昼夕夜を比較 | 空間副サンプルの間隔下限は3.5 mm。200 mm・白 Matte・コンクリートとレンガの Metal 画像で、中心線270画素の最小 RGB 差と中央値をキャップ・速度別の実測下限と照合。夜の裸壁は夕方より暗く、夜の発光塗膜と周囲の光を検出。昼の UV は下地一致 |
| 全4体験 E2E　稼働 | Map の4都市→同じ WorkId の Street→現地 claim→Locker→報酬で描画。Feed の反応・フォロー→Profile→Berlin の昼夜→タイムラプス MP4 の共有先受領 | 原寸 PNG 9枚。Berlin の夜に背景輝度が下がり、紫の発光画素が増える。動画の寸法・fps・長さ・完成画は単体試験で照合 |
| 同梱カタログと保存作品　稼働 | 4都市のオフライン閲覧、原稿の取込・公開、公開中の作品の削除、再起動 | 原稿と取込コピー、公開登録、反応を削除。Feed・Profile・My Pieces の地点から消え、同梱作品と他の原稿は残る |
| 最大 Dynamic Type　稼働 | AccessibilityXXXL で Map の5フィルタ・4都市・地点シートと Feed の WALL DROP・更新・作品・プロフィールを操作 | スクロール後の各操作が画面幅内に収まり、幅・高さとも44 pt以上でタップ可能 |

### ローカルでの Kani と Miri

リポジトリのルートから実行する。Kani 0.68.0（CBMC 6.11.0）はライブラリの `codec_bounds`、`clipped_rect_stays_in_bounds`、`premultiplied_channels_are_bounded` の3 harness を検査する。

```bash
cargo kani --manifest-path core/Cargo.toml --lib --workspace --default-unwind 5
```

Miri 0.1.0 の確認環境は `rustc 1.102.0-nightly (20fe935d5 2026-11-23)`。rustup の配布日は2026-11-24。最初のフィルタは独立 wire fixture、無効フィールド、非有限値を含む3テスト。続く2テストは湿潤タイルの差分停止と薄膜の蓄積を検査する。

```bash
rustup toolchain install nightly-2026-11-24 --profile minimal --component miri
cargo +nightly-2026-11-24 miri --version
cargo +nightly-2026-11-24 miri test --manifest-path core/Cargo.toml --locked -p graffix-core --lib serialize::tests::
cargo +nightly-2026-11-24 miri test --manifest-path core/Cargo.toml --locked -p graffix-core --lib live::tests::two_wet_tiles_publish_final_zero_and_quiesce -- --exact
cargo +nightly-2026-11-24 miri test --manifest-path core/Cargo.toml --locked -p graffix-core --lib raster::thin_film_coverage_is_applied_after_accumulation -- --exact
```

## 未導入の機械ゲート

| 対象 | 追加で確認する範囲 |
|---|---|
| Wall Renderer の基準画像と実転送量 | 同一ストローク・視点・時刻で3素材×3照明の基準画像を固定比較する。端末側の湿潤タイル転送を計測し、10 Hz・4 MiB/回以下、全乾燥後0 Bを照合する |
| 将来のカタログ配信 | 権利確認済みの作者・作品・開催窓の受信と更新、圏外への切替、配信失敗時の復旧と原本保持を検査する |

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
