use std::sync::Arc;

use tokio::net::UdpSocket;
use tracing::{debug, warn};
use ym_protocol::{encode_udp_ack, signaling::is_udp_probe};

pub async fn run_udp_rendezvous(socket: Arc<UdpSocket>) {
    let mut buf = [0u8; 256];
    loop {
        match socket.recv_from(&mut buf).await {
            Ok((len, peer_addr)) => {
                if is_udp_probe(&buf[..len]) {
                    let ack = encode_udp_ack(&peer_addr.to_string());
                    if let Err(err) = socket.send_to(&ack, peer_addr).await {
                        debug!(peer = %peer_addr, error = %err, "failed to send udp ack");
                    }
                }
            }
            Err(err) => {
                warn!(error = %err, "udp rendezvous recv error");
            }
        }
    }
}
