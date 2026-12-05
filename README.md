# Graffix AR

Graffix AR は iPhone で街の壁に描き、世界の作家と音楽に出会う AR アプリです。朝はコンクリートの粒子にクロームの線が馴染み、夜は同じ壁で UV の署名が光ります。缶を傾ける手つきから、現地で限定の道具を獲得し映像を持ち帰るまでを設計しています。[プロダクト設計](docs/product/PRODUCT_DESIGN.md)

| 体験 | できるようにすること |
|---|---|
| Street | カメラから壁を発見し、Live Wall Replay、WALL DROP の現地獲得、AR Photo / Reel の共有へ |
| Spray | 実壁・仮想壁で距離、圧、傾き、振り、キャップを使い分ける |
| Map | 公認壁、夜光作品、コラボの開催地点と報酬から歩く先を選ぶ |
| Feed & Profile | 作者・曲・作品を辿り、シーンを試し、動画を書き出し、集めた道具を選ぶ |

Street で壁の作品と DROP を見つけ、Spray で描いて保存できます。Map は4都市の壁を案内します。Feed & Profile では作者をフォローし、Locker の報酬を装備し、作品スタジオで照明と1080p動画を確認できます。4体験と GFXC の実装契約、各 Wave の担当と受入条件は[仕様索引](docs/specs/README.md)と[受入表](docs/verification/ACCEPTANCE_MATRIX.md)にあります。

## 対応端末・OS

| 環境 | 使える機能 |
|---|---|
| iPhone | **iOS 27.0 以上**（`IPHONEOS_DEPLOYMENT_TARGET = 27.0`）。実壁には ARKit のワールドトラッキングと垂直面検出が必要。例は iPhone 15 Pro、16 Pro、17 Pro。壁を選んでロックすると描画できる |
| LiDAR 搭載 iPhone / iPad Pro | 対応するフレームでは LiDAR のシーン深度を使い、壁までの距離と塗膜の奥行きを合わせる。People Occlusion は人物の位置に応じて手前の壁画を隠す |
| LiDAR 非搭載 | 垂直面の追跡と仮想壁で描ける。人物遮蔽は端末の ARKit 能力に応じ、深度付き・シルエット・利用不可の順に選ぶ |
| iPad | iPadOS 27.0 以上。横向きを含むレイアウトに対応。実壁の機能は搭載センサーに従う |
| iOS 27.0 Simulator | カメラの代わりに仮想壁を使う。Day / Dusk / Night とコンクリート・レンガ・シャッターを切り替え、Street、Spray、Map、Feed & Profile の全4体験を確認できる |

