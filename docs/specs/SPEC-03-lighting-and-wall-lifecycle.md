# SPEC-03　光の混合と壁の時間

昼の光沢、日没時の発光、反応による作品の鮮度を整数で決める。`bps` は0…10000。環境を暗くする操作、または時刻を進める操作のどちらに対する単調性かを区別する。

## A層シグネチャ

`graffix_verified::lighting_visibility` の全引数は全域。返す構造体のフィールドは以下の名前・型で公開する。B の本番 wrapper は `core/src/scene.rs`。

| 公開 Rust シグネチャ | 公開出力 | wrapper |
|---|---|---|
| `pub fn compute_lighting_state(ambient_lux:u32, sun_elevation_mdeg:i32) -> LightingMix` | `LightingMix{ambient_bps:u16,bloom_bps:u16,uv_bps:u16}` | `lighting_for_scene` |
| `pub fn compute_wall_freshness(created_at_ms:u64, heart_count:u32, fire_count:u32, pinned_drop:bool, now_ms:u64) -> WallFreshness` | `WallFreshness{age_hours:u32,heat_bps:u16,opacity_bps:u16}` | `freshness_for_wall` |

`lux=10000-min(ambient_lux,1000)*10`。`sun=floor((6000-clamp(sun_elevation_mdeg,-6000,6000))*10000/12000)`（i64 にしてから減算）。`night=floor((lux+sun)/2)`、`ambient_bps=10000-floor(6500*night/10000)`、`bloom_bps=night`、`uv_bps=clamp(2*night-5000,0,10000)`。照度または太陽高度を下げると bloom と UV は非減少、反射光係数は非増加。算術は u64 または符号付き拡幅を使う。

| 固定シーン | lux, mdeg | ambient, bloom, UV (bps) |
|---|---|---|
| Day | 1000, +6000 | 10000, 0, 0 |
| Dusk | 500, 0 | 6750, 5000, 5000 |
| Night | 0, −6000 | 3500, 10000, 10000 |

B は環境の推定値を非負 lux に量子化し、欠測時は直近の有効値、初回欠測は Dusk を使う。太陽高度を得られないときは `6000-floor((10000-min(lux,1000)*10)*12000/10000)` mdeg として環境光だけで連続させる。仮想壁は表の値を直接使う。GPU の光と被覆の合成順は [Wall Renderer](../architecture/ARCHITECTURE.md) に従う。

作品スタジオ・サムネイル・書き出しの CPU 合成では、夜の局所街灯の最大係数を0.22とする。3 m、6 m、作品にフィットする構図のいずれでも未塗装面の輝度は昼、夕、夜の順に下がる。発光は被覆率・emissive・bloom・Plasma の脈動を掛けて合成し、UV は先に uv_bps で被覆を制御する。直接の発光には1.65、周辺のぼかしには0.65を掛けて壁照明に加え、昼の UV のある画素は下地と一致する。

## 鮮度・反応熱

`age_hours=min(u32::MAX,now_ms.saturating_sub(created_at_ms)/3600000)`。`heat_bps=min(10000,50*heart_count+125*fire_count)`、`ttl_hours=168+floor(168*heat_bps/10000)`。`opacity_bps` は pinned_drop の場合10000、それ以外は `10000-floor(10000*min(age_hours,ttl_hours)/ttl_hours)`。積は u64。現在時刻が生成前なら age=0。残量0は通常の Street 表示から外すが Profile の作品と記録は保持する。カウント固定なら時間とともに鮮度は非増加、時刻固定なら各反応の増加に対して非減少。

反応0で84時間後は5000、168時間後は0。🔥80件なら heat=10000、168時間後に5000。B は DROP の有効期間 `start≤now<end` にだけ pinned_drop を立て、終了時に同じ時刻で通常式へ戻す。ユーザーごと・作品ごと・反応種別ごとの重複排除は repository の取引で行う。[獲得と取引](SPEC-04-wall-drops-and-locker.md)
