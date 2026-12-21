use std::collections::HashMap;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::Instant;

use axum::extract::ws::Message;
use tokio::sync::{mpsc, RwLock};
use uuid::Uuid;
use ym_protocol::{normalize_device_id, wrap_relay_frame, SignalingMessage};

pub type WsSender = mpsc::UnboundedSender<Message>;

#[derive(Clone)]
pub struct RegisteredHost {
    pub conn_id: u64,
    pub device_id: String,
    pub host_name: String,
    pub os: String,
    pub public_key_b64: String,
    pub udp_endpoint: Option<String>,
    pub tx: WsSender,
}

#[derive(Clone)]
pub struct ActiveSession {
    pub session_id: String,
    pub host_device_id: String,
    pub host_conn_id: u64,
    pub viewer_conn_id: u64,
    pub host_tx: WsSender,
    pub viewer_tx: WsSender,
}

#[derive(serde::Serialize)]
pub struct ServerStats {
    pub status: &'static str,
    pub version: &'static str,
    pub online_hosts: usize,
    pub active_sessions: usize,
    pub udp_port: u16,
    pub uptime_secs: u64,
}

pub struct ServerState {
    next_conn_id: AtomicU64,
    hosts: RwLock<HashMap<String, RegisteredHost>>,
    sessions: RwLock<HashMap<String, ActiveSession>>,
    pub udp_port: u16,
    started_at: Instant,
}

impl ServerState {
    pub fn new(udp_port: u16) -> Self {
        Self {
            next_conn_id: AtomicU64::new(1),
            hosts: RwLock::new(HashMap::new()),
            sessions: RwLock::new(HashMap::new()),
            udp_port,
            started_at: Instant::now(),
        }
    }

    pub fn alloc_conn_id(&self) -> u64 {
        self.next_conn_id.fetch_add(1, Ordering::Relaxed)
    }

    pub async fn stats(&self) -> ServerStats {
        let online_hosts = self.hosts.read().await.len();
        let active_sessions = self.sessions.read().await.len();
        ServerStats {
            status: "ok",
            version: env!("CARGO_PKG_VERSION"),
            online_hosts,
            active_sessions,
            udp_port: self.udp_port,
            uptime_secs: self.started_at.elapsed().as_secs(),
        }
    }

    pub async fn register_host(&self, host: RegisteredHost) -> String {
        let normalized = normalize_device_id(&host.device_id);
        let mut entry = host;
        entry.device_id = normalized.clone();

        let prev = self.hosts.write().await.insert(normalized.clone(), entry);
        if let Some(old) = prev {
            let _ = send_json(
                &old.tx,
                &SignalingMessage::Error {
                    code: "duplicate_device_id".into(),
                    message: "Another host registered with the same device ID".into(),
                },
            );
        }
        normalized
    }

    pub async fn unregister_host_if_match(&self, device_id: &str, conn_id: u64) {
        let mut hosts = self.hosts.write().await;
        if let Some(existing) = hosts.get(device_id) {
            if existing.conn_id == conn_id {
                hosts.remove(device_id);
            }
        }
    }

