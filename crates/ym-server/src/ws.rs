use std::sync::Arc;

use axum::{
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        State,
    },
    response::IntoResponse,
    routing::get,
    Json, Router,
};
use futures_util::{SinkExt, StreamExt};
use tokio::sync::mpsc;
use tower_http::cors::CorsLayer;
use tower_http::trace::TraceLayer;
use tracing::{debug, info, warn};
use ym_protocol::{unwrap_relay_frame, SignalingMessage, PROTOCOL_VERSION};

use crate::state::{send_json, RegisteredHost, ServerState};

pub fn build_router(state: Arc<ServerState>) -> Router {
    Router::new()
        .route("/", get(info_handler))
        .route("/health", get(health_handler))
        .route("/api/info", get(info_handler))
        .route("/ws", get(ws_handler))
        .layer(CorsLayer::permissive())
        .layer(TraceLayer::new_for_http())
        .with_state(state)
}

async fn health_handler(State(state): State<Arc<ServerState>>) -> impl IntoResponse {
    Json(state.stats().await)
}

async fn info_handler(State(state): State<Arc<ServerState>>) -> impl IntoResponse {
    Json(serde_json::json!({
        "name": "ym-server",
        "version": env!("CARGO_PKG_VERSION"),
        "protocol_version": PROTOCOL_VERSION,
        "udp_port": state.udp_port,
        "capabilities": ["signaling", "e2e_relay", "udp_rendezvous"],
    }))
}

async fn ws_handler(
    ws: WebSocketUpgrade,
    State(state): State<Arc<ServerState>>,
) -> impl IntoResponse {
    ws.on_upgrade(move |socket| handle_socket(socket, state))
}

async fn handle_socket(socket: WebSocket, state: Arc<ServerState>) {
    let conn_id = state.alloc_conn_id();
    let (mut ws_sink, mut ws_stream) = socket.split();
    let (tx, mut rx) = mpsc::unbounded_channel::<Message>();

    let writer_task = tokio::spawn(async move {
        while let Some(msg) = rx.recv().await {
            if ws_sink.send(msg).await.is_err() {
                break;
            }
        }
    });

    let mut registered_device_id: Option<String> = None;

    while let Some(item) = ws_stream.next().await {
        let msg = match item {
            Ok(m) => m,
            Err(err) => {
                debug!(conn_id, error = %err, "websocket read error");
                break;
            }
        };

        match msg {
            Message::Text(text) => {
                let parsed: SignalingMessage = match serde_json::from_str(&text) {
                    Ok(m) => m,
                    Err(err) => {
                        warn!(conn_id, error = %err, "invalid signaling json");
                        let _ = send_json(
                            &tx,
                            &SignalingMessage::Error {
                                code: "invalid_message".into(),
                                message: err.to_string(),
                            },
                        );
                        continue;
                    }
                };

                match parsed {
                    SignalingMessage::HostRegister {
                        device_id,
                        host_name,
                        os,
                        public_key_b64,
                        udp_endpoint,
                    } => {
                        let normalized = state
                            .register_host(RegisteredHost {
                                conn_id,
                                device_id,
                                host_name,
                                os,
                                public_key_b64,
                                udp_endpoint,
                                tx: tx.clone(),
                            })
                            .await;
                        registered_device_id = Some(normalized.clone());
                        info!(conn_id, device_id = %normalized, "host registered");
                        let _ = send_json(
                            &tx,
                            &SignalingMessage::HostRegistered {
                                device_id: normalized,
                                server_version: env!("CARGO_PKG_VERSION").into(),
                                udp_port: state.udp_port,
                            },
                        );
                    }
                    SignalingMessage::ViewerConnect {
                        target_device_id,
                        viewer_name,
                        public_key_b64,
                        udp_endpoint,
                    } => {
                        match state
                            .pair_viewer(
                                conn_id,
                                tx.clone(),
                                &target_device_id,
                                viewer_name,
                                public_key_b64,
                                udp_endpoint,
                            )
                            .await
                        {
                            Ok((session_id, host)) => {
                                info!(
                                    conn_id,
                                    session_id = %session_id,
                                    target = %host.device_id,
                                    "paired viewer with host"
                                );
                            }
                            Err(err_msg) => {
                                let _ = send_json(&tx, &err_msg);
                            }
                        }
                    }
                    SignalingMessage::SessionClosed { session_id, reason } => {
                        state.close_session(conn_id, &session_id, reason).await;
                    }
                    SignalingMessage::Heartbeat { timestamp_ms } => {
                        let _ = send_json(&tx, &SignalingMessage::HeartbeatAck { timestamp_ms });
                    }
                    _ => {
                        let _ = send_json(
                            &tx,
                            &SignalingMessage::Error {
                                code: "unsupported_message".into(),
                                message: "Message type is server-to-client only".into(),
                            },
                        );
                    }
                }
            }
            Message::Binary(bytes) => {
                if let Ok((session_id, encrypted_payload)) = unwrap_relay_frame(&bytes) {
                    state
                        .route_relay_frame(conn_id, session_id, encrypted_payload)
                        .await;
                }
            }
            Message::Ping(payload) => {
                let _ = tx.send(Message::Pong(payload));
            }
            Message::Pong(_) => {}
            Message::Close(_) => break,
        }
    }

    state
        .cleanup_connection(conn_id, registered_device_id.as_deref())
        .await;
    drop(tx);
    let _ = writer_task.await;
    debug!(conn_id, "connection closed");
}
