// aes.h —— AES-128-CBC 解密（HLS EXT-X-KEY METHOD=AES-128 分片解密用）
// 纯 C++ 实现，无第三方依赖；仅供解密，不含加密路径
#pragma once

#include <array>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

namespace aes128 {

namespace detail {

constexpr uint8_t SBOX[256] = {
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16};

// 逆 S 盒由 SBOX 反查生成（C++11 magic static，多线程并发初始化安全）
inline const uint8_t* inv_sbox() {
    static const auto table = [] {
        std::array<uint8_t, 256> t{};
        for (int i = 0; i < 256; ++i)
            t[SBOX[i]] = static_cast<uint8_t>(i);
        return t;
    }();
    return table.data();
}

inline uint8_t xtime(uint8_t x) {
    return static_cast<uint8_t>((x << 1) ^ ((x >> 7) * 0x1b));
}

inline uint8_t mul(uint8_t x, uint8_t y) {
    uint8_t r = 0;
    while (y) {
        if (y & 1)
            r ^= x;
        x = xtime(x);
        y >>= 1;
    }
    return r;
}

// 生成 AES-128 轮密钥（11 组 × 16 字节）
inline void expand_key(const uint8_t key[16], uint8_t round_keys[11][16]) {
    static const uint8_t RCON[10] = {0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36};
    std::memcpy(round_keys[0], key, 16);
    for (int round = 1; round <= 10; ++round) {
        uint8_t t[4];
        std::memcpy(t, round_keys[round - 1] + 12, 4);
        // RotWord + SubWord
        uint8_t tmp = t[0];
        t[0] = SBOX[t[1]];
        t[1] = SBOX[t[2]];
        t[2] = SBOX[t[3]];
        t[3] = SBOX[tmp];
        t[0] ^= RCON[round - 1];
        for (int i = 0; i < 4; ++i) {
            for (int j = 0; j < 4; ++j) {
                uint8_t prev = round_keys[round - 1][i * 4 + j];
                round_keys[round][i * 4 + j] = static_cast<uint8_t>(prev ^ t[j]);
            }
            // t = 上一列轮密钥（i>0 时）：
            if (i < 3)
                std::memcpy(t, round_keys[round] + i * 4, 4);
        }
    }
}

inline void add_round_key(uint8_t state[16], const uint8_t rk[16]) {
    for (int i = 0; i < 16; ++i)
        state[i] ^= rk[i];
}

inline void shift_rows(uint8_t s[16]) {
    uint8_t t;
    // row1: 左移 1
    t = s[1]; s[1] = s[5]; s[5] = s[9]; s[9] = s[13]; s[13] = t;
    // row2: 左移 2
    t = s[2]; s[2] = s[10]; s[10] = t;
    t = s[6]; s[6] = s[14]; s[14] = t;
    // row3: 左移 3（=右移 1）
    t = s[3]; s[3] = s[15]; s[15] = s[11]; s[11] = s[7]; s[7] = t;
}

inline void sub_bytes(uint8_t s[16]) {
    for (int i = 0; i < 16; ++i)
        s[i] = SBOX[s[i]];
}

inline void mix_columns(uint8_t s[16]) {
    for (int c = 0; c < 4; ++c) {
        uint8_t* col = s + c * 4;
        uint8_t a0 = col[0], a1 = col[1], a2 = col[2], a3 = col[3];
        // [02 03 01 01; 01 02 03 01; 01 01 02 03; 03 01 01 02] × 列向量
        col[0] = xtime(a0) ^ mul(a1, 3) ^ a2 ^ a3;
        col[1] = a0 ^ xtime(a1) ^ mul(a2, 3) ^ a3;
        col[2] = a0 ^ a1 ^ xtime(a2) ^ mul(a3, 3);
        col[3] = mul(a0, 3) ^ a1 ^ a2 ^ xtime(a3);
    }
}

inline void inv_shift_rows(uint8_t s[16]) {
    uint8_t t;
    // row1: 右移 1
    t = s[13]; s[13] = s[9]; s[9] = s[5]; s[5] = s[1]; s[1] = t;
    // row2: 右移 2
    t = s[2]; s[2] = s[10]; s[10] = t;
    t = s[6]; s[6] = s[14]; s[14] = t;
    // row3: 右移 3（=左移 1）
    t = s[3]; s[3] = s[7]; s[7] = s[11]; s[11] = s[15]; s[15] = t;
}

inline void inv_sub_bytes(uint8_t s[16]) {
    const uint8_t* box = inv_sbox();
    for (int i = 0; i < 16; ++i)
        s[i] = box[s[i]];
}

inline void inv_mix_columns(uint8_t s[16]) {
    for (int c = 0; c < 4; ++c) {
        uint8_t* col = s + c * 4;
        uint8_t a0 = col[0], a1 = col[1], a2 = col[2], a3 = col[3];
        col[0] = mul(a0, 14) ^ mul(a1, 11) ^ mul(a2, 13) ^ mul(a3, 9);
        col[1] = mul(a0, 9) ^ mul(a1, 14) ^ mul(a2, 11) ^ mul(a3, 13);
        col[2] = mul(a0, 13) ^ mul(a1, 9) ^ mul(a2, 14) ^ mul(a3, 11);
        col[3] = mul(a0, 11) ^ mul(a1, 13) ^ mul(a2, 9) ^ mul(a3, 14);
    }
}

} // namespace detail

// 加密单个 16 字节块（in 与 out 可同址；仅自测往返用，业务路径只解密）
inline void encrypt_block(const uint8_t in[16], uint8_t out[16],
                          const uint8_t round_keys[11][16]) {
    uint8_t s[16];
    std::memcpy(s, in, 16);
    detail::add_round_key(s, round_keys[0]);
    for (int round = 1; round <= 9; ++round) {
        detail::sub_bytes(s);
        detail::shift_rows(s);
        detail::mix_columns(s);
        detail::add_round_key(s, round_keys[round]);
    }
    detail::sub_bytes(s);
    detail::shift_rows(s);
    detail::add_round_key(s, round_keys[10]);
    std::memcpy(out, s, 16);
}

// 解密单个 16 字节块（in 与 out 可同址）
inline void decrypt_block(const uint8_t in[16], uint8_t out[16],
                          const uint8_t round_keys[11][16]) {
    uint8_t s[16];
    std::memcpy(s, in, 16);
    detail::add_round_key(s, round_keys[10]);
    for (int round = 9; round >= 1; --round) {
        detail::inv_shift_rows(s);
        detail::inv_sub_bytes(s);
        detail::add_round_key(s, round_keys[round]);
        detail::inv_mix_columns(s);
    }
    detail::inv_shift_rows(s);
    detail::inv_sub_bytes(s);
    detail::add_round_key(s, round_keys[0]);
    std::memcpy(out, s, 16);
}

// AES-128-CBC 解密整段密文（len 必须为 16 的倍数）。
// 成功时返回明文字节数；len 非法返回 -1。
inline int decrypt_cbc(uint8_t* data, int len, const uint8_t key[16], const uint8_t iv[16]) {
    if (len <= 0 || len % 16 != 0)
        return -1;
    uint8_t round_keys[11][16];
    detail::expand_key(key, round_keys);
    uint8_t prev[16];
    std::memcpy(prev, iv, 16);
    for (int off = 0; off < len; off += 16) {
        uint8_t cipher[16];
        std::memcpy(cipher, data + off, 16);
        decrypt_block(cipher, data + off, round_keys);
        for (int i = 0; i < 16; ++i)
            data[off + i] ^= prev[i];
        std::memcpy(prev, cipher, 16);
    }
    return len;
}

// 去除 PKCS7 填充，返回有效长度；填充非法返回 -1
inline int pkcs7_unpad(const uint8_t* data, int len) {
    if (len <= 0 || len % 16 != 0)
        return -1;
    uint8_t pad = data[len - 1];
    if (pad < 1 || pad > 16)
        return -1;
    for (int i = len - pad; i < len; ++i)
        if (data[i] != pad)
            return -1;
    return len - pad;
}

// PKCS7 填充（len 补齐到 16 的倍数）
inline std::vector<uint8_t> pkcs7_pad(const uint8_t* data, int len) {
    int padded = len + (16 - len % 16);
    if (padded == len)
        padded = len + 16;
    std::vector<uint8_t> out(padded);
    std::memcpy(out.data(), data, len);
    uint8_t pad = static_cast<uint8_t>(padded - len);
    for (int i = len; i < padded; ++i)
        out[i] = pad;
    return out;
}

// AES-128-CBC 加密（自动 PKCS7 填充；自测往返用）
inline std::vector<uint8_t> encrypt_cbc_padded(const uint8_t* data, int len, const uint8_t key[16],
                                               const uint8_t iv[16]) {
    std::vector<uint8_t> buf = pkcs7_pad(data, len);
    uint8_t round_keys[11][16];
    detail::expand_key(key, round_keys);
    uint8_t prev[16];
    std::memcpy(prev, iv, 16);
    for (size_t off = 0; off < buf.size(); off += 16) {
        for (int i = 0; i < 16; ++i)
            buf[off + i] ^= prev[i];
        uint8_t tmp[16];
        std::memcpy(tmp, buf.data() + off, 16);
        encrypt_block(tmp, buf.data() + off, round_keys);
        std::memcpy(prev, buf.data() + off, 16);
    }
    return buf;
}

// 16 字节大端整数（HLS 无显式 IV 时以 media sequence 作 IV）
inline void seq_to_iv(uint64_t seq, uint8_t iv[16]) {
    std::memset(iv, 0, 16);
    for (int i = 0; i < 8; ++i)
        iv[15 - i] = static_cast<uint8_t>((seq >> (i * 8)) & 0xFF);
}

} // namespace aes128
