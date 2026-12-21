use std::net::SocketAddr;

use clap::Parser;
use tokio::sync::watch;
use tracing::info;
use tracing_subscriber::EnvFilter;
use ym_core::{HostConfig, HostEngine};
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
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .init();

    let args = Args::parse();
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