人物遮蔽と LiDAR の組み合わせは起動時に ARKit に問い合わせます。人物が壁の前後を通った際の見え方や実際の距離誤差は実機で確認します。[Apple の人物遮蔽の仕様](https://developer.apple.com/documentation/arkit/occluding-virtual-content-with-people)・[実機の受入表](docs/verification/ACCEPTANCE_MATRIX.md)

実壁の撮影には**カメラ**、写真の保存には**写真ライブラリへの追加**、付近の壁や現地での DROP 獲得には**位置情報（使用中）**を許可します。バックグラウンドでの近接通知を購読したときに**常に許可**を求めます。作品・反応・収集記録は端末に保存し、アプリからサーバーへの直接通信やトラッキングは行いません。地図の取得は MapKit、徒歩案内は Apple マップ、作者・音楽の検証済みリンクは OS の外部起動を使います。[権限の宣言](Graffix-AR/Info.plist)・[公開先と保存の契約](docs/architecture/ADR/ADR-006-sns-local-first-repository-and-verified-links.md)

## ローカルと実機でビルドする

Apple Silicon の Mac、Xcode 27 以上（iOS 27 SDK）、Rust stable を用意し、リポジトリのルートで作業します。Simulator 用の XCFramework は arm64 です。

### 1. Graffix Core と Swift バインディングを生成する

```sh
rustup toolchain install stable
rustup target add --toolchain stable aarch64-apple-ios aarch64-apple-ios-sim
./scripts/build-xcframework.sh
git diff --exit-code -- Graffix-AR/Generated/graffix_core.swift
```

`core/build/GraffixCore.xcframework` に実機・Simulator 用の2スライスが生成されます。最後のコマンドが出力なしで成功すれば、UniFFI が生成した Swift はリポジトリと一致しています。

### 2-A. Xcode から実機で起動する

1. iPhone を Mac に接続し、信頼・ペアリングを済ませます。Xcode の Settings → Apple Accounts に Apple Account を追加します。
2. iPhone の「設定 → プライバシーとセキュリティ → デベロッパモード」をオンにし、再起動後に有効化を確定します。
3. `open Graffix-AR.xcodeproj` を実行し、アプリターゲットの Signing & Capabilities で Automatically manage signing と自分の Team を選びます。`app.graffix.ar` の登録が競合する場合、ローカルテスト用にその Team 固有の Bundle Identifier を設定します。
4. スキーム `Graffix-AR` と接続した iPhone を選び、**⌘R** で起動します。無料の Personal Team で開発元の信頼を求められた場合は、「設定 → 一般 → VPNとデバイス管理」で自分の開発元を信頼します。GUI で変更した署名情報はローカルに留めます。

実機が一覧に現れたら Developer Mode を設定できます。[Apple の実機実行手順](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices)・[Developer Mode](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device)

### 2-B. CLI から署名・インストールする

次の署名設定はこのビルドだけに適用され、`project.pbxproj` を編集せずに実行できます。

```sh
xcrun devicectl list devices
xcodebuild -project Graffix-AR.xcodeproj -scheme Graffix-AR -showdestinations
```

一覧で同じ iPhone を照合し、以下の3変数に自分の値を設定します。Xcode の destination には実機の UDID を使います。`devicectl list devices` の Identifier が CoreDevice の UUID の場合、`xcrun devicectl device info details --device <Identifier>` の hardwareProperties.udid を参照できます。

```sh
DEVICE_UDID='実機のUDID'
TEAM_ID='自分のTeam ID'
APP_ID='自分のTeamで一意なBundle ID'
DEVICE_BUILD="$PWD/build/DerivedData-device"
xcodebuild build -project Graffix-AR.xcodeproj -scheme Graffix-AR \
  -configuration Debug -destination "platform=iOS,id=$DEVICE_UDID" \
  -derivedDataPath "$DEVICE_BUILD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
  CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM="$TEAM_ID" PRODUCT_BUNDLE_IDENTIFIER="$APP_ID"
xcrun devicectl device install app --device "$DEVICE_UDID" \
  "$DEVICE_BUILD/Build/Products/Debug-iphoneos/Graffix-AR.app"
xcrun devicectl device process launch --device "$DEVICE_UDID" "$APP_ID"
```

| 詰まった箇所 | 確認・対処 |
|---|---|
| UniFFI の型・シンボルが見つからない | 使用中の checkout で手順1を再実行し、生成 Swift の差分と Xcode が参照する XCFramework のパスを確認する |
| Bundle ID を登録できない | アプリターゲットの Team と署名用アカウントを照合し、手順2-Bの `APP_ID` を Team 固有の値にする |
| Simulator の destination が見つからない | Xcode の Components で iOS 27.0 ランタイムを追加し、`xcrun simctl list runtimes` で確認する。下記のコマンドは OS バージョンを固定する |

## 品質検証ゲート

リポジトリのルートで実行します。形式検証は離散ルール、状態モデル、指定した Rust の実行経路を対象とします。実機でのセンサー・音・触覚の観察項目は[受入表](docs/verification/ACCEPTANCE_MATRIX.md)にあります。

```sh
python3 scripts/pdd/pdd-check.py --self-test
python3 scripts/pdd/pdd-check.py --config docs/pdd/pdd-kit.json --verify --mutations --seeds 1..20 --jobs 4
python3 scripts/pdd/pdd-s2c-guard.py --config docs/pdd/pdd-kit.json
python3 scripts/check-architecture.py --self-test
python3 scripts/check-architecture.py
python3 scripts/check-kani-summary.py --self-test
python3 scripts/check-release-bundle.py --self-test
cargo test --manifest-path core/Cargo.toml --locked --workspace
cargo clippy --manifest-path core/Cargo.toml --locked --workspace --all-targets --all-features -- -D warnings
cargo check --manifest-path core/Cargo.toml --locked -p graffix-core --lib --target aarch64-apple-ios
cargo check --manifest-path core/Cargo.toml --locked -p graffix-core --lib --target aarch64-apple-ios-sim
```

workspace テストには Proptest の生成入力と Stateright の2モデルが含まれます。以下で状態探索、Kani、Miri を個別に再現できます。

```sh
cargo test --manifest-path core/Cargo.toml --locked --test state_machine -- --nocapture
cargo install --locked --version 0.68.0 kani-verifier
cargo kani setup
cargo kani --manifest-path core/Cargo.toml --lib --workspace --default-unwind 5 --output-format terse | python3 scripts/check-kani-summary.py
rustup toolchain install nightly-2026-11-24 --profile minimal --component miri,rust-src
python3 scripts/ci-timeout.py 900 bash scripts/check-miri.sh
```

**Simulator の全件実行**では iPhone 17 Pro と iPhone SE（第3世代）の各機種で単体72件（引数展開後78ケース）と UI 12件、計84件を実行します。Xcode CI も両機種で全件を実行し、署名なしの実機用 Release 配布物を `scripts/check-release-bundle.py` で検査します。単体テストは Wall Renderer の3素材×3照明の基準画像、湿潤タイルの転送上限と乾燥後の転送停止を含みます。手順1の後、以下を Bash で実行してください。[Xcode CI](.github/workflows/ci.yml)・[測定条件と合格基準](docs/verification/ACCEPTANCE_MATRIX.md)

```bash
set -e
for kind in iPhone-17-Pro iPhone-SE-3rd-generation; do
  (
    udid=$(xcrun simctl create "Graffix $kind" "com.apple.CoreSimulator.SimDeviceType.$kind" \
      com.apple.CoreSimulator.SimRuntime.iOS-27-0)
    trap 'xcrun simctl delete "$udid"' EXIT
    xcrun simctl bootstatus "$udid" -b
    xcodebuild test -project Graffix-AR.xcodeproj -scheme Graffix-AR \
      -destination "platform=iOS Simulator,id=$udid" -parallel-testing-enabled NO \
      -derivedDataPath "$PWD/build/DerivedData-sim" CODE_SIGNING_ALLOWED=NO
  )
done
```

## 設計を変更するとき

Graffix Core が描画・保存・再生・収集を所有し、Spray Engine が物理・ラスタライズを担当します。Wall Renderer は塗膜を実壁に重ね、Swift は OS 入出力と画面を受け持ちます。離散的な判断は先に Verus の契約と反例を定め、通常の Rust から同じ実行関数を呼びます。[責任分界と ADR](docs/architecture/ARCHITECTURE.md)・[証明の信頼境界](docs/proofs/tcb-axioms.md)

feature ブランチから develop に PR を出し、独立 reviewer が同じ head の `Rust core (Linux)`、`iOS app (Xcode)`、`Verus PDD and architecture`、`Kani, Miri & Stateright` の結果と差分を確認して統合します。[プロジェクト情報](docs/project.md)・[作業規約](AGENTS.md)
