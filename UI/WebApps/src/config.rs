//! Minimal strict TOML-subset parser for Ladybird web app `app.toml` manifests.
//!
//! Supported sections: `[app]`, `[features]`, `[battery]`, `[filters]`, `[targets]`.
//! Supported value types: basic strings (`"..."`), booleans, signed 64-bit integers,
//! and single-line or multi-line string arrays. `#` comments are stripped outside strings.

use std::collections::BTreeMap;
use std::fmt;
use std::fs;
use std::path::Path;

use crate::battery::BatteryPolicy;
use crate::isolation::{IsolationPolicy, RuntimeSharingMode};
use crate::plugins::PluginsPolicy;

/// Parsed value in the supported TOML subset.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TomlValue {
    String(String),
    Bool(bool),
    Integer(i64),
    StringArray(Vec<String>),
}

/// Errors produced while parsing or validating an `app.toml` file.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ConfigError {
    pub line: Option<usize>,
    pub message: String,
}

impl ConfigError {
    fn new(message: impl Into<String>) -> Self {
        Self {
            line: None,
            message: message.into(),
        }
    }

    fn at_line(line: usize, message: impl Into<String>) -> Self {
        Self {
            line: Some(line),
            message: message.into(),
        }
    }
}

impl fmt::Display for ConfigError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self.line {
            Some(line) => write!(f, "line {}: {}", line, self.message),
            None => write!(f, "{}", self.message),
        }
    }
}

impl std::error::Error for ConfigError {}

/// Complete parsed configuration for a single Ladybird web app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AppConfig {
    pub app: AppSection,
    pub features: FeaturesSection,
    pub battery: BatteryPolicy,
    pub isolation: IsolationPolicy,
    pub plugins: PluginsPolicy,
    pub filters: FiltersSection,
    pub targets: TargetsSection,
}

/// Identity and navigation allowlist settings from `[app]`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AppSection {
    pub id: String,
    pub name: String,
    pub home_url: String,
    pub user_agent_profile: String,
    pub allowed_hosts: Vec<String>,
    /// Hosts that must match verbatim (no subdomains allowed).
    pub exact_only_hosts: Vec<String>,
}

/// Feature toggles from `[features]`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FeaturesSection {
    pub adblock: bool,
    pub background_play: bool,
    pub pip: bool,
    pub webrtc: bool,
    pub extra_flags: Vec<String>,
    pub strip_unused_helpers: Vec<String>,
}

impl Default for FeaturesSection {
    fn default() -> Self {
        Self {
            adblock: false,
            background_play: false,
            pip: false,
            webrtc: false,
            extra_flags: Vec::new(),
            strip_unused_helpers: Vec::new(),
        }
    }
}

/// Content filter settings from `[filters]`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct FiltersSection {
    pub enabled: bool,
    pub rules: Vec<String>,
}

/// Build target settings from `[targets]`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TargetsSection {
    pub enabled: Vec<String>,
}

impl Default for TargetsSection {
    fn default() -> Self {
        Self {
            enabled: vec![
                "android-arm64".to_string(),
                "linux-x64".to_string(),
                "linux-arm64".to_string(),
                "macos-arm64".to_string(),
                "windows-x64".to_string(),
            ],
        }
    }
}

type TomlDocument = BTreeMap<String, BTreeMap<String, TomlValue>>;

const ALLOWED_SECTIONS: &[&str] = &[
    "app",
    "features",
    "battery",
    "isolation",
    "plugins",
    "filters",
    "targets",
];

impl AppConfig {
    /// Load and parse an `app.toml` file from disk.
    pub fn from_file(path: impl AsRef<Path>) -> Result<Self, ConfigError> {
        let path_ref = path.as_ref();
        let content = fs::read_to_string(path_ref)
            .map_err(|err| ConfigError::new(format!("failed to read {}: {}", path_ref.display(), err)))?;
        Self::parse(&content)
    }

    /// Parse an `app.toml` string using the strict TOML-subset parser.
    pub fn parse(input: &str) -> Result<Self, ConfigError> {
        let doc = parse_toml_subset(input)?;
        Self::from_document(&doc)
    }

