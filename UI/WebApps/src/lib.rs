//! Standalone, zero-dependency multi-app configuration and guard library for Ladybird.

pub mod battery;
pub mod builder;
pub mod config;
pub mod ffi;
pub mod guard;
pub mod isolation;
pub mod plugins;

#[cfg(test)]
mod tests {
    use std::ffi::{CStr, CString};
    use std::path::PathBuf;

    use crate::battery::BatteryPolicy;
    use crate::builder::{
        build_target_matrix, discover_apps, emit_filters, format_target_matrix,
        generate_content_script_skeleton, load_app, ALL_TARGETS,
    };
    use crate::config::AppConfig;
    use crate::ffi::{
        lb_webapp_app_identity_ptr, lb_webapp_free, lb_webapp_from_file, lb_webapp_is_url_allowed,
        lb_webapp_name_ptr, lb_webapp_runtime_mode,
    };
    use crate::guard::UrlGuard;
    use crate::isolation::{format_desktop_entry, IsolationPaths, RuntimeSharingMode};
    use crate::plugins::{check_manifest_compat, emit_dnr_csp_rules};

    fn apps_dir() -> PathBuf {
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("apps")
    }

    #[test]
    fn parse_youtube_app_toml() {
        let app = load_app(apps_dir(), "youtube").expect("youtube app.toml should parse");
        let cfg = &app.config;
        assert_eq!(cfg.app.id, "youtube");
        assert_eq!(cfg.app.name, "YouTube");
        assert_eq!(cfg.app.home_url, "https://m.youtube.com");
        assert!(cfg.features.adblock);
        assert!(cfg.features.background_play);
        assert!(cfg.features.pip);
        assert!(!cfg.features.webrtc);
        assert_eq!(
            cfg.features.extra_flags,
            vec!["hide_shorts", "pc_mobile_adapter"]
        );
        assert_eq!(
            cfg.features.strip_unused_helpers,
            vec!["webrtc", "camera", "screen"]
        );
        assert!(cfg.filters.enabled);
        assert_eq!(cfg.filters.rules.len(), 5);
    }

    #[test]
    fn parse_discord_app_toml() {
        let app = load_app(apps_dir(), "discord").expect("discord app.toml should parse");
        let cfg = &app.config;
        assert_eq!(cfg.app.id, "discord");
        assert_eq!(cfg.app.home_url, "https://discord.com/app");
        assert!(cfg.features.webrtc);
        assert_eq!(cfg.features.extra_flags, vec!["vencord"]);
        assert!(cfg.features.strip_unused_helpers.is_empty());
        assert!(!cfg.battery.background_audio_only);
        assert_eq!(cfg.battery.max_poll_interval_ms, 10000);
    }

    #[test]
    fn parser_rejects_webrtc_conflict() {
        let toml = r#"
[app]
id = "bad"
name = "Bad"
home_url = "https://example.com"
allowed_hosts = ["example.com"]

[features]
webrtc = true
strip_unused_helpers = ["webrtc"]
"#;
        let err = AppConfig::parse(toml).expect_err("conflicting webrtc config must fail");
        assert!(err.message.contains("webrtc"));
    }

    #[test]
    fn parser_handles_comments_and_rejects_unknown_section() {
        let toml = r#"
# Top comment
[unknown]
foo = "bar"
"#;
        assert!(AppConfig::parse(toml).is_err());
    }

    #[test]
    fn youtube_url_guard_semantics() {
        let cfg = load_app(apps_dir(), "youtube").unwrap().config;
        let guard = UrlGuard::from_config(&cfg);

        // Allowed
        assert!(guard.is_allowed_url("about:blank"));
        assert!(guard.is_allowed_url("  about:blank  "));
        assert!(guard.is_allowed_url("https://m.youtube.com/watch?v=dQw4w9WgXcQ"));
        assert!(guard.is_allowed_url("https://youtube.com/"));
        assert!(guard.is_allowed_url("http://www.youtube.com."));
        assert!(guard.is_allowed_url("https://youtu.be/abc123"));
        assert!(guard.is_allowed_url("https://accounts.google.com/ServiceLogin"));
        assert!(guard.is_allowed_url("https://rr1---sn.googlevideo.com/videoplayback"));
        assert!(guard.is_allowed_url("https://i.ytimg.com/vi/abc/hqdefault.jpg"));

        // Blocked
        assert!(!guard.is_allowed_url(""));
        assert!(!guard.is_allowed_url("javascript:alert(1)"));
        assert!(!guard.is_allowed_url("file:///etc/passwd"));
        assert!(!guard.is_allowed_url("data:text/html,hi"));
        assert!(!guard.is_allowed_url("intent://youtube.com#Intent;end"));
        assert!(!guard.is_allowed_url("https://youtube.com.evil.com/"));
        assert!(!guard.is_allowed_url("https://notyoutube.com/"));
        assert!(!guard.is_allowed_url("https://sub.youtu.be/abc"));
        assert!(!guard.is_allowed_url("https://evil.accounts.google.com/"));
    }

