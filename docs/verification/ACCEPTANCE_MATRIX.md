# 検証・受入マトリクス

各行は **W0 で実行できるゲート**、**導入予定 Wave** または **実機待ち** を明記する。結果は対象 commit、コマンド、対象機種/SDK、試行回数とともに PR に残す。CI の成功で実機欄を埋めない。

## 機械で判定する条件

| 境界 | いつ・何を動かすか | 合格条件と証跡 |
|---|---|---|
| A / X1 | W0 `pdd-check.py --config docs/pdd/pdd-kit.json` | exact vstd の manifest/lock 一致、anti-cheat 0件。引数なし相当のこのモードは静的検査 |
| A | W0 同コマンドに `--verify --mutations --seeds 1..20` | kernel 全体のエラー0、verified 数が floor 以上、全変異を指定 witness の証明失敗で検出、rlimit-only 0、20/20 seeds。CI job summary と artifact の receipt |
| A→B | W0 `pdd-s2c-guard.py --config docs/pdd/pdd-kit.json` と `--self-test` | 本番 `end_ms` から kernel への必須呼出、再実装の禁止式0件。呼出削除・結果破棄・引数の置換で失敗し、Rust 側で wrapper と kernel の境界値を直接照合する |
| A/E | W0 `python3 scripts/check-architecture.py` | unsafe 禁止、Cargo の依存元・checksum、各 kernel の変異3種・公開 exec の結線登録、全 Swift ターゲットの既知 domain 宣言・リンク、docs 配下の PDF 混入と vendor 4点の SHA を検査。任意の意味的な複製の発見には別途レビュー |
| B | W0 `cargo test --locked --workspace`、Clippy と iOS 両ターゲット check | 既存描画・旧 codec・再生と新 smoke が成功。ignored の性能プローブは別記 |
| B | W1 Kani bounded harness | 短い任意 byte 列の cursor、clip、premultiplied `r,g,b≤a`。各 harness の最大長・unwind と実結果を記録 |
| B | W1 Proptest | v3/v4 往復、増分/全面の二面一致、undo→redo、台帳の任意操作列。不合格 seed を保存し再実行 |
| B/C | W1 Miri | 対象を OS/FFI を除く純 Rust の reader と patch 組立に限定。選択した tests で未定義動作の診断0。対象と nightly を記録 |
| C/F / X2・X4 | W0 XCFramework → committed Swift の差分 → Xcode device/sim build | 両 arm64 slice、公開 ABI と生成コードの整合、アプリのコンパイル・リンク |
| C/D/E | W2–3 `Graffix-ARTests` 新設 | 偽 clock・store・音出力で権限取消、セッション破棄、台帳再試行、同一 frame、停止を assert |
| E/F | W0 `Graffix-ARUITests`（iOS 27 Simulator） | シード v2/v3 の一覧と詳細、scene・シーク・速度の4ケース。CI は xcresult と画像添付を保存 |
| E/F / X3 | W2–3 同 suite を拡張 | Practice 3材、Finger Write 移動、Sticker 消費・取消、Lens Demo の風化・反応・曲・撮影、Map、Blackbook 1080p、ROOTS 3章のオフライン閲覧・外部起動0回。各状態の値を検査し、固定入力のスクリーンショットを xcresult に添付して視認 |

新規領域の受入ではテスト名と witness、画像の作品 ID・時刻・seed を対応づける。スクリーンショットだけの成功や、限定された Miri 実行から全入力の安全性を主張しない。

## 実機で人が記録する条件

すべて **実機待ち**。受入者は LiDAR 搭載 iPhone の機種・iOS build・アプリ SHA・場所の条件・合否と観察メモを記録する。位置・人の顔を公開ログに残さず、位置許可や共有は利用者の意図に従う。

| 対象 | 操作・比較 | 合格観察 |
|---|---|---|
| ARKit 垂直面・壁ロック | 明るい壁・模様の少ない壁で面を選び側方へ移動。一度遮蔽し復帰 | 誤った面に自動で描き足さず、再調整できる。UV 上下左右と垂れが正しい |
| LiDAR sceneDepth | 対象面との距離を変え、深度あり・欠測・遮蔽で表示を比較 | 欠測を明示、過去値で噴射を続けない。cm 誤差は距離ごとに実測値として記載 |
| 屋外 ARGeoTracking | 現地で availability と tracking 状態を記録。対応・非対応で同じ作品を再訪 | B 昇降格・A 手動補正が成立。ずれと再取得時間を測って記録 |
| 光沢・GPU | Matte/Chrome を斜めから表示、乾燥・太い塗り・undo で矩形境界を観察 | 色の二重合成・パッチ外消失・不自然な継ぎ目なし。機種別の転送量/フレーム時間を記録 |
| Core Haptics / CoreMotion | 缶振り、キャップ、押下・離す、タブ切替、着信相当の割込み | rattle/hiss の開始終了と手応えの対応。切替後に鳴動が残らない |
| 物理スピーカー | 複数音量で振りと噴射の重奏、消音、ヘッドホン抜き差し | 不快なクリックや音割れの有無を記録。無音時も HUD で操作完了 |
| 利用者操作 | 屋外徒歩導線、通知拒否、VoiceOver、大きい文字、共有キャンセル | 街に注意を戻せる、個人情報を意図せず共有しない、代替操作が可能 |

未実施、権限不足、非対応地域はその状態のまま記す。不合格は層の担当に戻し、同じ条件で再観察する。