    fn from_document(doc: &TomlDocument) -> Result<Self, ConfigError> {
        for section in doc.keys() {
            if !ALLOWED_SECTIONS.contains(&section.as_str()) {
                return Err(ConfigError::new(format!("unknown section [{}]", section)));
            }
        }

        let app_map = doc
            .get("app")
            .ok_or_else(|| ConfigError::new("missing required [app] section"))?;

        let app = AppSection {
            id: required_string(app_map, "app", "id")?,
            name: required_string(app_map, "app", "name")?,
            home_url: required_string(app_map, "app", "home_url")?,
            user_agent_profile: optional_string(app_map, "app", "user_agent_profile")?
                .unwrap_or_else(|| "mobile".to_string()),
            allowed_hosts: required_string_array(app_map, "app", "allowed_hosts")?,
            exact_only_hosts: optional_string_array(app_map, "app", "exact_only_hosts")?
                .unwrap_or_default(),
        };

        let mut features = FeaturesSection::default();
        if let Some(map) = doc.get("features") {
            features.adblock = optional_bool(map, "features", "adblock")?.unwrap_or(false);
            features.background_play =
                optional_bool(map, "features", "background_play")?.unwrap_or(false);
            features.pip = optional_bool(map, "features", "pip")?.unwrap_or(false);
            features.webrtc = optional_bool(map, "features", "webrtc")?.unwrap_or(false);
            features.extra_flags =
                optional_string_array(map, "features", "extra_flags")?.unwrap_or_default();
            features.strip_unused_helpers =
                optional_string_array(map, "features", "strip_unused_helpers")?.unwrap_or_default();
        }

        let mut battery = BatteryPolicy::default();
        if let Some(map) = doc.get("battery") {
            battery.idle_pause_timers =
                optional_bool(map, "battery", "idle_pause_timers")?.unwrap_or(battery.idle_pause_timers);
            battery.block_autoplay_previews =
                optional_bool(map, "battery", "block_autoplay_previews")?.unwrap_or(battery.block_autoplay_previews);
            battery.background_audio_only =
                optional_bool(map, "battery", "background_audio_only")?.unwrap_or(battery.background_audio_only);
            if let Some(ms) = optional_int(map, "battery", "max_poll_interval_ms")? {
                if ms < 0 {
                    return Err(ConfigError::new(
                        "battery.max_poll_interval_ms must be non-negative",
                    ));
                }
                battery.max_poll_interval_ms = ms as u64;
            }
            battery.disable_background_script_when_idle =
                optional_bool(map, "battery", "disable_background_script_when_idle")?
                    .unwrap_or(battery.disable_background_script_when_idle);
            if let Some(mb) = optional_int(map, "battery", "max_disk_cache_mb")? {
                if mb < 0 {
                    return Err(ConfigError::new(
                        "battery.max_disk_cache_mb must be non-negative",
                    ));
                }
                battery.max_disk_cache_mb = mb as u64;
            }
            if let Some(mins) = optional_int(map, "battery", "discard_inactive_tab_after_minutes")? {
                if mins < 0 {
                    return Err(ConfigError::new(
                        "battery.discard_inactive_tab_after_minutes must be non-negative",
                    ));
                }
                battery.discard_inactive_tab_after_minutes = mins as u64;
            }
            if let Some(spares) = optional_int(map, "battery", "spare_helper_processes")? {
                if spares < 0 {
                    return Err(ConfigError::new(
                        "battery.spare_helper_processes must be non-negative",
                    ));
                }
                battery.spare_helper_processes = spares as u64;
            }
            if let Some(secs) = optional_int(map, "battery", "webrtc_idle_teardown_seconds")? {
                if secs < 0 {
                    return Err(ConfigError::new(
                        "battery.webrtc_idle_teardown_seconds must be non-negative",
                    ));
                }
                battery.webrtc_idle_teardown_seconds = secs as u64;
            }
            battery.trim_memory_on_hidden =
                optional_bool(map, "battery", "trim_memory_on_hidden")?
                    .unwrap_or(battery.trim_memory_on_hidden);
            battery.enable_extension_background_worker =
                optional_bool(map, "battery", "enable_extension_background_worker")?
                    .unwrap_or(battery.enable_extension_background_worker);
        }

        let mut isolation = IsolationPolicy::default();
        if let Some(map) = doc.get("isolation") {
            if let Some(raw_mode) = optional_string(map, "isolation", "runtime_mode")? {
                isolation.runtime_mode = RuntimeSharingMode::parse(&raw_mode).ok_or_else(|| {
                    ConfigError::new(format!(
                        "isolation.runtime_mode '{}' must be one of: shared_engine_daemon, shared_host_process, dedicated_process",
                        raw_mode
                    ))
                })?;
            }
            isolation.separate_profile =
                optional_bool(map, "isolation", "separate_profile")?.unwrap_or(isolation.separate_profile);
            isolation.separate_cookies =
                optional_bool(map, "isolation", "separate_cookies")?.unwrap_or(isolation.separate_cookies);
            isolation.separate_cache =
                optional_bool(map, "isolation", "separate_cache")?.unwrap_or(isolation.separate_cache);
            isolation.single_instance =
                optional_bool(map, "isolation", "single_instance")?.unwrap_or(isolation.single_instance);
            isolation.share_engine_assets =
                optional_bool(map, "isolation", "share_engine_assets")?.unwrap_or(isolation.share_engine_assets);
            isolation.app_id_override = optional_string(map, "isolation", "app_id_override")?;
        }

        let mut plugins = PluginsPolicy::default();
        if let Some(map) = doc.get("plugins") {
            plugins.allow_unsigned =
                optional_bool(map, "plugins", "allow_unsigned")?.unwrap_or(false);
            plugins.strip_csp = optional_bool(map, "plugins", "strip_csp")?.unwrap_or(false);
            plugins.main_world_injection =
                optional_bool(map, "plugins", "main_world_injection")?.unwrap_or(false);
            plugins.external_extensions =
                optional_string_array(map, "plugins", "external_extensions")?.unwrap_or_default();
        }

        let mut filters = FiltersSection::default();
        if let Some(map) = doc.get("filters") {
            filters.enabled = optional_bool(map, "filters", "enabled")?.unwrap_or(false);
            filters.rules = optional_string_array(map, "filters", "rules")?.unwrap_or_default();
        }

        let mut targets = TargetsSection::default();
        if let Some(map) = doc.get("targets") {
            if let Some(enabled) = optional_string_array(map, "targets", "enabled")? {
                targets.enabled = enabled;
            }
        }

        let config = Self {
            app,
            features,
            battery,
            isolation,
            plugins,
            filters,
            targets,
        };
        config.validate()?;
        Ok(config)
    }

