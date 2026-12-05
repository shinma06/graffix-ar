# Graffix AR

Graffix AR は iPhone で街の壁に描き、世界の作家と音楽に出会う AR アプリです。朝はコンクリートの粒子にクロームの線が馴染み、夜は同じ壁で UV の署名が光ります。缶を傾ける手つきから、現地で限定の道具を獲得し映像を持ち帰るまでを設計しています。[プロダクト設計](docs/product/PRODUCT_DESIGN.md)

| 体験 | できるようにすること |
|---|---|
| Street | カメラから壁を発見し、Live Wall Replay、WALL DROP の現地獲得、AR Photo / Reel の共有へ |
| Spray | 実壁・仮想壁で距離、圧、傾き、振り、キャップを使い分ける |
| Map | 公認壁、夜光作品、コラボの開催地点と報酬から歩く先を選ぶ |
| Feed & Profile | 作者・曲・作品を辿り、シーンを試し、動画を書き出し、集めた道具を選ぶ |

Street で壁の作品と DROP を見つけ、Spray で描いて保存できます。Map は4都市の壁を案内します。Feed & Profile では作者をフォローし、Locker の報酬を装備し、作品スタジオで照明と1080p動画を確認できます。4体験と GFXC の実装契約、各 Wave の担当と受入条件は[仕様索引](docs/specs/README.md)と[受入表](docs/verification/ACCEPTANCE_MATRIX.md)にあります。

## 手元で動かす

macOS、Xcode 27、Rust stable と iOS 向け2ターゲットを用意します。リポジトリのルートで実行し、Xcode の `Graffix-AR` スキームから起動します。実機は Signing & Capabilities で利用できるチームを設定してください。

```sh
rustup target add aarch64-apple-ios aarch64-apple-ios-sim
./scripts/build-xcframework.sh
open Graffix-AR.xcodeproj
```

実機ではカメラの権限を許可し、垂直面を選んでロックしてから描きます。Simulator の UI テストは作品スタジオ4件、Street・Spray 4件、作品の削除・最大文字サイズの操作を含むタブ横断4件です。Map で選んだ作品を Street で開いて現地で獲得した報酬を Spray に装填し、Feed から作者・作品スタジオを開いて動画を書き出します。

## 設計を変更するとき

Graffix Core が描画・保存・再生・収集を所有し、Spray Engine が物理・ラスタライズを担当します。Wall Renderer は塗膜を実壁に重ね、Swift は OS 入出力と画面を受け持ちます。離散的な判断は先に Verus の契約と反例を定め、通常の Rust から同じ実行関数を呼びます。[責任分界と ADR](docs/architecture/ARCHITECTURE.md)・[証明の信頼境界](docs/proofs/tcb-axioms.md)

```sh
python3 scripts/pdd/pdd-check.py --self-test
python3 scripts/pdd/pdd-check.py --config docs/pdd/pdd-kit.json --verify --mutations --seeds 1..20 --jobs 4
python3 scripts/pdd/pdd-s2c-guard.py --config docs/pdd/pdd-kit.json
python3 scripts/check-architecture.py
cargo test --manifest-path core/Cargo.toml --locked --workspace
cargo clippy --manifest-path core/Cargo.toml --locked --workspace --all-targets --all-features -- -D warnings
```

feature ブランチから develop に PR を出し、同じ head の Rust・Xcode・Verus の3チェックを待ちます。独立 reviewer が結果と差分を確認して統合します。[プロジェクト情報](docs/project.md)・[作業規約](AGENTS.md)
