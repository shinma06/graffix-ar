# ADR-005　光・鮮度・現地獲得を独立に決める

承認: オーナー一任（2026-12-05 ゼロベース SSOT 方針）

## 背景

同じ場所に戻ったとき、暗くなって読める線と、時間の経過で薄くなった作品がある。期間限定の作者・ヒップホップコラボには、鑑賞と報酬の期限を一貫させる必要がある。

## 決定

lux と太陽高度から反射光・bloom・UV reveal の整数係数を算出する。反応熱と作品年齢から鮮度を求め、開催中の DROP は全鮮度に固定。獲得は Upcoming → Eligible/TooFar → Ended、獲得確定後は AlreadyClaimed。現地の一意 receipt とインク・キャップ所持 bit を単一取引で保存する。

## 影響と確認

光が落ちるにつれ UV は単調に現れ、pin が解かれると年齢どおりの鮮度に戻る。画面の発光やリアクションが現地判定を左右しない。開始・終了の等号、同時獲得、終了後の Locker で確認する。[SPEC-03](../../specs/SPEC-03-lighting-and-wall-lifecycle.md)・[SPEC-04](../../specs/SPEC-04-wall-drops-and-locker.md)