    /// Perform semantic validation on a parsed configuration.
    pub fn validate(&self) -> Result<(), ConfigError> {
        if self.app.id.trim().is_empty() {
            return Err(ConfigError::new("app.id must not be empty"));
        }
        if !self
            .app
            .id
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-' || c == '_')
        {
            return Err(ConfigError::new(format!(
                "app.id '{}' must contain only lowercase ASCII letters, digits, '-' or '_'",
                self.app.id
            )));
        }
        if self.app.name.trim().is_empty() {
            return Err(ConfigError::new("app.name must not be empty"));
        }
        if self.app.allowed_hosts.is_empty() {
            return Err(ConfigError::new("app.allowed_hosts must not be empty"));
        }
        if !self.app.home_url.starts_with("https://") && !self.app.home_url.starts_with("http://") {
            return Err(ConfigError::new(
                "app.home_url must start with http:// or https://",
            ));
        }
        if self.features.webrtc
            && self
                .features
                .strip_unused_helpers
                .iter()
                .any(|h| h.eq_ignore_ascii_case("webrtc"))
        {
            return Err(ConfigError::new(
                "features.webrtc is enabled, but 'webrtc' is listed in features.strip_unused_helpers",
            ));
        }
        if self.isolation.separate_cookies && !self.isolation.separate_profile {
            return Err(ConfigError::new(
                "isolation.separate_cookies requires isolation.separate_profile = true",
            ));
        }
        for ext in &self.plugins.external_extensions {
            if !is_valid_ident(ext) {
                return Err(ConfigError::new(format!(
                    "plugins.external_extensions entry '{}' must be a valid identifier",
                    ext
                )));
            }
        }
        Ok(())
    }
}

fn required_string(
    map: &BTreeMap<String, TomlValue>,
    section: &str,
    key: &str,
) -> Result<String, ConfigError> {
    optional_string(map, section, key)?
        .ok_or_else(|| ConfigError::new(format!("missing required key {}.{}", section, key)))
}

