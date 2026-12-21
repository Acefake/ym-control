use base64::{engine::general_purpose::STANDARD as BASE64, Engine as _};
use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    ChaCha20Poly1305, Key, Nonce,
};
use hkdf::Hkdf;
use rand::rngs::OsRng;
use rand::RngCore;
use sha2::{Digest, Sha256};
use x25519_dalek::{PublicKey, StaticSecret};

use crate::error::ProtocolError;

pub const PROTOCOL_VERSION: u8 = 1;
pub const HKDF_INFO: &[u8] = b"ym-control-v1-session-keys";
pub const PACKET_OVERHEAD: usize = 1 + 8 + 16; // version + counter + poly1305 tag

#[derive(Clone)]
pub struct KeyPair {
    pub secret: [u8; 32],
    pub public: [u8; 32],
}

impl KeyPair {
    pub fn generate() -> Self {
        let mut secret = [0u8; 32];
        OsRng.fill_bytes(&mut secret);
        Self::from_secret_bytes(secret)
    }

    pub fn from_secret_bytes(secret: [u8; 32]) -> Self {
        let sk = StaticSecret::from(secret);
        let pk = PublicKey::from(&sk);
        Self {
            secret: sk.to_bytes(),
            public: pk.to_bytes(),
        }
    }

    pub fn public_b64(&self) -> String {
        BASE64.encode(self.public)
    }

