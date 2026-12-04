# ADR-003　缶の振りと噴射を同じフレームで鳴らす

承認: オーナー一任（2026-12-05 ゼロベース SSOT 方針）

## 背景

振りだけの金属音と、圧・キャップ・距離で変わる噴射音を聞き分けることが練習になる。録音ループには固定周期が聞こえ、入力の変化に追従しにくい。

## 決定

AVAudioEngine で衝突インパルスに減衰する金属共鳴を重ね、エアロゾルは帯域制限したノイズから合成する。SPEC-01 の rattle/hiss/pitch/haptic を同じ FrameId とスケジュール時刻で AVAudioEngine と Core Haptics に渡す。どちらのモードも同じ経路を通る。外部音源のサンプルは使わない。

## 影響と確認

目標は描画と一フレーム以内。同一 frame の指令を自動試験し、スピーカーとアクチュエータの実遅延は実機の計測で判断する。離す・権限変更・着信・画面退出・音声ルート変更で連続音と振動を終了し、短いゲインランプでクリックを抑える。消音でも Shake Ring とレティクルが状態を伝える。[SPEC-01](../../specs/SPEC-01-spray-and-ink-physics.md)・[Apple Core Haptics](https://developer.apple.com/documentation/corehaptics)
