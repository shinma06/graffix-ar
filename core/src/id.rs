//! Validated identifiers at the Rust / UniFFI boundary.
use crate::ffi::CoreError;
use serde::{Deserialize, Serialize};

fn slug(s: &str) -> bool {
    (1..=64).contains(&s.len())
        && s.as_bytes()[0].is_ascii_alphanumeric()
        && s.bytes()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || matches!(c, b'-' | b'_'))
}
macro_rules! string_id {
    ($name:ident) => {
        #[derive(Clone, Debug, Eq, PartialEq, Hash, Ord, PartialOrd, Serialize, Deserialize)]
        #[serde(try_from = "String", into = "String")]
        pub struct $name(String);
        impl TryFrom<String> for $name {
            type Error = CoreError;
            fn try_from(value: String) -> Result<Self, CoreError> {
                if slug(&value) {
                    Ok(Self(value))
                } else {
                    Err(CoreError::InvalidInput)
                }
            }
        }
        impl From<$name> for String {
            fn from(id: $name) -> Self {
                id.0
            }
        }
        impl $name {
            pub fn as_str(&self) -> &str {
                &self.0
            }
        }
        uniffi::custom_type!($name, String);
    };
}
string_id!(WorkId);
string_id!(CreatorId);
string_id!(DropId);
string_id!(CollectorId);
string_id!(SpotId);

macro_rules! numeric_id {
    ($name:ident,$base:ident,$range:expr,$wire:literal) => {
        #[derive(
            Clone, Copy, Debug, Eq, PartialEq, Ord, PartialOrd, Hash, Serialize, Deserialize,
        )]
        #[serde(try_from=$wire,into=$wire)]
        pub struct $name($base);
        impl TryFrom<$base> for $name {
            type Error = CoreError;
            fn try_from(n: $base) -> Result<Self, CoreError> {
                if ($range).contains(&n) {
                    Ok(Self(n))
                } else {
                    Err(CoreError::InvalidInput)
                }
            }
        }
        impl From<$name> for $base {
            fn from(id: $name) -> Self {
                id.0
            }
        }
        impl $name {
            pub fn get(self) -> $base {
                self.0
            }
        }
        uniffi::custom_type!($name, $base);
    };
}
numeric_id!(LayerId, u32, 1..=255, "u32");
numeric_id!(RewardId, u8, 0..=63, "u8");
impl LayerId {
    pub const BASE: Self = Self(1);
}
