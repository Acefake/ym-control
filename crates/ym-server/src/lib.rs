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
    pub udp_addr: SocketAddr,
}

impl Default for ServerConfig {
    fn default() -> Self {
        Self {
            ws_addr: "0.0.0.0:21115".parse().expect("valid default ws addr"),
            udp_addr: "0.0.0.0:21116".parse().expect("valid default udp addr"),
        }
    }
}

pub struct ServerHandle {
    pub ws_addr: SocketAddr,
    pub udp_addr: SocketAddr,
    shutdown_tx: Option<oneshot::Sender<()>>,
    ws_join: JoinHandle<()>,
    udp_join: JoinHandle<()>,
}

impl ServerHandle {
    pub async fn shutdown(mut self) {
        if let Some(tx) = self.shutdown_tx.take() {
            let _ = tx.send(());
        }
        self.udp_join.abort();
        let _ = self.ws_join.await;
        let _ = self.udp_join.await;
    }
}

pub async fn start_server(config: ServerConfig) -> anyhow::Result<ServerHandle> {
    let tcp_listener = TcpListener::bind(config.ws_addr).await?;
    let ws_addr = tcp_listener.local_addr()?;

    let udp_socket = Arc::new(UdpSocket::bind(config.udp_addr).await?);
    let udp_addr = udp_socket.local_addr()?;

    let state = Arc::new(ServerState::new(udp_addr.port()));
    let app = ws::build_router(state);

    let (shutdown_tx, shutdown_rx) = oneshot::channel::<()>();

    info!(ws = %ws_addr, udp = %udp_addr, "ym-server started");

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

    let udp_join = tokio::spawn(udp::run_udp_rendezvous(udp_socket));

    Ok(ServerHandle {
        ws_addr,
        udp_addr,
        shutdown_tx: Some(shutdown_tx),
        ws_join,
        udp_join,
    })
}