    pub async fn pair_viewer(
        &self,
        viewer_conn_id: u64,
        viewer_tx: WsSender,
        target_device_id: &str,
        viewer_name: String,
        viewer_public_key_b64: String,
        viewer_udp_endpoint: Option<String>,
    ) -> Result<(String, RegisteredHost), Box<SignalingMessage>> {
        let normalized = normalize_device_id(target_device_id);
        let host = self
            .hosts
            .read()
            .await
            .get(&normalized)
            .cloned()
            .ok_or_else(|| {
                Box::new(SignalingMessage::Error {
                    code: "host_offline".into(),
                    message: format!("Host {normalized} is not online"),
                })
            })?;

        let session_id = Uuid::new_v4().simple().to_string();
        let session = ActiveSession {
            session_id: session_id.clone(),
            host_device_id: host.device_id.clone(),
            host_conn_id: host.conn_id,
            viewer_conn_id,
            host_tx: host.tx.clone(),
            viewer_tx: viewer_tx.clone(),
        };

        self.sessions
            .write()
            .await
            .insert(session_id.clone(), session);

        let offer = SignalingMessage::SessionOffer {
            session_id: session_id.clone(),
            viewer_name,
            viewer_public_key_b64,
            viewer_udp_endpoint,
        };
        if send_json(&host.tx, &offer).is_err() {
            self.sessions.write().await.remove(&session_id);
            return Err(Box::new(SignalingMessage::Error {
                code: "host_unreachable".into(),
                message: format!("Failed to reach host {normalized}"),
            }));
        }

        let paired = SignalingMessage::SessionPaired {
            session_id: session_id.clone(),
            host_device_id: host.device_id.clone(),
            host_name: host.host_name.clone(),
            host_os: host.os.clone(),
            host_public_key_b64: host.public_key_b64.clone(),
            host_udp_endpoint: host.udp_endpoint.clone(),
        };
        let _ = send_json(&viewer_tx, &paired);

        Ok((session_id, host))
    }

    /// Routes an opaque end-to-end encrypted relay frame between host and viewer.
    /// The server never inspects or decrypts the payload.
    pub async fn route_relay_frame(
        &self,
        sender_conn_id: u64,
        session_id: &str,
        encrypted_payload: &[u8],
    ) {
        let target_tx = {
            let sessions = self.sessions.read().await;
            let Some(session) = sessions.get(session_id) else {
                return;
            };
            if session.host_conn_id == sender_conn_id {
                session.viewer_tx.clone()
            } else if session.viewer_conn_id == sender_conn_id {
                session.host_tx.clone()
            } else {
                return;
            }
        };

        if let Ok(wrapped) = wrap_relay_frame(session_id, encrypted_payload) {
            let _ = target_tx.send(Message::Binary(wrapped));
        }
    }

    pub async fn close_session(&self, sender_conn_id: u64, session_id: &str, reason: String) {
        let removed = {
            let mut sessions = self.sessions.write().await;
            if let Some(session) = sessions.get(session_id) {
                if session.host_conn_id == sender_conn_id
                    || session.viewer_conn_id == sender_conn_id
                {
                    sessions.remove(session_id)
                } else {
                    None
                }
            } else {
                None
            }
        };

        if let Some(session) = removed {
            let msg = SignalingMessage::SessionClosed {
                session_id: session.session_id,
                reason,
            };
            let target = if session.host_conn_id == sender_conn_id {
                &session.viewer_tx
            } else {
                &session.host_tx
            };
            let _ = send_json(target, &msg);
        }
    }

    pub async fn cleanup_connection(&self, conn_id: u64, host_device_id: Option<&str>) {
        if let Some(device_id) = host_device_id {
            self.unregister_host_if_match(device_id, conn_id).await;
        }

        let affected: Vec<ActiveSession> = {
            let mut sessions = self.sessions.write().await;
            let ids: Vec<String> = sessions
                .iter()
                .filter(|(_, s)| s.host_conn_id == conn_id || s.viewer_conn_id == conn_id)
                .map(|(id, _)| id.clone())
                .collect();
            ids.into_iter()
                .filter_map(|id| sessions.remove(&id))
                .collect()
        };

        for session in affected {
            let msg = SignalingMessage::SessionClosed {
                session_id: session.session_id,
                reason: "peer_disconnected".into(),
            };
            let peer_tx = if session.host_conn_id == conn_id {
                &session.viewer_tx
            } else {
                &session.host_tx
            };
            let _ = send_json(peer_tx, &msg);
        }
    }
}

pub fn send_json(tx: &WsSender, msg: &SignalingMessage) -> Result<(), String> {
    let text = serde_json::to_string(msg).map_err(|e| e.to_string())?;
    tx.send(Message::Text(text)).map_err(|e| e.to_string())
}
