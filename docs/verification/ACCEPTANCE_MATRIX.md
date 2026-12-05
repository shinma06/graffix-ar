# Graffix AR 受入マトリクス

提出物の各結果に commit SHA、入力、期待値、実測値、再試行数を付ける。iOS 27.0 の iPhone 17 Pro と iPhone SE（第3世代）の全件受入は各84件。単体72件（引数展開後78ケース）と UI 12件を実行する。UI の内訳は作品スタジオ4件、Street・Spray 4件、作品の削除と最大文字サイズを含むタブ横断4件。

## 機械で合否を決める

| 対象・状態 | 入力と観測 | 合格条件・証跡 |
|---|---|---|
| Verus・変異　稼働 | pinned Verus/vstd、静的 anti-cheat、`--self-test` と `--verify --mutations --seeds 1..20` | 91 verified、error 0、20/20 seed、38/38変異が指定 witness で失敗し、rlimit-only 0、静的迂回0。receipt 添付 |
| S2C=0　稼働 | `pdd-s2c-guard.py`、同 self-test、production wrapper と kernel の境界差分 | 時刻加算と SPEC-01〜05 の20入口すべてで引数・呼出・戻り値の違反0、pending 0件 |
| Architecture & SSOT Guard　稼働 | `scripts/check-architecture.py` と `--self-test`、vendor 4 SHA、Cargo.lock、Cargo source/patch、各 module の3種変異・公開関数、Swift の所有境界、資料名・PDF | 自己テスト243件、違反0。Graffix Core の通常依存を4クレートに固定し、本番 Rust の `std::net`、指定の Swift 通信・追跡 API、テーマ外の数値色・`Color.` / `UIColor.` / `CGColor` / `#colorLiteral` などの明示形の固定色名・生 RGB、Release に届くシミュレーション入力を検出。ローカルファイルの読込は通過。Privacy Manifest の追跡フラグは Boolean の false、外部クレート名・版は notices と全件一致 |
| Rust　稼働 | locked workspace test、Clippy 全 target/feature、aarch64 iOS/device と sim check | 現行描画・保存・再生・地図・wrapper の回帰成功。ignored の性能プローブは件数を別記 |
| XCFramework・Xcode　稼働 | 両 slice 生成、生成 Swift 差分検査、device の Debug・Release と Simulator の Debug 汎用ビルド | コンパイル・リンク成功、生成物がバイト一致 |
| Release 配布物　CI 稼働 | `scripts/check-release-bundle.py` と `--self-test`（自己テスト53件）、実機用 Release のアプリ実行ファイル、バンドル内の Info.plist と PrivacyInfo.xcprivacy | 実行ファイルで ActivitySheet・StreetAppStore の両方を検出、Debug 専用14文字列は実行ファイル（ASCII・UTF-16）・他ファイルとも一致0件。ただし Swift は UTF-8 15 バイト以下の文字列リテラルを即値へ畳むため 15 バイト以下のリテラル単体はバイナリ文字列検査の対象外であり、一次防御はソース側の `#if DEBUG` AST 隔離（`scripts/check-architecture.py`）。Bundle ID は `app.graffix.ar`、同梱の `NSPrivacyTracking` は Boolean の false かつ `NSPrivacyTrackingDomains` は空、バンドルの名前と内容に旧名0件 |
| Graffix-ARUITests　稼働 | iOS 27.0 の両機種で全12件。固定作品の一覧、Scene の照明/材質/距離、時刻付きの再生・シーク・速度、時刻のない作品の再生 | Feed の Profile から作品スタジオを開く4件を含む。Street の44 pt枠端、UV 発光色、再生時刻、反応、獲得・再装備、Reel 共有後の取消と Spray の Undo/Redo 画素・層順・保存、最大文字サイズでの Map・Feed の操作を検査し、xcresult に画像を保存 |
| Kani　CI 稼働 | 20ハーネス。噴射の分割・質量・ミスト、矩形・タイル容量・巡回、再生、色・UV、GFXC の長さ・読取・CRC、削除・時刻・地図（`scripts/check-kani-summary.py --self-test` 40件を含む） | 既定 unwind 5。ハーネスの入力範囲で panic、overflow、越境、unwind 違反0。必須20本の名前を照合し、終了集計1つ、実行した異なる名前の数＝成功件数＝総数、失敗0を要求 |
| Stateright　CI 稼働 | `state_machine` の2モデルを BFS で全探索。各取引は本番の StreetRepository と永続スナップショットを使用 | 4箇所のクラッシュ・復旧と再削除が整合した終了状態に到達し、ショーケースを保持。2種類の DROP を反復獲得し、時刻巻戻しや満杯の装填失敗を挟んでも獲得・装備が整合。反例0 |
| Proptest　稼働 | ランダムな GFXC 往復・破損、二面の差分対全面、undo/redo、照度単調性、二重請求、許可 key | 固定 golden も併用。失敗 seed を保存し縮小した反例を再現 |
| Miri　CI 稼働 | `graffix-verified` 27件と Graffix Core 39件。CRC・旧形式の読み取り、差分タイルの乾燥、噴射、収集と削除、Scene の不透明画素を含む | 固定 nightly・seed で選定件数が通り、未定義動作診断0。GPU・端末 I/O は Xcode と実機で確認 |
| Graffix-ARTests　稼働 | 偽 clock/store/音・触覚 adapter、二面の長さ、世代の欠落、権限取消、共有の取消、同時 claim | 同じ frame の音/触覚、停止後の出力0、古い非同期結果の無効化、再起動後に receipt は1件 |
| Day/Night の表示・乾燥　稼働 | Simulator の Street 昼夜画像、作品スタジオの UV 画素、Metal の素材と照明、Rust の全壁・複数湿潤タイル | 昼の UV は下地と一致し、夜は背景が暗く発光画素が増える。乾燥差分は最終の湿り0まで届き、乾ききると止まる |
| Wall Renderer の9構成　稼働 | ヘッドレス Metal で同じ塗膜・視点・時刻を固定し、コンクリート・レンガ・シャッターを Day / Dusk / Night で描画 | 64×64画素の各基準画像に対し RGB8 平均誤差1以下、4階調超は16画素以下。各素材の裸壁輝度は Night < Dusk < Day。昼の UV は裸壁と一致し、夜の UV・Neon は塗膜と隣接裸壁で発光。全9構成で Chrome、濡れた塗膜、乾いた塗膜の輝度差を確認 |
| 湿潤タイル転送量　稼働 | `DirtySurfaceTextureStore` が Metal の両面に転送した矩形と初期化をバイト単位で計測し、初期同期直後と乾燥完了後に GPU テクスチャを読み戻す | 局所噴射60フレームの最大は68,720 B（全面の3.28%、試験上限は1/8）。湿潤224タイルの初期同期直後に GPU 読み戻しで湿り画素 > 0 を確認。乾燥時は100 ms以上の間隔、各回128対・4 MiB以下、実測最大3,935,360 B。完全乾燥後は0 B、全タイルの湿り画素も0 |
| 噴射の取消・遅延と削除再開　稼働 | `releaseVirtualAim` ヘルパー単体（取消後600フレーム）、`SprayStudio.requestClearConfirmation` のクリア確認時噴射停止、200 ms停止中の迂回入力と48 / 50 / 51 ms遅延フレーム境界・`stop()` での `lastFrame` 初期化、静止149 / 150 ms、削除中断4箇所・公開/未公開原稿の書込失敗・破損マーカー | 取消後の噴射標本0、クリア確認開始時の即時噴射停止、迂回路の塗料点は通常配送と一致、48 / 50 ms で静止噴射・51 ms で1フレーム見送り。再起動で本人の作品と壁合わせ設定の削除が完了し、書込失敗時は公開・未公開ともマーカーを保持し別作品・同梱作品を保持。システムジェスチャー・通知・着信など実 UIKit 割り込みのジェスチャー配線は実機確認項目 |
| 仮想壁の速描き・CPU 夜景　稼働 | Rust は5キャップ、Metal は NY Fat・Skinny・Calligraphy・Needle。幅402 ptで250・700・1500 pt/s。CPU は3 m・6 m・作品にフィットで昼夕夜を比較 | 空間副サンプルの間隔下限は3.5 mm。200 mm・白 Matte・コンクリートとレンガの Metal 画像で、中心線270画素の最小 RGB 差と中央値をキャップ・速度別の実測下限と照合。夜の裸壁は夕方より暗く、夜の発光塗膜と周囲の光を検出。昼の UV は下地一致 |
| 全4体験 E2E　稼働 | Map の4都市→同じ WorkId の Street→現地 claim→Locker→報酬で描画。Feed の反応・フォロー→Profile→Berlin の昼夜→タイムラプス MP4 の共有先受領 | 原寸 PNG 9枚。Berlin の夜に背景輝度が下がり、紫の発光画素が増える。動画の寸法・fps・長さ・完成画は単体試験で照合 |
| 同梱カタログと保存作品　稼働 | 4都市のオフライン閲覧、原稿の取込・公開、公開中の作品の削除、再起動 | 原稿と取込コピー、公開登録、反応を削除。Feed・Profile・My Pieces の地点から消え、同梱作品と他の原稿は残る |
| 最大 Dynamic Type　稼働 | AccessibilityXXXL で Map の5フィルタ・4都市・地点シートと Feed の WALL DROP・更新・作品・プロフィールを操作 | スクロール後の各操作が画面幅内に収まり、幅・高さとも44 pt以上でタップ可能 |

