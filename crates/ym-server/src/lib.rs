pub mod state;
pub mod udp;
pub mod ws;

use std::net::SocketAddr;
use std::sync::Arc;

use tokio::net::{TcpListener, UdpSocket};
use tokio::sync::oneshot;
use tokio::task::JoinHandle;
use tracing::info;

use crate::state::ServerState;

pub struct ServerConfig {
    pub ws_addr: SocketAddr,
    pub udp_addr: Option<SocketAddr>,
}

impl Default for ServerConfig {
    fn default() -> Self {
        Self {
            ws_addr: "0.0.0.0:21115".parse().expect("valid default ws addr"),
            udp_addr: Some("0.0.0.0:21116".parse().expect("valid default udp addr")),
        }
    }
}

pub struct ServerHandle {
    pub ws_addr: SocketAddr,
    pub udp_addr: Option<SocketAddr>,
    shutdown_tx: Option<oneshot::Sender<()>>,
    ws_join: JoinHandle<()>,
    udp_join: Option<JoinHandle<()>>,
}

impl ServerHandle {
    pub async fn shutdown(mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        if let Some(udp_join) = self.udp_join.take() {
            udp_join.abort();
            let _ = udp_join.await;
        }
        let _ = self.ws_join.await;
    }
}

pub async fn start_server(config: ServerConfig) -> anyhow::Result<ServerHandle> {
    let tcp_listener = TcpListener::bind(config.ws_addr).await?;
    let ws_addr = tcp_listener.local_addr()?;

    let (udp_addr, udp_port, udp_join) = match config.udp_addr {
        Some(addr) => match UdpSocket::bind(addr).await {
            Ok(sock) => {
                let bound = sock.local_addr()?;
                let sock = Arc::new(sock);
                let join = tokio::spawn(udp::run_udp_rendezvous(sock));
                (Some(bound), bound.port(), Some(join))
            }
            Err(err) => {
                tracing::warn!(
                    addr = %addr,
                    error = %err,
                    "failed to bind UDP rendezvous socket; continuing in WebSocket-only relay mode"
                );
                (None, 0, None)
            }
        },
        None => (None, 0, None),
    };

    let state = Arc::new(ServerState::new(udp_port));
    let app = ws::build_router(state);

    let (shutdown_tx, shutdown_rx) = oneshot::channel::<()>();

    info!(ws = %ws_addr, udp = ?udp_addr, "ym-server started");

    let ws_join = tokio::spawn(async move {
        let result = axum::serve(tcp_listener, app)
            .with_graceful_shutdown(async move {
                let _ = shutdown_rx.await;
            })
            .await;
        if let Err(err) = result {
            tracing::error!(error = %err, "axum server exited with error");
        }
    });

    Ok(ServerHandle {
        ws_addr,
        udp_addr,
        shutdown_tx: Some(shutdown_tx),
        ws_join,
        udp_join,
    })
}
