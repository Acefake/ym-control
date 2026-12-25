use std::net::SocketAddr;

use clap::Parser;
use tokio::sync::watch;
use tracing::{info, warn};
use tracing_subscriber::EnvFilter;
use ym_core::{
    check_for_update, cleanup_old_binary, perform_self_update, HostConfig, HostEngine,
    DEFAULT_UPDATE_MANIFEST_URL,
};
use ym_protocol::{format_device_id, generate_device_id, generate_password, normalize_device_id};

#[derive(Parser, Debug)]
#[command(
    name = "ym-host",
    version,
    about = "ym-control controlled host agent (screen capture + encrypted streaming + input injection)"
)]
struct Args {
    /// Signaling/relay server WebSocket URL
    #[arg(
        long,
        env = "YM_SERVER_URL",
        default_value = "ws://127.0.0.1:21115/ws"
    )]
    server: String,

    /// Optional UDP rendezvous server address (e.g. 127.0.0.1:21116)
    #[arg(long, env = "YM_UDP_SERVER")]
    udp_server: Option<SocketAddr>,

    /// Device ID (auto-generated 9-digit numeric ID if omitted)
    #[arg(long, env = "YM_DEVICE_ID")]
    device_id: Option<String>,

    /// Access password (auto-generated 6-char password if omitted)
    #[arg(long, env = "YM_PASSWORD")]
    password: Option<String>,

    /// Display name advertised to viewers
    #[arg(long, env = "YM_HOST_NAME")]
    name: Option<String>,

    /// Maximum streaming FPS (1-60)
    #[arg(long, default_value_t = 30)]
    fps: u8,

    /// JPEG quality (10-100)
    #[arg(long, default_value_t = 70)]
    quality: u8,

    /// Force interactive synthetic virtual display (useful for headless servers and demos)
    #[arg(long, default_value_t = false)]
    virtual_display: bool,

    /// Virtual display width when --virtual-display is active
    #[arg(long, default_value_t = 1280)]
    virtual_width: u16,

    /// Virtual display height when --virtual-display is active
    #[arg(long, default_value_t = 720)]
    virtual_height: u16,

    /// Update manifest URL (latest.json)
    #[arg(
        long,
        env = "YM_UPDATE_URL",
        default_value = DEFAULT_UPDATE_MANIFEST_URL
    )]
    update_url: String,

    /// Check for a newer version and exit
    #[arg(long, default_value_t = false)]
    check_update: bool,

    /// Download, verify SHA-256, apply latest update, and exit
    #[arg(long, default_value_t = false)]
    self_update: bool,

    /// Automatically update and restart if a newer release is available on startup
    #[arg(long, default_value_t = false)]
    auto_update: bool,

    /// Disable the non-blocking startup update check notice
    #[arg(long, default_value_t = false)]
    no_update_check: bool,
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    cleanup_old_binary();

    tracing_subscriber::fmt()
        .with_ansi(false)
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .init();

    let args = Args::parse();
    let current_version = env!("CARGO_PKG_VERSION");

    if args.check_update {
        let res = check_for_update(&args.update_url, current_version).await?;
        if res.has_update {
            println!(
                "Update available: v{} -> v{} ({})",
                res.current_version, res.latest_version, res.release_url
            );
            println!("Run with --self-update to upgrade.");
        } else {
            println!("ym-host is up to date (v{}).", res.current_version);
        }
        return Ok(());
    }

    if args.self_update {
        match perform_self_update(&args.update_url, current_version, "ym-host").await? {
            Some(new_ver) => {
                println!(
                    "Updated ym-host to v{new_ver}. Please restart ym-host to run the new version."
                );
            }
            None => {
                println!("ym-host is already at the latest version (v{current_version}).");
            }
        }
        return Ok(());
    }

    if args.auto_update {
        match perform_self_update(&args.update_url, current_version, "ym-host").await {
            Ok(Some(new_ver)) => {
                info!(version = %new_ver, "auto-updated ym-host; restarting");
                if let Ok(exe) = std::env::current_exe() {
                    let forward_args: Vec<String> = std::env::args().skip(1).collect();
                    let _ = std::process::Command::new(exe).args(forward_args).spawn();
                }
                return Ok(());
            }
            Ok(None) => {}
            Err(err) => {
                warn!(error = %err, "auto-update failed; continuing with current version");
            }
        }
    } else if !args.no_update_check {
        let url = args.update_url.clone();
        tokio::spawn(async move {
            if let Ok(res) = check_for_update(&url, current_version).await {
                if res.has_update {
                    info!(
                        current = %res.current_version,
                        latest = %res.latest_version,
                        url = %res.release_url,
                        "new ym-host release available; run with --self-update to upgrade"
                    );
                }
            }
        });
    }

    let device_id = args
        .device_id
        .map(|s| normalize_device_id(&s))
        .unwrap_or_else(generate_device_id);
    let password = args.password.unwrap_or_else(|| generate_password(6));
    let host_name = args.name.unwrap_or_else(|| {
        std::env::var("HOSTNAME")
            .or_else(|_| std::env::var("COMPUTERNAME"))
            .unwrap_or_else(|_| format!("ym-host-{}", std::env::consts::OS))
    });

    println!("=========================================");
    println!("  ym-host v{}", env!("CARGO_PKG_VERSION"));
    println!("  Device ID : {}", format_device_id(&device_id));
    println!("  Password  : {password}");
    println!("  Host Name : {host_name}");
    println!("  Server    : {}", args.server);
    println!(
        "  Display   : {}",
        if args.virtual_display {
            format!("virtual ({}x{})", args.virtual_width, args.virtual_height)
        } else {
            format!("native ({}, fallback virtual)", std::env::consts::OS)
        }
    );
    println!("  Stream    : {} fps, quality {}", args.fps, args.quality);
    println!("=========================================");

    let engine = HostEngine::new(HostConfig {
        server_ws_url: args.server,
        server_udp_addr: args.udp_server,
        device_id,
        password,
        host_name,
        default_fps: args.fps.clamp(1, 60),
        default_quality: args.quality.clamp(10, 100),
        virtual_display: args.virtual_display,
        virtual_size: (args.virtual_width, args.virtual_height),
    });

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let runner = tokio::spawn(async move { engine.run(shutdown_rx).await });

    tokio::signal::ctrl_c().await?;
    info!("shutting down ym-host...");
    let _ = shutdown_tx.send(true);
    runner.await??;
    Ok(())
}
