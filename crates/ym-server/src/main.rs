use std::net::SocketAddr;

use clap::Parser;
use tracing::info;
use tracing_subscriber::EnvFilter;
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
}

#[tokio::main]
async fn main() -> anyhow::Result<()> {
    tracing_subscriber::fmt()
        .with_env_filter(
            EnvFilter::try_from_default_env().unwrap_or_else(|_| EnvFilter::new("info")),
        )
        .init();

    let args = Args::parse();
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