    pub fn decode_public_b64(encoded: &str) -> Result<[u8; 32], ProtocolError> {
        let bytes = BASE64.decode(encoded.trim())?;
        if bytes.len() != 32 {
            return Err(ProtocolError::InvalidKeyLength(bytes.len()));
        }
        let mut out = [0u8; 32];
        out.copy_from_slice(&bytes);
        Ok(out)
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SessionKeys {
    pub c2h_key: [u8; 32],
    pub h2c_key: [u8; 32],
    pub auth_key: [u8; 32],
}

pub fn derive_session_keys(
    my_secret: &[u8; 32],
    peer_public: &[u8; 32],
    session_id: &str,
) -> Result<SessionKeys, ProtocolError> {
    let sk = StaticSecret::from(*my_secret);
    let pk = PublicKey::from(*peer_public);
    let shared = sk.diffie_hellman(&pk);

    let hk = Hkdf::<Sha256>::new(Some(session_id.as_bytes()), shared.as_bytes());
    let mut okm = [0u8; 96];
    hk.expand(HKDF_INFO, &mut okm)
        .map_err(|_| ProtocolError::HkdfExpand)?;

    let mut c2h_key = [0u8; 32];
    let mut h2c_key = [0u8; 32];
    let mut auth_key = [0u8; 32];
    c2h_key.copy_from_slice(&okm[0..32]);
    h2c_key.copy_from_slice(&okm[32..64]);
    auth_key.copy_from_slice(&okm[64..96]);

    Ok(SessionKeys {
        c2h_key,
        h2c_key,
        auth_key,
    })
}

pub fn compute_password_proof(auth_key: &[u8; 32], password: &str) -> String {
    let mut hasher = Sha256::new();
    hasher.update(auth_key);
    hasher.update(password.as_bytes());
    hex::encode(hasher.finalize())
}

pub fn verify_password_proof(auth_key: &[u8; 32], password: &str, proof_hex: &str) -> bool {
    let expected = compute_password_proof(auth_key, password);
    let expected_bytes = expected.as_bytes();
    let provided_lower = proof_hex.trim().to_ascii_lowercase();
    let provided_bytes = provided_lower.as_bytes();

    if expected_bytes.len() != provided_bytes.len() {
        return false;
    }

    let mut diff = 0u8;
    for (a, b) in expected_bytes.iter().zip(provided_bytes.iter()) {
        diff |= a ^ b;
    }
    diff == 0
}

#[inline]
fn build_nonce(counter: u64) -> [u8; 12] {
    let mut nonce = [0u8; 12];
    nonce[4..12].copy_from_slice(&counter.to_be_bytes());
    nonce
}

pub fn encrypt_packet(
    key: &[u8; 32],
    counter: u64,
    plaintext: &[u8],
) -> Result<Vec<u8>, ProtocolError> {
    let cipher = ChaCha20Poly1305::new(Key::from_slice(key));
    let nonce_bytes = build_nonce(counter);
    let nonce = Nonce::from_slice(&nonce_bytes);
    let aad = [PROTOCOL_VERSION];

    let ciphertext = cipher
        .encrypt(
            nonce,
            Payload {
                msg: plaintext,
                aad: &aad,
            },
        )
        .map_err(|_| ProtocolError::EncryptFailed)?;

    let mut out = Vec::with_capacity(1 + 8 + ciphertext.len());
    out.push(PROTOCOL_VERSION);
    out.extend_from_slice(&counter.to_be_bytes());
    out.extend_from_slice(&ciphertext);
    Ok(out)
}

pub fn decrypt_packet(key: &[u8; 32], packet: &[u8]) -> Result<(u64, Vec<u8>), ProtocolError> {
    if packet.len() < PACKET_OVERHEAD {
        return Err(ProtocolError::PacketTooShort {
            expected: PACKET_OVERHEAD,
            actual: packet.len(),
        });
    }
    if packet[0] != PROTOCOL_VERSION {
        return Err(ProtocolError::InvalidVersion {
            expected: PROTOCOL_VERSION,
            actual: packet[0],
        });
    }

    let mut counter_bytes = [0u8; 8];
    counter_bytes.copy_from_slice(&packet[1..9]);
    let counter = u64::from_be_bytes(counter_bytes);

    let cipher = ChaCha20Poly1305::new(Key::from_slice(key));
    let nonce_bytes = build_nonce(counter);
    let nonce = Nonce::from_slice(&nonce_bytes);
    let aad = [PROTOCOL_VERSION];

    let plaintext = cipher
        .decrypt(
            nonce,
            Payload {
                msg: &packet[9..],
                aad: &aad,
            },
        )
        .map_err(|_| ProtocolError::DecryptFailed)?;

    Ok((counter, plaintext))
}

#[derive(Clone)]
pub struct SessionCipher {
    send_key: [u8; 32],
    recv_key: [u8; 32],
    send_counter: u64,
    last_recv_counter: Option<u64>,
}

impl SessionCipher {
    pub fn for_host(keys: &SessionKeys) -> Self {
        Self {
            send_key: keys.h2c_key,
            recv_key: keys.c2h_key,
            send_counter: 0,
            last_recv_counter: None,
        }
    }

    pub fn for_viewer(keys: &SessionKeys) -> Self {
        Self {
            send_key: keys.c2h_key,
            recv_key: keys.h2c_key,
            send_counter: 0,
            last_recv_counter: None,
        }
    }

    pub fn encrypt(&mut self, plaintext: &[u8]) -> Result<Vec<u8>, ProtocolError> {
        let counter = self.send_counter;
        let out = encrypt_packet(&self.send_key, counter, plaintext)?;
        self.send_counter = self.send_counter.checked_add(1).expect("counter overflow");
        Ok(out)
    }

    pub fn decrypt(&mut self, packet: &[u8]) -> Result<Vec<u8>, ProtocolError> {
        let (counter, plaintext) = decrypt_packet(&self.recv_key, packet)?;
        if let Some(last) = self.last_recv_counter {
            if counter <= last {
                return Err(ProtocolError::ReplayDetected(counter));
            }
        }
        self.last_recv_counter = Some(counter);
        Ok(plaintext)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip_and_replay_protection() {
        let host = KeyPair::generate();
        let viewer = KeyPair::generate();
        let sid = "sess-test-123";

        let host_keys = derive_session_keys(&host.secret, &viewer.public, sid).unwrap();
        let viewer_keys = derive_session_keys(&viewer.secret, &host.public, sid).unwrap();
        assert_eq!(host_keys, viewer_keys);

        let mut host_cipher = SessionCipher::for_host(&host_keys);
        let mut viewer_cipher = SessionCipher::for_viewer(&viewer_keys);

        let p0 = viewer_cipher.encrypt(b"hello host").unwrap();
        let p1 = viewer_cipher.encrypt(b"second msg").unwrap();

        assert_eq!(host_cipher.decrypt(&p0).unwrap(), b"hello host");
        assert!(matches!(
            host_cipher.decrypt(&p0),
            Err(ProtocolError::ReplayDetected(0))
        ));
        assert_eq!(host_cipher.decrypt(&p1).unwrap(), b"second msg");

        let reply = host_cipher.encrypt(b"hello viewer").unwrap();
        assert_eq!(viewer_cipher.decrypt(&reply).unwrap(), b"hello viewer");
    }

    #[test]
    fn password_proof_verification() {
        let key = [0x42u8; 32];
        let proof = compute_password_proof(&key, "secret123");
        assert!(verify_password_proof(&key, "secret123", &proof));
        assert!(verify_password_proof(
            &key,
            "secret123",
            &proof.to_ascii_uppercase()
        ));
        assert!(!verify_password_proof(&key, "wrong", &proof));
    }

    #[test]
    fn deterministic_interop_vector() {
        let host = KeyPair::from_secret_bytes([0x11u8; 32]);
        let viewer = KeyPair::from_secret_bytes([0x22u8; 32]);
        let session_id = "sess-interop-v1";
        let plaintext = b"ym-control-e2e-vector-v1";
        let password = "demo1234";

        let keys_h = derive_session_keys(&host.secret, &viewer.public, session_id).unwrap();
        let keys_v = derive_session_keys(&viewer.secret, &host.public, session_id).unwrap();
        assert_eq!(keys_h, keys_v);

        let proof = compute_password_proof(&keys_h.auth_key, password);
        let packet = encrypt_packet(&keys_h.c2h_key, 0, plaintext).unwrap();
        let (ctr, dec) = decrypt_packet(&keys_h.c2h_key, &packet).unwrap();
        assert_eq!(ctr, 0);
        assert_eq!(dec, plaintext);

        println!("INTEROP_HOST_PUB={}", hex::encode(host.public));
        println!("INTEROP_VIEWER_PUB={}", hex::encode(viewer.public));
        println!("INTEROP_C2H={}", hex::encode(keys_h.c2h_key));
        println!("INTEROP_H2C={}", hex::encode(keys_h.h2c_key));
        println!("INTEROP_AUTH={}", hex::encode(keys_h.auth_key));
        println!("INTEROP_PROOF={proof}");
        println!("INTEROP_PACKET={}", hex::encode(&packet));
    }
}
