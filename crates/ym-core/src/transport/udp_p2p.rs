use std::net::SocketAddr;
use std::time::Duration;

use anyhow::Context;
use tokio::net::UdpSocket;
use ym_protocol::{decode_udp_ack, encode_udp_probe};

/// Sends a lightweight probe packet to the signaling server's UDP rendezvous port
/// and returns the server-observed public/NAT endpoint (`ip:port`).
pub async fn probe_udp_endpoint(
    server_udp_addr: SocketAddr,
    timeout: Duration,
) -> anyhow::Result<String> {
    let bind_addr: SocketAddr = if server_udp_addr.is_ipv6() {
        "[::]:0".parse().expect("valid ipv6 bind")
    } else {
        "0.0.0.0:0".parse().expect("valid ipv4 bind")
    };

    let socket = UdpSocket::bind(bind_addr)
        .await
        .context("failed to bind local UDP socket")?;
    let probe = encode_udp_probe();
    socket
        .send_to(&probe, server_udp_addr)
        .await
        .context("failed to send UDP probe")?;

    let mut buf = [0u8; 256];
    let (len, _) = tokio::time::timeout(timeout, socket.recv_from(&mut buf))
        .await
        .context("timed out waiting for UDP rendezvous ack")?
        .context("UDP recv failed")?;

    decode_udp_ack(&buf[..len]).context("invalid UDP rendezvous ack payload")
}
