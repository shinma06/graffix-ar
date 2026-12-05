# INTENT-001　Graffix Core の離散判断

## キャンバス時刻の飽和加算

`graffix_verified::smoke::bounded_u32_add(start:u32,offset:u32)->u32` は、すべての u32 対に対して数学的な和と u32::MAX の小さい方を返す。0の加算は元の値、最大値ちょうどは正確、超過しても end≥start。`graffix-core::canvas::StrokeTiming::end_ms` は最後の dab と drip の offset の大きい方（空は0）を渡す。呼出側定理 `lemma_bounded_u32_add_result` は両分岐を独立に要求する。実行・定理・本番 wrapper・floor はこの設計変更でも同じ証明対象である。[変異](mutants/smoke.json)・[登録表](s2c-wrappers.json)

## Wave 1 の契約と反証

下表の19入口の出力は、対応する SPEC の数学式または判断表と一致する。各 SPEC の A層シグネチャ・全域の失敗値・丸めを用いる。事前条件で境界や異常値を除外しない。`cargo test -p graffix-verified` の SPEC 独立ベクトルは Verus 証明と並ぶ必須ゲートであり、期待値は必ず SPEC から求め、カーネルの出力から再生成してはならない。

| module / 正本 | 利用者が依存する性質 | 反証する変更の例 |
|---|---|---|
| [spray_physics](../specs/SPEC-01-spray-and-ink-physics.md) | 距離利得・塗料量・上下フレア・20秒の振り減衰・セルの乾燥（4000 ms）・48000ごとの余り・無サンプル時の感覚出力 | 逆二乗を一次にする、上下を交換、通常の200 mm・0.5 m/sでも垂れる、乾いたセルに余りを残す |
| [gfxc_codec](../specs/SPEC-02-gfxc-codec.md) | 終端の空読みは成功し、境界を越える和・積は失敗 | 等号を除く、overflow を wrap |
| [lighting_visibility](../specs/SPEC-03-lighting-and-wall-lifecycle.md) | 暗化で UV と bloom は非減少。鮮度は未来日・pin・最大反応で定義 | 明暗の向きを逆転、未来日の減算、pin 無視 |
| [drop_collection](../specs/SPEC-04-wall-drops-and-locker.md) | 開始を含み終了を除く。2回目の獲得は所持 bit を保存 | 期末を含める、bit を反転、範囲外シフト |
| [geo_links](../specs/SPEC-05-street-map-and-media-links.md) | 極と日付変更線の正規化、方位差・距離境界、全 key の文法 | 最大セルを除外、負方位の wrap 漏れ、末尾 LF を許す |

各モジュールで exec・contract・overclaim の witness を指定し、実装を単に弱い境界で包む変異も呼出側定理で検出する。W1 の未結線と S2C=0 の対象は[並行手順](../specs/README.md)の登録単位で扱う。センサー・時刻供給・音響・GPU・永続性の観察は[信頼境界](../proofs/tcb-axioms.md)と[受入表](../verification/ACCEPTANCE_MATRIX.md)に委ねる。

## 呼出側から検証する契約

- Spray Engine は途中の各積で端数を切り捨てる。圧0と未知 cap は供給0。有効距離の利得は44…10000、上向きと下向きの半幅は個別に返す。drip の本数×48000と余りの和は乾燥後の負荷に一致する。湿りは時刻を進めると非増加。感覚出力は gain=0 を無サンプルの印に使い、余韻を最長40 msで消す。LCG の8語割当と霧の位置決めは B が行い、幅・霧の境界と分布を独立の試験値にする。
- GFXC の成功した読み取りは要求した長さだけ残量を減らす。不正な cursor・長すぎる読み取り・上限を越す積は失敗する。
- 光は環境光と太陽高度を個別に下げた場合も同時に下げた場合も単調に変化する。壁の鮮度は反応固定なら時間とともに非増加、時刻固定なら反応とともに非減少。pin の間は常に不透明度10000。
- WALL DROP は無効な開催情報を最優先し、距離と開始の等号を許す。unlock は対象 bit だけを立て、再適用で所持集合を保存する。種別と枠の対が同じ bit を照会する。
- セルは E7 の範囲を先に検査し、両極の経度を統一する。方位差の正反対は負を選ぶ。外部 key は入力全体の文法、各部分の長さ、ASCII 大小を畳んだ予約名との完全一致で判定する。無効な kind は必ず拒否する。

時刻加算と SPEC-01〜05 の19入口を合わせた20入口について、本番 wrapper の直接呼出とカーネルとの境界差分を検査する。[登録表](s2c-wrappers.json)
