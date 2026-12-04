# ADR-002　壁面は差分矩形と材質面で転送する

**採用** · 承認: オーナー一任（2026-12-04） · W0 設計 · 描画境界。[Phase 2 の比較資料](../../design/phase2.md)

## 背景

現行は Rust で部分再描画しても UniFFI と RealityKit には全 RGBA を渡す。濡れや金属光沢も単一の UnlitMaterial では分離できない。

## 決定

色面と補助 RGBA8（Metal `rgba8Unorm`、4 B/画素。R＝wetness、G＝metallic、B＝Fluo emissive、A＝255 予約）を同一 DirtyPatchF にする。surface revision は塗布と乾燥再評価の双方で進む。濡れの時計は canvas time（u32 ms）、Timelapse は再生位置、Lens は乾燥済み。W2-A は乾燥中の再転送と、塗布時刻から shader で湿りを導く案を早期に比較し、同時刻の画素一致・転送量・実機時間を記録する。範囲拡張、undo、欠落 revision は全面再構築。Metal/LowLevelTexture の矩形書込と PBR 合成の退避経路に同じデータを渡す。

## 比較と代償

全面 CGImage は実装が単純だが変更面積と無関係に転送が増える。ダブごとの entity は履歴と描画状態が二重になる。

## 受入と再検討条件

基準時刻を揃え全再計算と両面を byte 比較。GPU の置換先で矩形外が保たれるかを試験し、転送量と実機フレーム時間は別々に記録。 [実装契約](../../specs/SPEC-01-spray-and-material-physics.md)