fn optional_string(
    map: &BTreeMap<String, TomlValue>,
    section: &str,
    key: &str,
) -> Result<Option<String>, ConfigError> {
    match map.get(key) {
        Some(TomlValue::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(ConfigError::new(format!(
            "key {}.{} must be a string",
            section, key
        ))),
        None => Ok(None),
    }
}

fn optional_bool(
    map: &BTreeMap<String, TomlValue>,
    section: &str,
    key: &str,
) -> Result<Option<bool>, ConfigError> {
    match map.get(key) {
        Some(TomlValue::Bool(b)) => Ok(Some(*b)),
        Some(_) => Err(ConfigError::new(format!(
            "key {}.{} must be a boolean",
            section, key
        ))),
        None => Ok(None),
    }
}

fn optional_int(
    map: &BTreeMap<String, TomlValue>,
    section: &str,
    key: &str,
) -> Result<Option<i64>, ConfigError> {
    match map.get(key) {
        Some(TomlValue::Integer(n)) => Ok(Some(*n)),
        Some(_) => Err(ConfigError::new(format!(
            "key {}.{} must be an integer",
            section, key
        ))),
        None => Ok(None),
    }
}

fn required_string_array(
    map: &BTreeMap<String, TomlValue>,
    section: &str,
    key: &str,
) -> Result<Vec<String>, ConfigError> {
    optional_string_array(map, section, key)?
        .ok_or_else(|| ConfigError::new(format!("missing required key {}.{}", section, key)))
}

fn optional_string_array(
    map: &BTreeMap<String, TomlValue>,
    section: &str,
    key: &str,
) -> Result<Option<Vec<String>>, ConfigError> {
    match map.get(key) {
        Some(TomlValue::StringArray(items)) => Ok(Some(items.clone())),
        Some(_) => Err(ConfigError::new(format!(
            "key {}.{} must be an array of strings",
            section, key
        ))),
        None => Ok(None),
    }
}

/// Parse a strict subset of TOML into sections of key-value pairs.
pub fn parse_toml_subset(input: &str) -> Result<TomlDocument, ConfigError> {
    let mut doc: TomlDocument = BTreeMap::new();
    let mut current_section: Option<String> = None;

    let lines: Vec<&str> = input.lines().collect();
    let mut idx = 0;

    while idx < lines.len() {
        let line_no = idx + 1;
        let stripped = strip_comment(lines[idx]);
        let trimmed = stripped.trim();

        if trimmed.is_empty() {
            idx += 1;
            continue;
        }

        if trimmed.starts_with('[') {
            if !trimmed.ends_with(']') {
                return Err(ConfigError::at_line(line_no, "unterminated section header"));
            }
            let section_name = trimmed[1..trimmed.len() - 1].trim();
            if section_name.is_empty() || !is_valid_ident(section_name) {
                return Err(ConfigError::at_line(
                    line_no,
                    format!("invalid section name '{}'", section_name),
                ));
            }
            if doc.contains_key(section_name) {
                return Err(ConfigError::at_line(
                    line_no,
                    format!("duplicate section [{}]", section_name),
                ));
            }
            doc.insert(section_name.to_string(), BTreeMap::new());
            current_section = Some(section_name.to_string());
            idx += 1;
            continue;
        }

        let section = current_section
            .as_deref()
            .ok_or_else(|| ConfigError::at_line(line_no, "key-value pair before any section header"))?;

        let (key, raw_value) = trimmed
            .split_once('=')
            .ok_or_else(|| ConfigError::at_line(line_no, "expected 'key = value'"))?;
        let key = key.trim();
        if !is_valid_ident(key) {
            return Err(ConfigError::at_line(
                line_no,
                format!("invalid key '{}'", key),
            ));
        }

        let raw_value = raw_value.trim();
        if raw_value.is_empty() {
            return Err(ConfigError::at_line(line_no, "missing value after '='"));
        }

        let value = if raw_value.starts_with('[') {
            let mut buffer = raw_value.to_string();
            while !is_array_closed(&buffer) {
                idx += 1;
                if idx >= lines.len() {
                    return Err(ConfigError::at_line(line_no, "unterminated array"));
                }
                buffer.push('\n');
                buffer.push_str(strip_comment(lines[idx]));
            }
            parse_string_array(&buffer, line_no)?
        } else {
            parse_scalar(raw_value, line_no)?
        };

        let table = doc.get_mut(section).expect("section inserted when selected");
        if table.contains_key(key) {
            return Err(ConfigError::at_line(
                line_no,
                format!("duplicate key '{}' in section [{}]", key, section),
            ));
        }
        table.insert(key.to_string(), value);
        idx += 1;
    }

    Ok(doc)
}

fn is_valid_ident(s: &str) -> bool {
    !s.is_empty()
        && s.chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

fn strip_comment(line: &str) -> &str {
    let mut in_string = false;
    let mut escaped = false;
    for (idx, ch) in line.char_indices() {
        if in_string {
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_string = false;
            }
        } else if ch == '"' {
            in_string = true;
        } else if ch == '#' {
            return &line[..idx];
        }
    }
    line
}

fn is_array_closed(buffer: &str) -> bool {
    let mut in_string = false;
    let mut escaped = false;
    let mut depth: i32 = 0;
    for ch in buffer.chars() {
        if in_string {
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_string = false;
            }
        } else {
            match ch {
                '"' => in_string = true,
                '[' => depth += 1,
                ']' => {
                    depth -= 1;
                    if depth == 0 {
                        return true;
                    }
                }
                _ => {}
            }
        }
    }
    false
}

