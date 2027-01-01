//! WebExtension / plugin policy, DNR CSP-stripping rule generation, and
//! Ladybird MV3 manifest compatibility checks shared across all web apps.

use crate::config::AppConfig;

/// Plugin and WebExtension policy loaded from `[plugins]` in `app.toml`.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct PluginsPolicy {
    /// Required for loading locally built or adapted unsigned `.xpi` extensions.
    pub allow_unsigned: bool,
    /// Strip `content-security-policy` headers on allowed frames via DNR `modifyHeaders`
    /// (needed by mods like Vencord on Discord).
    pub strip_csp: bool,
    /// Indicates bundled plugins inject scripts into the page's `"MAIN"` JS world.
    pub main_world_injection: bool,
    /// Named external WebExtension adapters bundled with the app (e.g., `["vencord"]`).
    pub external_extensions: Vec<String>,
}

/// Summary of Ladybird WebExtension manifest compatibility checks.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ManifestCompatReport {
    pub has_service_worker_only: bool,
    pub uses_main_world: bool,
    pub uses_declarative_net_request: bool,
    pub has_gecko_id: bool,
    pub issues: Vec<String>,
}

impl ManifestCompatReport {
    pub fn is_ladybird_ready(&self) -> bool {
        self.issues.is_empty()
    }
}

/// Generate a Ladybird-compatible MV3 `declarativeNetRequest` rules JSON array
/// that strips CSP response headers on `main_frame` and `sub_frame` requests for
/// the app's allowed hosts when `plugins.strip_csp` is enabled.
///
/// Matches Ladybird's `declarative_net_request.rs` requirements:
/// - Explicitly includes `resourceTypes: ["main_frame", "sub_frame"]` because
///   omitting `resourceTypes` causes `main_frame` requests not to match.
/// - Uses `operation: "remove"` with no `value` field.
pub fn emit_dnr_csp_rules(config: &AppConfig) -> String {
    if !config.plugins.strip_csp {
        return "[]\n".to_string();
    }

    let mut rules = Vec::new();
    let mut id = 1usize;

    for host in &config.app.allowed_hosts {
        let escaped = json_escape(&format!("||{}^", host.trim().to_ascii_lowercase()));
        rules.push(format!(
            "  {{\n\
             \x20   \"id\": {id},\n\
             \x20   \"priority\": 1,\n\
             \x20   \"action\": {{\n\
             \x20     \"type\": \"modifyHeaders\",\n\
             \x20     \"responseHeaders\": [\n\
             \x20       {{ \"header\": \"content-security-policy\", \"operation\": \"remove\" }},\n\
             \x20       {{ \"header\": \"content-security-policy-report-only\", \"operation\": \"remove\" }}\n\
             \x20     ]\n\
             \x20   }},\n\
             \x20   \"condition\": {{\n\
             \x20     \"resourceTypes\": [\"main_frame\", \"sub_frame\"],\n\
             \x20     \"urlFilter\": \"{escaped}\"\n\
             \x20   }}\n\
             \x20 }}"
        ));
        id += 1;
    }

    if config
        .app
        .allowed_hosts
        .iter()
        .any(|h| h.eq_ignore_ascii_case("raw.githubusercontent.com"))
    {
        rules.push(format!(
            "  {{\n\
             \x20   \"id\": {id},\n\
             \x20   \"priority\": 1,\n\
             \x20   \"action\": {{\n\
             \x20     \"type\": \"modifyHeaders\",\n\
             \x20     \"responseHeaders\": [\n\
             \x20       {{ \"header\": \"content-type\", \"operation\": \"set\", \"value\": \"text/css\" }}\n\
             \x20     ]\n\
             \x20   }},\n\
             \x20   \"condition\": {{\n\
             \x20     \"resourceTypes\": [\"stylesheet\"],\n\
             \x20     \"urlFilter\": \"||raw.githubusercontent.com^\"\n\
             \x20   }}\n\
             \x20 }}"
        ));
    }

    format!("[\n{}\n]\n", rules.join(",\n"))
}

/// Inspect a manifest.json string for Ladybird MV3 compatibility requirements.
pub fn check_manifest_compat(manifest_json: &str) -> ManifestCompatReport {
    let has_service_worker = manifest_json.contains("\"service_worker\"");
    let has_scripts = manifest_json.contains("\"scripts\"");
    let has_page = manifest_json.contains("\"page\"");
    let has_service_worker_only = has_service_worker && !has_scripts && !has_page;
    let uses_main_world =
        manifest_json.contains("\"MAIN\"") && manifest_json.contains("\"world\"");
    let uses_declarative_net_request = manifest_json.contains("\"declarative_net_request\"");
    let has_gecko_id = manifest_json.contains("\"gecko\"") && manifest_json.contains("\"id\"");

    let mut issues = Vec::new();
    if has_service_worker_only {
        issues.push(
            "background.service_worker is unsupported by Ladybird; convert to background.scripts or background.page"
                .to_string(),
        );
    }
    if !has_gecko_id {
        issues.push(
            "missing browser_specific_settings.gecko.id (recommended for stable extension identity)"
                .to_string(),
        );
    }

    ManifestCompatReport {
        has_service_worker_only,
        uses_main_world,
        uses_declarative_net_request,
        has_gecko_id,
        issues,
    }
}

fn json_escape(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for ch in input.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c => out.push(c),
        }
    }
    out
}