### Kani、Miri、Stateright の再現範囲

PR、develop / main への push、手動実行で同じジョブを起動する。検証器の準備と Simulator 各機種で84件を再現する手順を公開している。[専用ワークフロー](../../.github/workflows/pdd-kani-miri.yml)・[README の品質検証ゲート](../../README.md#品質検証ゲート)

- **Kani 0.68.0 / CBMC 6.11.0** は本番で呼ぶ計算を検査する。塗料は1 tick 100 ms と前回の繰越15 ms、最大64分割について、整数の商と余り・各ステップの保存則を確認する。再生は順序付き3イベント、進捗率は0〜255 ms の隣接時刻・ゼロ尺を対象とする。色変換の最終 RGB8 と alpha を検査し、超越関数の精度は実画素試験で確認する。
- **Stateright** はファイル操作・再起動・Locker の非同期手順をモデル化し、本番の Rust 取引と31層・32層からの装填結果を使う。削除モデルは414状態で、各クラッシュ点を1回ずつ許し、復旧中の再クラッシュも探索する。収集・装備モデルは6,544状態を持ち、未所有報酬の装備を `NotEntitled` で拒否し、既存装備を含む永続データを保持する。時計は2会期の開始・終了とその直前を区別する。実ファイルの耐久性と Swift 側の手順は iOS 単体試験と照合する。Stateright は `[dev-dependencies]` にのみ置く。
- **Miri** は nightly-2026-11-24 を使用する。対象はカーネル全件、`boundary_tests`、`canvas`、`serialize`、`import`、`work`、`raster`、`live`、`spray`、`repository`、`scene` の選定ケース。seed を0に固定し、Scene の画素比較には `-Zmiri-no-extra-rounding-error` を使う。2クレートを並行実行し、全体を15分で打ち切る。乱数の分布試験は4,000 seed × 200回 × 8語と、従来の各スロットの期待度数を維持する。[選定テストと実行設定](../../scripts/check-miri.sh)

```bash
cargo test --manifest-path core/Cargo.toml --locked --test state_machine -- --nocapture
python3 scripts/check-kani-summary.py --self-test
cargo kani --manifest-path core/Cargo.toml --lib --workspace --default-unwind 5 --output-format terse | python3 scripts/check-kani-summary.py
python3 scripts/ci-timeout.py 900 bash scripts/check-miri.sh
# カーネル27件を既定の MIR でまとめて実行する場合
cargo +nightly-2026-11-24 miri test --manifest-path core/Cargo.toml --locked -p graffix-verified --lib
```

## 未導入の機械ゲート

| 対象 | 追加で確認する範囲 |
|---|---|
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
| 街での利用 | 明暗の切替、徒歩案内、VoiceOver・大きい文字、噴射中のシステムジェスチャー・通知・着信割り込み、周囲の人物を含む共有の中止 | 必要な操作を文字か読み上げで選べ、実 UIKit の割り込みで噴射が止まり、キャンセルと権限取消が反映される |

独立 reviewer は同じ head の `Verus PDD and architecture`、`Rust core (Linux)`、`iOS app (Xcode)`、`Kani, Miri & Stateright` を照合する。予定・実機待ちを機械ゲートの合格数に含めない。