    #[test]
    fn discord_url_guard_semantics() {
        let cfg = load_app(apps_dir(), "discord").unwrap().config;
        let guard = UrlGuard::from_config(&cfg);

        assert!(guard.is_allowed_url("https://discord.com/app"));
        assert!(guard.is_allowed_url("https://canary.discord.com/channels/@me"));
        assert!(guard.is_allowed_url("https://cdn.discordapp.com/avatars/1/2.png"));
        assert!(guard.is_allowed_url("https://discord.gg/ladybird"));
        assert!(guard.is_allowed_url("https://us-east.discord.media/"));
        assert!(guard.is_allowed_url("https://newassets.hcaptcha.com/captcha/v1/"));

        assert!(!guard.is_allowed_url("https://discord.com.phish.test/"));
        assert!(!guard.is_allowed_url("https://m.youtube.com/"));
        assert!(!guard.is_allowed_url("javascript:void(0)"));
    }

    #[test]
    fn battery_policy_recommendations() {
        let policy = BatteryPolicy::default();
        let rec = policy.recommendations();
        assert!(rec.ladybird_flags.contains(&"--throttle-idle-timers".to_string()));
        assert!(rec.ladybird_flags.contains(&"--block-autoplay-previews".to_string()));
        assert!(rec.ladybird_flags.contains(&"--background-audio-only".to_string()));
        assert!(rec.ladybird_flags.contains(&"--max-poll-interval-ms=5000".to_string()));
        assert!(rec.ladybird_flags.contains(&"--suspend-idle-scripts".to_string()));

        let text = policy.format_recommendations();
        assert!(text.contains("IDLE_PAUSE_TIMERS=1"));
        assert!(text.contains("MAX_POLL_INTERVAL_MS=5000"));
    }

    #[test]
    fn builder_discovery_filters_script_and_targets() {
        let apps = discover_apps(apps_dir()).expect("should discover apps");
        let names: Vec<&str> = apps.iter().map(|a| a.name.as_str()).collect();
        assert_eq!(names, vec!["discord", "youtube"]);

        let yt = apps.iter().find(|a| a.name == "youtube").unwrap();
        let filters = emit_filters(&yt.config);
        assert!(filters.contains("||doubleclick.net^"));
        assert!(filters.contains("||youtube.com/api/stats/ads"));

        let script = generate_content_script_skeleton(&yt.config);
        assert!(script.contains("const APP_ID = \"youtube\";"));
        assert!(script.contains("const EXTRA_FLAGS = [\"hide_shorts\", \"pc_mobile_adapter\"];"));
        assert!(script.contains("const WEBRTC = false;"));
        assert!(script.contains("const IDLE_PAUSE_TIMERS = true;"));

        let discord = apps.iter().find(|a| a.name == "discord").unwrap();
        let discord_script = generate_content_script_skeleton(&discord.config);
        assert!(discord_script.contains("const EXTRA_FLAGS = [\"vencord\"];"));

        let matrix = build_target_matrix(&yt.config);
        assert_eq!(matrix.len(), ALL_TARGETS.len());
        assert!(matrix.iter().all(|row| row.enabled));

        let table = format_target_matrix(&yt.config);
        assert!(table.contains("android-arm64"));
        assert!(table.contains("windows-x64"));
        assert!(table.contains("webrtc,camera,screen"));
    }

    #[test]
    fn isolation_paths_share_runtime_but_isolate_apps() {
        let yt = load_app(apps_dir(), "youtube").unwrap().config;
        let discord = load_app(apps_dir(), "discord").unwrap().config;

        assert_eq!(yt.isolation.runtime_mode, RuntimeSharingMode::SharedEngineDaemon);
        assert_eq!(
            yt.isolation.app_identity(&yt.app.id),
            "org.serenityos.ladybird.youtube"
        );
        assert_eq!(
            discord.isolation.app_identity(&discord.app.id),
            "org.ladybird.webapp.discord"
        );

        let yt_paths = IsolationPaths::for_app(&yt, "/data", "/run");
        let dc_paths = IsolationPaths::for_app(&discord, "/data", "/run");

        // Shared engine runtime & daemon socket
        assert_eq!(yt_paths.shared_runtime_dir, dc_paths.shared_runtime_dir);
        assert_eq!(yt_paths.ipc_socket_path, dc_paths.ipc_socket_path);
        assert_eq!(
            yt_paths.ipc_socket_path.as_deref(),
            Some(std::path::Path::new("/run/ladybird-webapp/engine.sock"))
        );

        // Strictly isolated per-app data, cookies/profile, cache, and single-instance lock
        assert_ne!(yt_paths.app_data_dir, dc_paths.app_data_dir);
        assert_ne!(yt_paths.profile_dir, dc_paths.profile_dir);
        assert_ne!(yt_paths.cache_dir, dc_paths.cache_dir);
        assert_ne!(yt_paths.instance_lock_path, dc_paths.instance_lock_path);

        let summary = yt_paths.format_summary(&yt);
        assert!(summary.contains("RUNTIME_MODE:        shared_engine_daemon"));
        assert!(summary.contains("org.serenityos.ladybird.youtube"));

        let desktop = format_desktop_entry(&discord);
        assert!(desktop.contains("StartupWMClass=org.ladybird.webapp.discord"));
        assert!(desktop.contains("X-Ladybird-Shared-Runtime=true"));
        assert!(desktop.contains("--runtime-mode shared_engine_daemon"));
    }

