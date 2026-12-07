//! User configuration: stored as JSON in %APPDATA%\HaloBar\config.json.
//! The settings window writes this file; hand edits are hot-reloaded.

use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct Config {
    /// "top" or "bottom"
    pub position: String,
    /// Detach the bar from the screen edges with rounded corners.
    pub floating: bool,
    /// Bar height in logical pixels.
    pub height: u32,
    /// Gap around a floating bar, in logical pixels.
    pub margin: u32,
    /// Hide the stock Windows taskbar while Halo Bar runs.
    pub hide_windows_taskbar: bool,
    /// Reserve screen space so maximized windows don't cover the bar.
    pub reserve_space: bool,
    /// Theme name: a built-in theme or a .css file in the themes folder.
    pub theme: String,
    /// Widget ids per zone. Known ids: start, workspaces, apps, media,
    /// clock, cpu, memory, battery, network, volume.
    pub left: Vec<String>,
    pub center: Vec<String>,
    pub right: Vec<String>,
    pub clock: ClockConfig,
    /// Show only window icons (no titles) in the apps widget.
    pub apps_icons_only: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
#[serde(default)]
pub struct ClockConfig {
    pub hour24: bool,
    pub show_seconds: bool,
    pub show_date: bool,
}

impl Default for ClockConfig {
    fn default() -> Self {
        Self { hour24: false, show_seconds: false, show_date: true }
    }
}

impl Default for Config {
    fn default() -> Self {
        let v = |xs: &[&str]| xs.iter().map(|s| s.to_string()).collect();
        Self {
            position: "bottom".into(),
            floating: true,
            height: 36,
            margin: 8,
            hide_windows_taskbar: true,
            reserve_space: true,
            theme: "glass".into(),
            left: v(&["start", "workspaces", "apps"]),
            center: v(&["clock"]),
            right: v(&["media", "cpu", "memory", "network", "volume", "battery"]),
            clock: ClockConfig::default(),
            apps_icons_only: false,
        }
    }
}

pub fn data_dir() -> PathBuf {
    let dir = dirs::config_dir().unwrap_or_else(std::env::temp_dir).join("HaloBar");
    let _ = std::fs::create_dir_all(dir.join("themes"));
    dir
}

pub fn config_path() -> PathBuf {
    data_dir().join("config.json")
}

pub fn themes_dir() -> PathBuf {
    data_dir().join("themes")
}

pub fn load() -> Config {
    let path = config_path();
    match std::fs::read_to_string(&path) {
        Ok(text) => serde_json::from_str(&text).unwrap_or_else(|e| {
            eprintln!("halobar: bad config ({e}), using defaults");
            Config::default()
        }),
        Err(_) => {
            let cfg = Config::default();
            let _ = save(&cfg);
            cfg
        }
    }
}

pub fn save(cfg: &Config) -> std::io::Result<()> {
    let text = serde_json::to_string_pretty(cfg).expect("config serializes");
    std::fs::write(config_path(), text)
}

pub fn modified_time() -> Option<std::time::SystemTime> {
    std::fs::metadata(config_path()).and_then(|m| m.modified()).ok()
}
