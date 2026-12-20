//! Homeintosh core: recipes, repositories and installation engine.

pub mod home;
pub mod forge;
pub mod install;
pub mod recipe;
pub mod state;

pub use home::{CloudConfig, Config, Home, Repo, RepoKind};
pub use install::{Progress, ProgressFn};
pub use recipe::{AppVariant, BinVariant, GitVariant, Recipe};
pub use state::{InstallRecord, State};

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
