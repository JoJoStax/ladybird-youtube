//! CLI entry point for `lb-webapp-builder`.

use std::env;
use std::path::PathBuf;
use std::process::ExitCode;

use ladybird_webapps::builder::{discover_apps, emit_filters, format_target_matrix, load_app};
use ladybird_webapps::guard::UrlGuard;
use ladybird_webapps::isolation::{format_desktop_entry, IsolationPaths};
use ladybird_webapps::plugins::emit_dnr_csp_rules;

fn apps_dir() -> PathBuf {
    if let Ok(custom) = env::var("LB_WEBAPPS_DIR") {
        return PathBuf::from(custom);
    }
    let cwd_apps = PathBuf::from("apps");
    if cwd_apps.is_dir() {
        return cwd_apps;
    }
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("apps")
}

fn print_usage() {
    eprintln!("Usage: lb-webapp-builder <command> [args]");
    eprintln!("Commands:");
    eprintln!("  list                     List discovered web apps");
    eprintln!("  validate <app>           Validate apps/<app>/app.toml");
    eprintln!("  emit-filters <app>       Print content filter rules for <app>");
    eprintln!("  emit-dnr <app>           Print Ladybird DNR CSP-stripping JSON rules for <app>");
    eprintln!("  emit-engine-config <app> Print Ladybird EngineSettings & RAM budget JSON for <app>");
    eprintln!("  targets <app>            Print build target matrix for <app>");
    eprintln!("  isolation <app>          Print shared-runtime isolation layout for <app>");
    eprintln!("  desktop-entry <app>      Print Linux .desktop launcher for <app>");
    eprintln!("  check-url <app> <url>    Check whether <url> is allowed by <app>'s guard");
}

fn main() -> ExitCode {
    let args: Vec<String> = env::args().skip(1).collect();
    if args.is_empty() {
        print_usage();
        return ExitCode::FAILURE;
    }

    let dir = apps_dir();
    match args[0].as_str() {
        "list" => match discover_apps(&dir) {
            Ok(apps) => {
                for app in apps {
                    println!(
                        "{}\t{}\t{}",
                        app.name, app.config.app.name, app.config.app.home_url
                    );
                }
                ExitCode::SUCCESS
            }
            Err(err) => {
                eprintln!("error: {}", err);
                ExitCode::FAILURE
            }
        },
        "validate" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    println!(
                        "OK: {} ({}) at {}",
                        app.config.app.name,
                        app.config.app.id,
                        app.manifest_path.display()
                    );
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "emit-filters" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    print!("{}", emit_filters(&app.config));
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "emit-dnr" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    print!("{}", emit_dnr_csp_rules(&app.config));
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "emit-engine-config" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    print!(
                        "{}",
                        app.config
                            .battery
                            .to_engine_config_json(app.config.features.adblock)
                    );
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "targets" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    print!("{}", format_target_matrix(&app.config));
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "isolation" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    let paths = IsolationPaths::from_env(&app.config);
                    print!("{}", paths.format_summary(&app.config));
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "desktop-entry" => {
            let Some(app_name) = args.get(1) else {
                eprintln!("error: missing <app> argument");
                print_usage();
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    print!("{}", format_desktop_entry(&app.config));
                    ExitCode::SUCCESS
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        "check-url" => {
            let (Some(app_name), Some(url)) = (args.get(1), args.get(2)) else {
                eprintln!("error: usage: check-url <app> <url>");
                return ExitCode::FAILURE;
            };
            match load_app(&dir, app_name) {
                Ok(app) => {
                    let guard = UrlGuard::from_config(&app.config);
                    if guard.is_allowed_url(url) {
                        println!("ALLOWED: {}", url);
                        ExitCode::SUCCESS
                    } else {
                        println!("BLOCKED: {}", url);
                        ExitCode::from(2)
                    }
                }
                Err(err) => {
                    eprintln!("error: {}", err);
                    ExitCode::FAILURE
                }
            }
        }
        other => {
            eprintln!("error: unknown command '{}'", other);
            print_usage();
            ExitCode::FAILURE
        }
    }
}
