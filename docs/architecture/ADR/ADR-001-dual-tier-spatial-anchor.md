# ADR-001　世界の壁を二段階で再発見する

承認: オーナー一任（2026-12-05 ゼロベース SSOT 方針）

## 背景

同じ物理壁でもセッションごとに平面 ID と世界座標は変わる。作者が許諾を得た壁を、測位サービスの対象地域に左右されず再訪できる必要がある。

## 決定

Tier A を全地域の入口とする。位置・任意の方位から候補を示し、利用者が垂直面を選び、壁面上の平行移動と回転を確定する。位置拒否時も手動で面を選べる。Tier B は ARGeoTrackingConfiguration の対応・現地 availability・位置許可が揃い、屋外で localized、accuracy が medium/high のときだけ使用する。追跡喪失時は噴射を止め、同じ WorkId の Tier A の補正に戻る。非同期応答は session と WorkId を照合する。

## 影響と確認

永続データは SpotId、緯経度 E7、任意の高度 mm・方位 cdeg、壁上の補正 mm と回転 cdeg。Virtual Street Wall は同じ壁ローカル座標の plane を生成し、センサー以降を共用する。地域ごとの測位誤差は残る。測位不可・追跡喪失・再調整を Simulator で、再訪時のずれを屋外実機で測る。[SPEC-05](../../specs/SPEC-05-street-map-and-media-links.md)・[Apple の地理追跡](https://developer.apple.com/documentation/arkit/argeotrackingconfiguration)