fn parse_scalar(raw: &str, line_no: usize) -> Result<TomlValue, ConfigError> {
    if raw.starts_with('"') {
        let (parsed, rest) = parse_quoted_string(raw, line_no)?;
        if !rest.trim().is_empty() {
            return Err(ConfigError::at_line(
                line_no,
                format!("unexpected trailing characters after string: '{}'", rest.trim()),
            ));
        }
        return Ok(TomlValue::String(parsed));
    }
    if raw == "true" {
        return Ok(TomlValue::Bool(true));
    }
    if raw == "false" {
        return Ok(TomlValue::Bool(false));
    }
    if let Ok(n) = raw.parse::<i64>() {
        return Ok(TomlValue::Integer(n));
    }
    Err(ConfigError::at_line(
        line_no,
        format!("unsupported value '{}'", raw),
    ))
}

fn parse_string_array(raw: &str, line_no: usize) -> Result<TomlValue, ConfigError> {
    let trimmed = raw.trim();
    if !trimmed.starts_with('[') || !trimmed.ends_with(']') {
        return Err(ConfigError::at_line(line_no, "malformed array"));
    }
    let mut rest = trimmed[1..trimmed.len() - 1].trim();
    let mut items = Vec::new();

    while !rest.is_empty() {
        let (item, after) = parse_quoted_string(rest, line_no)?;
        items.push(item);
        rest = after.trim();
        if rest.is_empty() {
            break;
        }
        if let Some(next) = rest.strip_prefix(',') {
            rest = next.trim();
        } else {
            return Err(ConfigError::at_line(
                line_no,
                "expected ',' between array elements",
            ));
        }
    }

    Ok(TomlValue::StringArray(items))
}

fn parse_quoted_string(input: &str, line_no: usize) -> Result<(String, &str), ConfigError> {
    let trimmed = input.trim_start();
    if !trimmed.starts_with('"') {
        return Err(ConfigError::at_line(line_no, "expected '\"' to start string"));
    }
    let mut out = String::new();
    let mut escaped = false;
    for (idx, ch) in trimmed[1..].char_indices() {
        if escaped {
            match ch {
                '"' => out.push('"'),
                '\\' => out.push('\\'),
                'n' => out.push('\n'),
                'r' => out.push('\r'),
                't' => out.push('\t'),
                other => {
                    return Err(ConfigError::at_line(
                        line_no,
                        format!("unsupported escape sequence '\\{}'", other),
                    ));
                }
            }
            escaped = false;
        } else if ch == '\\' {
            escaped = true;
        } else if ch == '"' {
            let rest = &trimmed[1 + idx + 1..];
            return Ok((out, rest));
        } else {
            out.push(ch);
        }
    }
    Err(ConfigError::at_line(line_no, "unterminated string literal"))
}
