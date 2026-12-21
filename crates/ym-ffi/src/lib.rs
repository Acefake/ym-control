use std::ffi::{c_char, CStr};
use std::ptr;
use std::slice;

use ym_protocol::{
    compute_password_proof, decrypt_packet, derive_session_keys, encrypt_packet, KeyPair,
};

const VERSION_CSTR: &[u8] = concat!(env!("CARGO_PKG_VERSION"), "\0").as_bytes();

#[no_mangle]
pub extern "C" fn ym_ffi_version() -> *const c_char {
    VERSION_CSTR.as_ptr() as *const c_char
}

/// # Safety
/// `out_secret_32` and `out_public_32` must each point to at least 32 writable bytes.
#[no_mangle]
pub unsafe extern "C" fn ym_generate_keypair(
    out_secret_32: *mut u8,
    out_public_32: *mut u8,
) -> i32 {
    if out_secret_32.is_null() || out_public_32.is_null() {
        return -1;
    }
    let kp = KeyPair::generate();
    ptr::copy_nonoverlapping(kp.secret.as_ptr(), out_secret_32, 32);
    ptr::copy_nonoverlapping(kp.public.as_ptr(), out_public_32, 32);
    0
}

/// # Safety
/// Key pointers must point to 32 valid bytes; `session_id_utf8` must be a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn ym_derive_session_keys(
    my_secret_32: *const u8,
    peer_public_32: *const u8,
    session_id_utf8: *const c_char,
    out_c2h_32: *mut u8,
    out_h2c_32: *mut u8,
    out_auth_32: *mut u8,
) -> i32 {
    if my_secret_32.is_null()
        || peer_public_32.is_null()
        || session_id_utf8.is_null()
        || out_c2h_32.is_null()
        || out_h2c_32.is_null()
        || out_auth_32.is_null()
    {
        return -1;
    }
    let Ok(session_id) = CStr::from_ptr(session_id_utf8).to_str() else {
        return -2;
    };
    let secret: [u8; 32] = match slice::from_raw_parts(my_secret_32, 32).try_into() {
        Ok(arr) => arr,
        Err(_) => return -3,
    };
    let peer_pub: [u8; 32] = match slice::from_raw_parts(peer_public_32, 32).try_into() {
        Ok(arr) => arr,
        Err(_) => return -3,
    };

    match derive_session_keys(&secret, &peer_pub, session_id) {
        Ok(keys) => {
            ptr::copy_nonoverlapping(keys.c2h_key.as_ptr(), out_c2h_32, 32);
            ptr::copy_nonoverlapping(keys.h2c_key.as_ptr(), out_h2c_32, 32);
            ptr::copy_nonoverlapping(keys.auth_key.as_ptr(), out_auth_32, 32);
            0
        }
        Err(_) => -4,
    }
}

/// # Safety
/// `auth_key_32` must point to 32 bytes; `password_utf8` must be NUL-terminated UTF-8;
/// `out_hex_buf` must be writable for `out_hex_cap` (>= 65) bytes.
#[no_mangle]
pub unsafe extern "C" fn ym_compute_password_proof(
    auth_key_32: *const u8,
    password_utf8: *const c_char,
    out_hex_buf: *mut c_char,
    out_hex_cap: usize,
) -> i32 {
    if auth_key_32.is_null() || password_utf8.is_null() || out_hex_buf.is_null() {
        return -1;
    }
    if out_hex_cap < 65 {
        return -2;
    }
    let Ok(password) = CStr::from_ptr(password_utf8).to_str() else {
        return -3;
    };
    let auth_key: [u8; 32] = slice::from_raw_parts(auth_key_32, 32)
        .try_into()
        .expect("32 bytes");
    let proof = compute_password_proof(&auth_key, password);
    let bytes = proof.as_bytes();
    ptr::copy_nonoverlapping(bytes.as_ptr(), out_hex_buf as *mut u8, bytes.len());
    *(out_hex_buf.add(bytes.len())) = 0;
    0
}

/// # Safety
/// All non-null pointers must satisfy the stated lengths.
#[no_mangle]
pub unsafe extern "C" fn ym_encrypt_packet(
    key_32: *const u8,
    counter: u64,
    plaintext: *const u8,
    plaintext_len: usize,
    out_buf: *mut u8,
    out_cap: usize,
    out_len: *mut usize,
) -> i32 {
    if key_32.is_null() || out_buf.is_null() || out_len.is_null() {
        return -1;
    }
    if plaintext_len > 0 && plaintext.is_null() {
        return -1;
    }
    let key: [u8; 32] = slice::from_raw_parts(key_32, 32)
        .try_into()
        .expect("32 bytes");
    let pt = if plaintext_len == 0 {
        &[]
    } else {
        slice::from_raw_parts(plaintext, plaintext_len)
    };
    match encrypt_packet(&key, counter, pt) {
        Ok(encrypted) => {
            if out_cap < encrypted.len() {
                *out_len = encrypted.len();
                return -2;
            }
            ptr::copy_nonoverlapping(encrypted.as_ptr(), out_buf, encrypted.len());
            *out_len = encrypted.len();
            0
        }
        Err(_) => -3,
    }
}

