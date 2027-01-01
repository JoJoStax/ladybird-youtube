//! Pure-Rust URL allowlist guard matching the semantics of `YouTubeGuard.kt`.
//!
//! Allows:
//! - `about:blank` (after trimming whitespace)
//! - `http` and `https` URLs whose normalized host matches an allowed host verbatim
//!   or as a dot-bounded subdomain (unless listed in `exact_only_hosts`).
//!
//! Blocks everything else, including `javascript:`, `file:`, `data:`, `intent:`,
//! malformed URLs, empty hosts, and suffix spoofs like `youtube.com.evil.com` or
//! `notyoutube.com`.

use std::collections::BTreeSet;

use crate::config::AppConfig;

/// Host-allowlist navigation guard for a Ladybird web app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UrlGuard {
    allowed_hosts: BTreeSet<String>,
    exact_only_hosts: BTreeSet<String>,
}

impl UrlGuard {
    /// Construct a guard from an `allowed_hosts` list (all allowing subdomains).
    pub fn new<I, S>(allowed_hosts: I) -> Self
    where
        I: IntoIterator<Item = S>,
        S: AsRef<str>,
    {
        Self::with_exact_only(allowed_hosts, std::iter::empty::<&str>())
    }

    /// Construct a guard with an optional subset of hosts restricted to exact matches only.
    pub fn with_exact_only<I1, S1, I2, S2>(allowed_hosts: I1, exact_only_hosts: I2) -> Self
    where
        I1: IntoIterator<Item = S1>,
        S1: AsRef<str>,
        I2: IntoIterator<Item = S2>,
        S2: AsRef<str>,
    {
        let normalize = |s: &str| s.trim().trim_end_matches('.').to_ascii_lowercase();
        let allowed = allowed_hosts
            .into_iter()
            .map(|h| normalize(h.as_ref()))
            .filter(|h| !h.is_empty())
            .collect();
        let exact = exact_only_hosts
            .into_iter()
            .map(|h| normalize(h.as_ref()))
            .filter(|h| !h.is_empty())
            .collect();
        Self {
            allowed_hosts: allowed,
            exact_only_hosts: exact,
        }
    }

    /// Build a guard directly from an [`AppConfig`].
    pub fn from_config(config: &AppConfig) -> Self {
        Self::with_exact_only(&config.app.allowed_hosts, &config.app.exact_only_hosts)
    }

    /// Returns `true` if `url` is permitted for top-level navigation.
    pub fn is_allowed_url(&self, url: &str) -> bool {
        let trimmed = url.trim();
        if trimmed == "about:blank" {
            return true;
        }
        if trimmed.is_empty() {
            return false;
        }
        if trimmed.chars().any(|c| c.is_control() || c.is_whitespace()) {
            return false;
        }

        let Some((scheme, rest)) = trimmed.split_once("://") else {
            return false;
        };
        let scheme_lower = scheme.to_ascii_lowercase();
        if scheme_lower != "http" && scheme_lower != "https" {
            return false;
        }

        let Some(host) = extract_host(rest) else {
            return false;
        };
        if host.is_empty() {
            return false;
        }

        self.is_host_allowed(&host)
    }

    /// Returns `true` if a normalized host is allowed verbatim or as a subdomain.
    pub fn is_host_allowed(&self, raw_host: &str) -> bool {
        let host = raw_host.trim().trim_end_matches('.').to_ascii_lowercase();
        if host.is_empty() {
            return false;
        }
        if self.allowed_hosts.contains(&host) {
            return true;
        }
        for allowed in &self.allowed_hosts {
            if self.exact_only_hosts.contains(allowed) {
                continue;
            }
            if let Some(prefix) = host.strip_suffix(allowed.as_str()) {
                if prefix.ends_with('.') && prefix.len() > 1 {
                    return true;
                }
            }
        }
        false
    }
}

fn extract_host(after_scheme: &str) -> Option<String> {
    // Authority ends at the first '/', '?', or '#'.
    let authority_end = after_scheme
        .find(|c| matches!(c, '/' | '?' | '#'))
        .unwrap_or(after_scheme.len());
    let authority = &after_scheme[..authority_end];
    if authority.is_empty() {
        return None;
    }

    // Strip optional userinfo ("user:pass@host").
    let host_port = match authority.rsplit_once('@') {
        Some((_, hp)) => hp,
        None => authority,
    };
    if host_port.is_empty() {
        return None;
    }

    // Reject IPv6 literals or unbracketed junk gracefully for domain allowlists.
    let host = if host_port.starts_with('[') {
        return None;
    } else {
        match host_port.split_once(':') {
            Some((h, port)) => {
                if !port.is_empty() && !port.chars().all(|c| c.is_ascii_digit()) {
                    return None;
                }
                h
            }
            None => host_port,
        }
    };

    let normalized = host.trim_end_matches('.').to_ascii_lowercase();
    if normalized.is_empty()
        || !normalized
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '.' || c == '-')
    {
        return None;
    }
    Some(normalized)
}