    #[test]
    fn parser_rejects_invalid_isolation_settings() {
        let bad_cookies = r#"
[app]
id = "badiso"
name = "BadIso"
home_url = "https://example.com"
allowed_hosts = ["example.com"]

[isolation]
separate_profile = false
separate_cookies = true
"#;
        let err = AppConfig::parse(bad_cookies).expect_err("cookies require separate profile");
        assert!(err.message.contains("separate_cookies"));

        let bad_mode = r#"
[app]
id = "badmode"
name = "BadMode"
home_url = "https://example.com"
allowed_hosts = ["example.com"]

[isolation]
runtime_mode = "fifty_chromes"
"#;
        let err = AppConfig::parse(bad_mode).expect_err("unknown runtime_mode must fail");
        assert!(err.message.contains("runtime_mode"));
    }

    #[test]
    fn plugins_dnr_and_manifest_compat_checks() {
        let discord = load_app(apps_dir(), "discord").unwrap().config;
        assert!(discord.plugins.allow_unsigned);
        assert!(discord.plugins.strip_csp);
        assert!(discord.plugins.main_world_injection);
        assert_eq!(discord.plugins.external_extensions, vec!["vencord"]);

        let dnr = emit_dnr_csp_rules(&discord);
        assert!(dnr.contains("\"type\": \"modifyHeaders\""));
        assert!(dnr.contains("\"content-security-policy\""));
        assert!(dnr.contains("\"content-security-policy-report-only\""));
        assert!(dnr.contains("\"resourceTypes\": [\"main_frame\", \"sub_frame\"]"));
        assert!(dnr.contains("\"urlFilter\": \"||discord.com^\""));
        assert!(dnr.contains("\"urlFilter\": \"||raw.githubusercontent.com^\""));
        assert!(dnr.contains("\"value\": \"text/css\""));

        let yt = load_app(apps_dir(), "youtube").unwrap().config;
        assert!(yt.plugins.allow_unsigned);
        assert!(!yt.plugins.strip_csp);
        assert_eq!(emit_dnr_csp_rules(&yt), "[]\n");

        let bad_manifest = r#"{"manifest_version":3,"background":{"service_worker":"service-worker.js"},"content_scripts":[{"world":"MAIN"}]}"#;
        let report = check_manifest_compat(bad_manifest);
        assert!(report.has_service_worker_only);
        assert!(report.uses_main_world);
        assert!(!report.has_gecko_id);
        assert!(!report.is_ladybird_ready());

        let adapted = r#"{"manifest_version":3,"browser_specific_settings":{"gecko":{"id":"vencord-ladybird@vendicated.dev"}},"background":{"scripts":["service-worker.js"]},"declarative_net_request":{},"content_scripts":[{"world":"MAIN"}]}"#;
        let ok_report = check_manifest_compat(adapted);
        assert!(!ok_report.has_service_worker_only);
        assert!(ok_report.uses_main_world);
        assert!(ok_report.uses_declarative_net_request);
        assert!(ok_report.has_gecko_id);
        assert!(ok_report.is_ladybird_ready());
    }

    #[test]
    fn ffi_null_checks_and_roundtrip() {
        unsafe {
            assert!(lb_webapp_from_file(std::ptr::null()).is_null());
            assert!(lb_webapp_name_ptr(std::ptr::null()).is_null());
            assert!(lb_webapp_app_identity_ptr(std::ptr::null()).is_null());
            assert_eq!(lb_webapp_runtime_mode(std::ptr::null()), -1);
            assert_eq!(lb_webapp_is_url_allowed(std::ptr::null(), std::ptr::null()), 0);
            lb_webapp_free(std::ptr::null_mut());

            let path = apps_dir().join("youtube").join("app.toml");
            let c_path = CString::new(path.to_str().unwrap()).unwrap();
            let handle = lb_webapp_from_file(c_path.as_ptr());
            assert!(!handle.is_null());

            let name = CStr::from_ptr(lb_webapp_name_ptr(handle)).to_str().unwrap();
            assert_eq!(name, "YouTube");

            let identity = CStr::from_ptr(lb_webapp_app_identity_ptr(handle))
                .to_str()
                .unwrap();
            assert_eq!(identity, "org.serenityos.ladybird.youtube");
            assert_eq!(lb_webapp_runtime_mode(handle), 0);

            let ok_url = CString::new("https://m.youtube.com/watch?v=123").unwrap();
            let bad_url = CString::new("https://youtube.com.evil.com/").unwrap();
            assert_eq!(lb_webapp_is_url_allowed(handle, ok_url.as_ptr()), 1);
            assert_eq!(lb_webapp_is_url_allowed(handle, bad_url.as_ptr()), 0);
            assert_eq!(lb_webapp_is_url_allowed(handle, std::ptr::null()), 0);

            lb_webapp_free(handle);
        }
    }
}
