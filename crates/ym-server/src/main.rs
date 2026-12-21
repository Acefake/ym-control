use std::net::SocketAddr;

use clap::Parser;
use tracing::{info, warn};
use tracing_subscriber::EnvFilter;
use ym_core::{
    check_for_update, cleanup_old_binary, perform_self_update, DEFAULT_UPDATE_MANIFEST_URL,
};
use ym_server::{start_server, ServerConfig};

#[derive(Parser, Debug)]
#[command(
    name = "ym-server",
    version,
    about = "Self-hosted signaling, zero-knowledge relay, and UDP rendezvous server for ym-control"
)]
struct Args {
    /// WebSocket/HTTP bind address
    #[arg(long, env = "YM_WS_ADDR", default_value = "0.0.0.0:21115")]
    ws_addr: SocketAddr,

    /// UDP rendezvous bind address
    #[arg(long, env = "YM_UDP_ADDR", default_value = "0.0.0.0:21116")]
    udp_addr: SocketAddr,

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
            println!("ym-server is up to date (v{}).", res.current_version);
        }
        return Ok(());
    }

    if args.self_update {
        match perform_self_update(&args.update_url, current_version, "ym-server").await? {
            Some(new_ver) => {
                println!(
                    "Updated ym-server to v{new_ver}. Please restart ym-server to run the new version."
                );
            }
            None => {
                println!("ym-server is already at the latest version (v{current_version}).");
            }
        }
        return Ok(());
    }

    if args.auto_update {
        match perform_self_update(&args.update_url, current_version, "ym-server").await {
            Ok(Some(new_ver)) => {
                info!(version = %new_ver, "auto-updated ym-server; restarting");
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
                        "new ym-server release available; run with --self-update to upgrade"
                    );
                }
            }
        });
    }

    let handle = start_server(ServerConfig {
        ws_addr: args.ws_addr,
        udp_addr: args.udp_addr,
    })
    .await?;

    println!("=========================================");
    println!("  ym-server v{}", env!("CARGO_PKG_VERSION"));
    println!("  WebSocket : ws://{}/ws", handle.ws_addr);
    println!("  Health    : http://{}/health", handle.ws_addr);
    println!("  UDP Probe : {}", handle.udp_addr);
    println!("=========================================");

    tokio::signal::ctrl_c().await?;
    info!("shutting down ym-server...");
    handle.shutdown().await;
    Ok(())
}
