//! Per-app isolation model built on a shared Ladybird runtime.
//!
//! Instead of shipping a separate browser + Node runtime per app (like Electron),
//! every Ladybird web app shares one engine installation, read-only assets, and
//! shader/font pool while keeping strict per-app identity, storage, cookies, cache,
//! permissions, URL allowlist, and single-instance locking.

use std::fmt;
use std::path::{Path, PathBuf};

use crate::config::AppConfig;

/// How an app attaches to the shared Ladybird runtime.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RuntimeSharingMode {
    /// Default: one shared engine daemon serves lightweight isolated app windows.
    SharedEngineDaemon,
    /// Lowest RAM: app windows share one host process with strict storage partitioning.
    SharedHostProcess,
    /// Strongest OS boundary: dedicated process per app, still sharing read-only engine files.
    DedicatedProcess,
}

impl Default for RuntimeSharingMode {
    fn default() -> Self {
        Self::SharedEngineDaemon
    }
}

impl RuntimeSharingMode {
    /// Parse from the string representation used in `app.toml`.
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "shared_engine_daemon" | "shared-engine-daemon" => Some(Self::SharedEngineDaemon),
            "shared_host_process" | "shared-host-process" => Some(Self::SharedHostProcess),
            "dedicated_process" | "dedicated-process" => Some(Self::DedicatedProcess),
            _ => None,
        }
    }

    /// Canonical snake_case identifier used in `app.toml` and CLI output.
    pub fn as_str(self) -> &'static str {
        match self {
            Self::SharedEngineDaemon => "shared_engine_daemon",
            Self::SharedHostProcess => "shared_host_process",
            Self::DedicatedProcess => "dedicated_process",
        }
    }

    /// Compact integer code exposed across the C-ABI boundary.
    pub fn ffi_code(self) -> i32 {
        match self {
            Self::SharedEngineDaemon => 0,
            Self::SharedHostProcess => 1,
            Self::DedicatedProcess => 2,
        }
    }
}

impl fmt::Display for RuntimeSharingMode {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// Isolation settings loaded from `[isolation]` in `app.toml`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IsolationPolicy {
    pub runtime_mode: RuntimeSharingMode,
    pub separate_profile: bool,
    pub separate_cookies: bool,
    pub separate_cache: bool,
    pub single_instance: bool,
    pub share_engine_assets: bool,
    pub app_id_override: Option<String>,
}

impl Default for IsolationPolicy {
    fn default() -> Self {
        Self {
            runtime_mode: RuntimeSharingMode::SharedEngineDaemon,
            separate_profile: true,
            separate_cookies: true,
            separate_cache: true,
            single_instance: true,
            share_engine_assets: true,
            app_id_override: None,
        }
    }
}

impl IsolationPolicy {
    /// Resolve the OS-level reverse-DNS application identity for window/task isolation.
    pub fn app_identity(&self, app_id: &str) -> String {
        match &self.app_id_override {
            Some(custom) if !custom.trim().is_empty() => custom.trim().to_string(),
            _ => format!("org.ladybird.webapp.{}", app_id),
        }
    }
}

/// Concrete filesystem and IPC paths computed for an isolated app instance.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct IsolationPaths {
    pub app_identity: String,
    pub shared_runtime_dir: PathBuf,
    pub app_data_dir: PathBuf,
    pub profile_dir: PathBuf,
    pub cache_dir: PathBuf,
    pub instance_lock_path: PathBuf,
    pub ipc_socket_path: Option<PathBuf>,
}

