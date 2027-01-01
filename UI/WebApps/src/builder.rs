//! Multi-app discovery, filter rule generation, lean content-script skeletons,
//! and build target matrices for Ladybird web apps.

use std::fmt;
use std::fs;
use std::path::{Path, PathBuf};

use crate::config::{AppConfig, ConfigError};

/// Supported build targets across mobile and desktop platforms.
pub const ALL_TARGETS: &[&str] = &[
    "android-arm64",
    "linux-x64",
    "linux-arm64",
    "macos-arm64",
    "windows-x64",
];

/// Errors returned by discovery or builder operations.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum BuilderError {
    Io(String),
    Config(ConfigError),
    AppNotFound(String),
}

impl fmt::Display for BuilderError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            BuilderError::Io(msg) => write!(f, "I/O error: {}", msg),
            BuilderError::Config(err) => write!(f, "config error: {}", err),
            BuilderError::AppNotFound(name) => write!(f, "app '{}' not found", name),
        }
    }
}

impl std::error::Error for BuilderError {}

impl From<ConfigError> for BuilderError {
    fn from(err: ConfigError) -> Self {
        BuilderError::Config(err)
    }
}

/// Discovered app directory and its parsed manifest.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DiscoveredApp {
    pub name: String,
    pub manifest_path: PathBuf,
    pub config: AppConfig,
}

/// A single row in the cross-platform build target matrix.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TargetMatrixRow {
    pub target: String,
    pub enabled: bool,
    pub webrtc: bool,
    pub stripped_helpers: Vec<String>,
}

/// Discover all apps under `<apps_dir>/<name>/app.toml`, sorted by directory name.
pub fn discover_apps(apps_dir: impl AsRef<Path>) -> Result<Vec<DiscoveredApp>, BuilderError> {
    let dir = apps_dir.as_ref();
    let entries = fs::read_dir(dir)
        .map_err(|err| BuilderError::Io(format!("failed to read {}: {}", dir.display(), err)))?;

    let mut apps = Vec::new();
    for entry in entries {
        let entry = entry.map_err(|err| BuilderError::Io(err.to_string()))?;
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let manifest_path = path.join("app.toml");
        if !manifest_path.is_file() {
            continue;
        }
        let name = entry
            .file_name()
            .to_string_lossy()
            .into_owned();
        let config = AppConfig::from_file(&manifest_path)?;
        apps.push(DiscoveredApp {
            name,
            manifest_path,
            config,
        });
    }

    apps.sort_by(|a, b| a.name.cmp(&b.name));
    Ok(apps)
}

/// Load a single app from `<apps_dir>/<app_name>/app.toml`.
pub fn load_app(apps_dir: impl AsRef<Path>, app_name: &str) -> Result<DiscoveredApp, BuilderError> {
    let manifest_path = apps_dir.as_ref().join(app_name).join("app.toml");
    if !manifest_path.is_file() {
        return Err(BuilderError::AppNotFound(app_name.to_string()));
    }
    let config = AppConfig::from_file(&manifest_path)?;
    Ok(DiscoveredApp {
        name: app_name.to_string(),
        manifest_path,
        config,
    })
}

/// Emit filter rules text (one rule per line with a short header comment).
pub fn emit_filters(config: &AppConfig) -> String {
    let mut out = String::new();
    out.push_str(&format!(
        "! Ladybird WebApp filters for {} ({})\n",
        config.app.name, config.app.id
    ));
    if !config.filters.enabled {
        out.push_str("! Filters disabled in app.toml\n");
        return out;
    }
    for rule in &config.filters.rules {
        out.push_str(rule);
        out.push('\n');
    }
    out
}

/// Generate a lean content-script skeleton tailored to the app's enabled features and battery policy.
pub fn generate_content_script_skeleton(config: &AppConfig) -> String {
    let mut out = String::new();
    out.push_str(&format!(
        "// Generated lean content script skeleton for {} ({})\n",
        config.app.name, config.app.id
    ));
    out.push_str("(function () {\n");
    out.push_str("  'use strict';\n");
    out.push_str(&format!("  const APP_ID = \"{}\";\n", config.app.id));
    out.push_str(&format!("  const ADBLOCK = {};\n", config.features.adblock));
    out.push_str(&format!(
        "  const BACKGROUND_PLAY = {};\n",
        config.features.background_play
    ));
    out.push_str(&format!("  const PIP = {};\n", config.features.pip));
    let extra_flags_js = config
        .features
        .extra_flags
        .iter()
        .map(|f| format!("{:?}", f))
        .collect::<Vec<_>>()
        .join(", ");
    out.push_str(&format!("  const EXTRA_FLAGS = [{}];\n", extra_flags_js));
    out.push_str(&format!("  const WEBRTC = {};\n", config.features.webrtc));
    out.push_str(&format!(
        "  const IDLE_PAUSE_TIMERS = {};\n",
        config.battery.idle_pause_timers
    ));
    out.push_str(&format!(
        "  const BLOCK_AUTOPLAY_PREVIEWS = {};\n",
        config.battery.block_autoplay_previews
    ));
    out.push_str(&format!(
        "  const BACKGROUND_AUDIO_ONLY = {};\n",
        config.battery.background_audio_only
    ));
    out.push_str(&format!(
        "  const MAX_POLL_INTERVAL_MS = {};\n",
        config.battery.max_poll_interval_ms
    ));
    out.push_str(&format!(
        "  const DISABLE_BACKGROUND_SCRIPT_WHEN_IDLE = {};\n",
        config.battery.disable_background_script_when_idle
    ));
    out.push_str("  if (globalThis.__lbWebAppInit) return;\n");
    out.push_str("  globalThis.__lbWebAppInit = APP_ID;\n");
    out.push_str("})();\n");
    out
}

/// Build the structured target matrix across all supported platforms.
pub fn build_target_matrix(config: &AppConfig) -> Vec<TargetMatrixRow> {
    ALL_TARGETS
        .iter()
        .map(|target| TargetMatrixRow {
            target: (*target).to_string(),
            enabled: config.targets.enabled.iter().any(|t| t == target),
            webrtc: config.features.webrtc,
            stripped_helpers: config.features.strip_unused_helpers.clone(),
        })
        .collect()
}

/// Format the build target matrix as a human-readable table.
pub fn format_target_matrix(config: &AppConfig) -> String {
    let rows = build_target_matrix(config);
    let mut out = String::new();
    out.push_str(&format!(
        "Target Matrix for {} ({}):\n",
        config.app.name, config.app.id
    ));
    out.push_str("TARGET         ENABLED  WEBRTC  STRIPPED_HELPERS\n");
    for row in rows {
        let stripped = if row.stripped_helpers.is_empty() {
            "-".to_string()
        } else {
            row.stripped_helpers.join(",")
        };
        out.push_str(&format!(
            "{:<14} {:<8} {:<7} {}\n",
            row.target,
            if row.enabled { "yes" } else { "no" },
            if row.webrtc { "yes" } else { "no" },
            stripped
        ));
    }
    out
}
