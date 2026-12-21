#ifndef YM_FFI_H
#define YM_FFI_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/** Returns a null-terminated static version string (e.g. "0.1.0"). */
const char *ym_ffi_version(void);

/**
 * Generates an X25519 keypair into caller-provided 32-byte buffers.
 * Returns 0 on success, negative on error.
 */
int32_t ym_generate_keypair(uint8_t *out_secret_32, uint8_t *out_public_32);

/**
 * Derives session keys (c2h, h2c, auth) from X25519 ECDH + HKDF-SHA256.
 * Returns 0 on success, negative on error.
 */
int32_t ym_derive_session_keys(
    const uint8_t *my_secret_32,
    const uint8_t *peer_public_32,
    const char *session_id_utf8,
    uint8_t *out_c2h_32,
    uint8_t *out_h2c_32,
    uint8_t *out_auth_32
);

/**
 * Writes the lowercase 64-byte hex password proof + trailing NUL (needs >= 65 bytes).
 * Returns 0 on success, negative on error.
 */
int32_t ym_compute_password_proof(
    const uint8_t *auth_key_32,
    const char *password_utf8,
    char *out_hex_buf,
    size_t out_hex_cap
);

/**
 * Encrypts plaintext with ChaCha20-Poly1305 into out_buf.
 * Requires out_cap >= plaintext_len + 25. Writes actual length to *out_len.
 * Returns 0 on success, negative on error.
 */
int32_t ym_encrypt_packet(
    const uint8_t *key_32,
    uint64_t counter,
    const uint8_t *plaintext,
    size_t plaintext_len,
    uint8_t *out_buf,
    size_t out_cap,
    size_t *out_len
);

/**
 * Decrypts a wire packet produced by ym_encrypt_packet into out_buf.
 * Writes packet counter to *out_counter and plaintext length to *out_len.
 * Returns 0 on success, negative on error.
 */
int32_t ym_decrypt_packet(
    const uint8_t *key_32,
    const uint8_t *packet,
    size_t packet_len,
    uint64_t *out_counter,
    uint8_t *out_buf,
    size_t out_cap,
    size_t *out_len
);

#ifdef __cplusplus
}
#endif

#endif /* YM_FFI_H */
