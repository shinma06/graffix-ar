use graffix_core::{engine::Engine, ffi::*, work::WallMaterialF};
use std::sync::Arc;

pub fn v(x: f32, y: f32, z: f32) -> Vec3F {
    Vec3F { x, y, z }
}
pub fn input(spraying: bool, ms: u32) -> FrameInputF {
    FrameInputF {
        camera_position: v(0., 0., 0.),
        ray_origin: v(0., 0., 0.),
        ray_dir: v(0., 0., 1.),
        plane_upserts: vec![],
        plane_removals: vec![],
        lidar_center_depth_m: None,
        tracking: TrackingStateF::Normal,
        spraying,
        dt_seconds: ms as f32 / 1000.,
        pressure_bps: 10000,
        tilt_mdeg: 0,
        material: WallMaterialF::Concrete,
        cap: SprayCapF::NYFat,
        finish: FinishF::Matte,
        layer_id: LayerId::BASE,
        ambient_lux: None,
        sun_elevation_mdeg: None,
    }
}
pub fn locked() -> Arc<Engine> {
    locked_at(0.2)
}
pub fn locked_at(distance_m: f32) -> Arc<Engine> {
    let e = Engine::new();
    let mut i = input(false, 0);
    i.plane_upserts.push(PlaneObservationF {
        id: 1,
        center: v(0., 0., distance_m),
        normal: v(0., 0., -1.),
        axis_u: v(1., 0., 0.),
        half_extent_u: 1.,
        half_extent_v: 1.,
    });
    assert_eq!(e.tick(i).unwrap().aimed_wall_id, Some(1));
    assert_eq!(e.lock_aimed(), Some(1));
    e
}