/// # Safety
/// All non-null pointers must satisfy the stated lengths.
#[no_mangle]
pub unsafe extern "C" fn ym_decrypt_packet(
    key_32: *const u8,
    packet: *const u8,
    packet_len: usize,
    out_counter: *mut u64,
    out_buf: *mut u8,
    out_cap: usize,
    out_len: *mut usize,
) -> i32 {
    if key_32.is_null()
        || packet.is_null()
        || out_counter.is_null()
        || out_buf.is_null()
        || out_len.is_null()
    {
        return -1;
    }
    let key: [u8; 32] = slice::from_raw_parts(key_32, 32)
        .try_into()
        .expect("32 bytes");
    let pkt = slice::from_raw_parts(packet, packet_len);
    match decrypt_packet(&key, pkt) {
        Ok((counter, plaintext)) => {
            *out_counter = counter;
            *out_len = plaintext.len();
            if out_cap < plaintext.len() {
                return -2;
            }
            if !plaintext.is_empty() {
                ptr::copy_nonoverlapping(plaintext.as_ptr(), out_buf, plaintext.len());
            }
            0
        }
        Err(_) => -3,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;

    #[test]
    fn c_abi_crypto_roundtrip() {
        unsafe {
            let ver = CStr::from_ptr(ym_ffi_version()).to_str().unwrap();
            assert_eq!(ver, env!("CARGO_PKG_VERSION"));

            let mut host_sk = [0u8; 32];
            let mut host_pk = [0u8; 32];
            let mut viewer_sk = [0u8; 32];
            let mut viewer_pk = [0u8; 32];
            assert_eq!(ym_generate_keypair(host_sk.as_mut_ptr(), host_pk.as_mut_ptr()), 0);
            assert_eq!(
                ym_generate_keypair(viewer_sk.as_mut_ptr(), viewer_pk.as_mut_ptr()),
                0
            );

            let sid = CString::new("ffi-session-1").unwrap();
            let mut hc2h = [0u8; 32];
            let mut hh2c = [0u8; 32];
            let mut hauth = [0u8; 32];
            let mut vc2h = [0u8; 32];
            let mut vh2c = [0u8; 32];
            let mut vauth = [0u8; 32];

            assert_eq!(
                ym_derive_session_keys(
                    host_sk.as_ptr(),
                    viewer_pk.as_ptr(),
                    sid.as_ptr(),
                    hc2h.as_mut_ptr(),
                    hh2c.as_mut_ptr(),
                    hauth.as_mut_ptr(),
                ),
                0
            );
            assert_eq!(
                ym_derive_session_keys(
                    viewer_sk.as_ptr(),
                    host_pk.as_ptr(),
                    sid.as_ptr(),
                    vc2h.as_mut_ptr(),
                    vh2c.as_mut_ptr(),
                    vauth.as_mut_ptr(),
                ),
                0
            );
            assert_eq!(hc2h, vc2h);
            assert_eq!(hh2c, vh2c);
            assert_eq!(hauth, vauth);

            let pwd = CString::new("pass1234").unwrap();
            let mut proof_buf = [0i8; 65];
            assert_eq!(
                ym_compute_password_proof(
                    hauth.as_ptr(),
                    pwd.as_ptr(),
                    proof_buf.as_mut_ptr(),
                    proof_buf.len(),
                ),
                0
            );
            let proof_str = CStr::from_ptr(proof_buf.as_ptr()).to_str().unwrap();
            assert_eq!(proof_str.len(), 64);

            let msg = b"hello from C ABI";
            let mut enc = vec![0u8; msg.len() + 64];
            let mut enc_len = 0usize;
            assert_eq!(
                ym_encrypt_packet(
                    hc2h.as_ptr(),
                    7,
                    msg.as_ptr(),
                    msg.len(),
                    enc.as_mut_ptr(),
                    enc.len(),
                    &mut enc_len,
                ),
                0
            );

            let mut dec = vec![0u8; 64];
            let mut dec_len = 0usize;
            let mut ctr = 0u64;
            assert_eq!(
                ym_decrypt_packet(
                    vc2h.as_ptr(),
                    enc.as_ptr(),
                    enc_len,
                    &mut ctr,
                    dec.as_mut_ptr(),
                    dec.len(),
                    &mut dec_len,
                ),
                0
            );
            assert_eq!(ctr, 7);
            assert_eq!(&dec[..dec_len], msg);
        }
    }
}
