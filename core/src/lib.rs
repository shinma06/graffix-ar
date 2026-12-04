//! graffix-core: the Rust engine behind Graffix AR.
//!
//! The shell (SwiftUI + RealityKit) feeds ARKit plane/camera/depth input via
//! `Engine::tick` and renders what the core returns. All spray math, wall
//! selection, distance estimation, canvas serialization, the live AR wall
//! texture rasterizer and the saved-work scene simulation / timelapse renderer
//! live here.

uniffi::setup_scaffolding!();

mod canvas;
mod distance;
pub mod engine;
pub mod export;
pub mod ffi;
pub mod geo;
mod live;
mod math;
mod palette;
mod raster;
mod scene;
mod serialize;
mod spray;
mod timelapse;
mod wall;
pub mod work;

pub mod drop_collection;
pub mod id;
pub mod import;
pub mod repository;
mod showcase;

#[cfg(test)]
mod boundary_tests;
#[cfg(test)]
mod properties;
