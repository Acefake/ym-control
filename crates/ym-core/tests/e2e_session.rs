use std::sync::Arc;
use std::time::Duration;

use tokio::sync::watch;
use ym_core::{
    probe_udp_endpoint, HostConfig, HostEngine, RecordingInputInjector, ViewerConfig, ViewerEvent,
    ViewerSession,
};
use ym_protocol::{InputEvent, MouseButton};
use ym_server::{start_server, ServerConfig};

#[tokio::test]
async fn end_to_end_encrypted_remote_session() {
    let server = start_server(ServerConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        udp_addr: Some("127.0.0.1:0".parse().unwrap()),
    })
    .await
    .expect("start ym-server");

    let ws_url = format!("ws://{}/ws", server.ws_addr);
    let udp_addr = server.udp_addr.expect("udp bound");

    // 1. Verify UDP rendezvous echo returns observed loopback endpoint.
    let observed = probe_udp_endpoint(udp_addr, Duration::from_secs(2))
        .await
        .expect("udp rendezvous probe");
    assert!(
        observed.starts_with("127.0.0.1:"),
        "unexpected observed UDP endpoint: {observed}"
    );

    // 2. Start virtual host with recording input injector.
    let recorder = Arc::new(RecordingInputInjector::new(None));
    let host_config = HostConfig {
        server_ws_url: ws_url.clone(),
        server_udp_addr: Some(udp_addr),
        device_id: "100200300".into(),
        password: "demo1234".into(),
        host_name: "test-host".into(),
        default_fps: 30,
        default_quality: 75,
        virtual_display: true,
        virtual_size: (640, 360),
    };
    let host = HostEngine::with_injector(host_config, recorder.clone());
    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let host_task = tokio::spawn(async move {
        let _ = host.run(shutdown_rx).await;
    });

    // Wait briefly for host registration.
    tokio::time::sleep(Duration::from_millis(250)).await;

    // 3. Wrong password must be rejected.
    let bad = ViewerSession::connect(ViewerConfig {
        server_ws_url: ws_url.clone(),
        target_device_id: "100 200 300".into(),
        password: "wrong-password".into(),
        viewer_name: "bad-viewer".into(),
        max_fps: 20,
        quality: 60,
    })
    .await;
    assert!(bad.is_err(), "wrong password must be rejected");

    // 4. Correct password pairs, authenticates, streams frames, routes input, and answers ping.
    let mut viewer = ViewerSession::connect(ViewerConfig {
        server_ws_url: ws_url,
        target_device_id: "100-200-300".into(),
        password: "demo1234".into(),
        viewer_name: "integration-viewer".into(),
        max_fps: 30,
        quality: 70,
    })
    .await
    .expect("viewer connect with valid password");

    assert_eq!(viewer.host_info().negotiated_codec, "jpeg");
    assert_eq!(viewer.host_info().displays[0].width, 640);
    assert_eq!(viewer.host_info().displays[0].height, 360);

    let mut received_frames = 0usize;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(5);
    while received_frames < 3 && tokio::time::Instant::now() < deadline {
        if let Ok(Some(ViewerEvent::Frame { header, frame })) =
            tokio::time::timeout(Duration::from_secs(2), viewer.next_event()).await
        {
            assert_eq!(header.screen_width, 640);
            assert_eq!(header.screen_height, 360);
            assert_eq!(frame.width, 640);
            assert_eq!(frame.height, 360);
            assert_eq!(frame.rgb.len(), 640 * 360 * 3);
            received_frames += 1;
        }
    }
    assert!(received_frames >= 3, "expected at least 3 video frames, got {received_frames}");

    let events = vec![
        InputEvent::MouseMove { x: 0.4, y: 0.6 },
        InputEvent::MouseButton {
            button: MouseButton::Left,
            down: true,
        },
        InputEvent::MouseButton {
            button: MouseButton::Left,
            down: false,
        },
        InputEvent::Key {
            key: "Enter".into(),
            down: true,
        },
    ];
    for ev in &events {
        viewer.send_input(ev.clone()).await.expect("send input");
    }

    viewer.send_ping().await.expect("send ping");
    let mut got_pong = false;
    let pong_deadline = tokio::time::Instant::now() + Duration::from_secs(3);
    while !got_pong && tokio::time::Instant::now() < pong_deadline {
        if let Ok(Some(ViewerEvent::Pong { rtt_us })) =
            tokio::time::timeout(Duration::from_secs(1), viewer.next_event()).await
        {
            assert!(rtt_us < 2_000_000, "unexpectedly high loopback RTT: {rtt_us} us");
            got_pong = true;
        }
    }
    assert!(got_pong, "did not receive pong reply");

    // Allow host a moment to process final input packet.
    tokio::time::sleep(Duration::from_millis(100)).await;
    let recorded = recorder.recorded();
    assert_eq!(recorded, events);

    viewer.disconnect().await.expect("disconnect viewer");
    let _ = shutdown_tx.send(true);
    let _ = host_task.await;
    server.shutdown().await;
}

#[tokio::test]
async fn websocket_only_server_mode() {
    let server = start_server(ServerConfig {
        ws_addr: "127.0.0.1:0".parse().unwrap(),
        udp_addr: None,
    })
    .await
    .expect("start ws-only ym-server");

    assert!(server.udp_addr.is_none());

    let client = reqwest::Client::new();
    let health_resp = client
        .get(format!("http://{}/health", server.ws_addr))
        .send()
        .await
        .expect("GET /health");
    assert!(health_resp.status().is_success());
    let health_json: serde_json::Value = health_resp.json().await.expect("parse /health json");
    assert_eq!(health_json["status"], "ok");
    assert_eq!(health_json["udp_port"], 0);

    let root_resp = client
        .get(format!("http://{}/", server.ws_addr))
        .send()
        .await
        .expect("GET /");
    assert!(root_resp.status().is_success());
    let root_json: serde_json::Value = root_resp.json().await.expect("parse / json");
    assert_eq!(root_json["name"], "ym-server");

    server.shutdown().await;
}

#[tokio::test]
async fn wss_tls_connector_enabled() {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind local listener");
    let port = listener.local_addr().unwrap().port();
    let accept_task = tokio::spawn(async move {
        if let Ok((sock, _)) = listener.accept().await {
            drop(sock);
        }
    });

    let err = tokio_tungstenite::connect_async(format!("wss://localhost:{port}/ws"))
        .await
        .expect_err("plain listener cannot complete TLS handshake");
    assert!(
        !matches!(
            err,
            tokio_tungstenite::tungstenite::Error::Url(
                tokio_tungstenite::tungstenite::error::UrlError::TlsFeatureNotEnabled
            )
        ),
        "TLS feature should be enabled for wss:// URLs, got: {err}"
    );

    let _ = accept_task.await;
}