impl IsolationPaths {
    /// Compute shared-engine and per-app isolated paths under explicit roots.
    pub fn for_app(
        config: &AppConfig,
        data_root: impl AsRef<Path>,
        runtime_root: impl AsRef<Path>,
    ) -> Self {
        let base = data_root.as_ref().join("ladybird-webapp");
        let rt_base = runtime_root.as_ref().join("ladybird-webapp");
        let shared_runtime_dir = base.join("runtime");
        let app_data_dir = base.join("apps").join(&config.app.id);
        let profile_dir = if config.isolation.separate_profile {
            app_data_dir.join("profile")
        } else {
            base.join("shared-profile")
        };
        let cache_dir = if config.isolation.separate_cache {
            app_data_dir.join("cache")
        } else {
            base.join("shared-cache")
        };
        let instance_lock_path = rt_base.join(format!("{}.lock", config.app.id));
        let ipc_socket_path = match config.isolation.runtime_mode {
            RuntimeSharingMode::SharedEngineDaemon => Some(rt_base.join("engine.sock")),
            RuntimeSharingMode::SharedHostProcess | RuntimeSharingMode::DedicatedProcess => None,
        };

        Self {
            app_identity: config.isolation.app_identity(&config.app.id),
            shared_runtime_dir,
            app_data_dir,
            profile_dir,
            cache_dir,
            instance_lock_path,
            ipc_socket_path,
        }
    }

    /// Resolve paths using standard XDG / platform environment defaults.
    pub fn from_env(config: &AppConfig) -> Self {
        let data_root = std::env::var_os("XDG_DATA_HOME")
            .map(PathBuf::from)
            .or_else(|| {
                std::env::var_os("HOME").map(|home| PathBuf::from(home).join(".local/share"))
            })
            .unwrap_or_else(|| PathBuf::from(".ladybird-data"));

        let runtime_root = std::env::var_os("XDG_RUNTIME_DIR")
            .map(PathBuf::from)
            .unwrap_or_else(std::env::temp_dir);

        Self::for_app(config, data_root, runtime_root)
    }

    /// Format a human-readable summary of the app's isolation boundary.
    pub fn format_summary(&self, config: &AppConfig) -> String {
        let iso = &config.isolation;
        let ipc = match &self.ipc_socket_path {
            Some(path) => path.display().to_string(),
            None => "(direct / no daemon socket)".to_string(),
        };
        format!(
            "Isolation for {} ({})\n\
             APP_IDENTITY:        {}\n\
             RUNTIME_MODE:        {}\n\
             SHARE_ENGINE_ASSETS: {}\n\
             SEPARATE_PROFILE:    {}\n\
             SEPARATE_COOKIES:    {}\n\
             SEPARATE_CACHE:      {}\n\
             SINGLE_INSTANCE:     {}\n\
             SHARED_RUNTIME_DIR:  {}\n\
             APP_DATA_DIR:        {}\n\
             PROFILE_DIR:         {}\n\
             CACHE_DIR:           {}\n\
             INSTANCE_LOCK:       {}\n\
             IPC_SOCKET:          {}\n",
            config.app.name,
            config.app.id,
            self.app_identity,
            iso.runtime_mode,
            iso.share_engine_assets,
            iso.separate_profile,
            iso.separate_cookies,
            iso.separate_cache,
            iso.single_instance,
            self.shared_runtime_dir.display(),
            self.app_data_dir.display(),
            self.profile_dir.display(),
            self.cache_dir.display(),
            self.instance_lock_path.display(),
            ipc,
        )
    }
}

/// Generate a Linux `.desktop` launcher so the OS treats the app as its own standalone
/// application window/dock entry backed by the single shared Ladybird runtime.
pub fn format_desktop_entry(config: &AppConfig) -> String {
    let identity = config.isolation.app_identity(&config.app.id);
    let paths = IsolationPaths::from_env(config);
    format!(
        "[Desktop Entry]\n\
         Type=Application\n\
         Name={name}\n\
         Comment=Isolated Ladybird WebApp ({id})\n\
         Exec=ladybird-webapp --app {id} --runtime-mode {mode} --profile {profile}\n\
         Icon={identity}\n\
         Terminal=false\n\
         Categories=Network;WebBrowser;\n\
         StartupWMClass={identity}\n\
         X-Ladybird-Shared-Runtime=true\n\
         X-Ladybird-Single-Instance={single}\n",
        name = config.app.name,
        id = config.app.id,
        mode = config.isolation.runtime_mode,
        profile = paths.profile_dir.display(),
        identity = identity,
        single = config.isolation.single_instance,
    )
}
