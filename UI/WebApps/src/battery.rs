//! Battery policy model and helper to emit Ladybird configuration recommendations.

/// Power-saving policy knobs for a Ladybird web app.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatteryPolicy {
    pub idle_pause_timers: bool,
    pub block_autoplay_previews: bool,
    pub background_audio_only: bool,
    pub max_poll_interval_ms: u64,
    pub disable_background_script_when_idle: bool,
}

impl Default for BatteryPolicy {
    fn default() -> Self {
        Self {
            idle_pause_timers: true,
            block_autoplay_previews: true,
            background_audio_only: true,
            max_poll_interval_ms: 5000,
            disable_background_script_when_idle: true,
        }
    }
}

/// Recommended Ladybird runtime/content-script flags derived from a [`BatteryPolicy`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct BatteryRecommendations {
    pub ladybird_flags: Vec<String>,
    pub content_script_flags: Vec<String>,
}

impl BatteryPolicy {
    /// Produce Ladybird CLI/config recommendations and content-script toggles.
    pub fn recommendations(&self) -> BatteryRecommendations {
        let mut ladybird_flags = Vec::new();
        let mut content_script_flags = Vec::new();

        if self.idle_pause_timers {
            ladybird_flags.push("--throttle-idle-timers".to_string());
            content_script_flags.push("IDLE_PAUSE_TIMERS=1".to_string());
        } else {
            content_script_flags.push("IDLE_PAUSE_TIMERS=0".to_string());
        }

        if self.block_autoplay_previews {
            ladybird_flags.push("--block-autoplay-previews".to_string());
            content_script_flags.push("BLOCK_AUTOPLAY_PREVIEWS=1".to_string());
        } else {
            content_script_flags.push("BLOCK_AUTOPLAY_PREVIEWS=0".to_string());
        }

        if self.background_audio_only {
            ladybird_flags.push("--background-audio-only".to_string());
            content_script_flags.push("BACKGROUND_AUDIO_ONLY=1".to_string());
        } else {
            content_script_flags.push("BACKGROUND_AUDIO_ONLY=0".to_string());
        }

        if self.max_poll_interval_ms > 0 {
            ladybird_flags.push(format!("--max-poll-interval-ms={}", self.max_poll_interval_ms));
            content_script_flags.push(format!("MAX_POLL_INTERVAL_MS={}", self.max_poll_interval_ms));
        }

        if self.disable_background_script_when_idle {
            ladybird_flags.push("--suspend-idle-scripts".to_string());
            content_script_flags.push("DISABLE_BACKGROUND_SCRIPT_WHEN_IDLE=1".to_string());
        } else {
            content_script_flags.push("DISABLE_BACKGROUND_SCRIPT_WHEN_IDLE=0".to_string());
        }

        BatteryRecommendations {
            ladybird_flags,
            content_script_flags,
        }
    }

    /// Render a human-readable summary of the policy recommendations.
    pub fn format_recommendations(&self) -> String {
        let rec = self.recommendations();
        let mut out = String::new();
        out.push_str("# Ladybird battery flags\n");
        for flag in &rec.ladybird_flags {
            out.push_str(flag);
            out.push('\n');
        }
        out.push_str("\n# Content-script flags\n");
        for flag in &rec.content_script_flags {
            out.push_str(flag);
            out.push('\n');
        }
        out
    }
}
