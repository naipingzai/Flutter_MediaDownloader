// crypto.h —— SM3 与 MD5 实现
// SM3 算法改编自 Evil0ctal/Douyin_TikTok_Download_API (Apache-2.0)
// 仅使用 32 位无符号整数运算，可在任意平台编译

#pragma once

#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

namespace crypto {

// ============================== SM3 ==============================
namespace sm3_detail {

constexpr uint32_t IV[8] = {0x7380166F, 0x4914B2B9, 0x172442D7, 0xDA8A0600,
                            0xA96F30BC, 0x163138AA, 0xE38DEE4D, 0xB0FB0E4E};
constexpr uint32_t T0 = 0x79CC4519;
constexpr uint32_t T1 = 0x7A879D8A;

// 32 位循环左移（bits=0 时直接返回，避免 >>32 未定义行为）
inline uint32_t rotl(uint32_t v, int bits) {
    bits &= 31;
    return bits ? ((v << bits) | (v >> (32 - bits))) : v;
}

inline uint32_t ff(int j, uint32_t x, uint32_t y, uint32_t z) {
    return j < 16 ? (x ^ y ^ z) : ((x & y) | (x & z) | (y & z));
}

inline uint32_t gg(int j, uint32_t x, uint32_t y, uint32_t z) {
    return j < 16 ? (x ^ y ^ z) : ((x & y) | ((~x) & z));
}

inline void compress(uint32_t state[8], const uint8_t block[64]) {
    uint32_t w[68], w1[64];
    for (int i = 0; i < 16; ++i) {
        w[i] = (uint32_t(block[i * 4]) << 24) | (uint32_t(block[i * 4 + 1]) << 16) |
               (uint32_t(block[i * 4 + 2]) << 8) | uint32_t(block[i * 4 + 3]);
    }
    for (int i = 16; i < 68; ++i) {
        uint32_t x = w[i - 16] ^ w[i - 9] ^ rotl(w[i - 3], 15);
        x = x ^ rotl(x, 15) ^ rotl(x, 23);
        w[i] = x ^ rotl(w[i - 13], 7) ^ w[i - 6];
    }
    for (int i = 0; i < 64; ++i)
        w1[i] = w[i] ^ w[i + 4];

    uint32_t a = state[0], b = state[1], c = state[2], d = state[3];
    uint32_t e = state[4], f = state[5], g = state[6], h = state[7];

    for (int j = 0; j < 64; ++j) {
        uint32_t t = (j < 16) ? T0 : T1;
        uint32_t ss1 = rotl(rotl(a, 12) + e + rotl(t, j), 7);
        uint32_t ss2 = ss1 ^ rotl(a, 12);
        uint32_t tt1 = ff(j, a, b, c) + d + ss2 + w1[j];
        uint32_t tt2 = gg(j, e, f, g) + h + ss1 + w[j];
        d = c;
        c = rotl(b, 9);
        b = a;
        a = tt1;
        h = g;
        g = rotl(f, 19);
        f = e;
        e = tt2 ^ rotl(tt2, 9) ^ rotl(tt2, 17);
    }

    state[0] ^= a;
    state[1] ^= b;
    state[2] ^= c;
    state[3] ^= d;
    state[4] ^= e;
    state[5] ^= f;
    state[6] ^= g;
    state[7] ^= h;
}

} // namespace sm3_detail

// 计算 SM3 摘要（32 字节）
inline std::vector<uint8_t> sm3_hash(const std::vector<uint8_t>& msg) {
    using namespace sm3_detail;
    uint32_t state[8];
    std::memcpy(state, IV, sizeof(state));

    std::vector<uint8_t> padded = msg;
    uint64_t bit_len = uint64_t(msg.size()) * 8;
    padded.push_back(0x80);
    while (padded.size() % 64 != 56)
        padded.push_back(0x00);
    for (int i = 7; i >= 0; --i)
        padded.push_back(uint8_t((bit_len >> (i * 8)) & 0xFF));

    for (size_t off = 0; off < padded.size(); off += 64) {
        compress(state, padded.data() + off);
    }

    std::vector<uint8_t> out(32);
    for (int i = 0; i < 8; ++i) {
        out[i * 4 + 0] = uint8_t((state[i] >> 24) & 0xFF);
        out[i * 4 + 1] = uint8_t((state[i] >> 16) & 0xFF);
        out[i * 4 + 2] = uint8_t((state[i] >> 8) & 0xFF);
        out[i * 4 + 3] = uint8_t(state[i] & 0xFF);
    }
    return out;
}

inline std::vector<uint8_t> to_bytes(const std::string& s) {
    return std::vector<uint8_t>(s.begin(), s.end());
}

// SM3(str) -> 32 个整数
inline std::vector<int> sm3_to_array(const std::string& text) {
    auto digest = sm3_hash(to_bytes(text));
    return std::vector<int>(digest.begin(), digest.end());
}

// SM3(bytes) -> 32 个整数
inline std::vector<int> sm3_to_array(const std::vector<uint8_t>& data) {
    auto digest = sm3_hash(data);
    return std::vector<int>(digest.begin(), digest.end());
}

// ============================== MD5 ==============================
namespace md5_detail {

constexpr uint32_t S[64] = {7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
                            5, 9,  14, 20, 5, 9,  14, 20, 5, 9,  14, 20, 5, 9,  14, 20,
                            4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
                            6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21};

constexpr uint32_t K[64] = {
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391};

inline uint32_t rotl(uint32_t v, int bits) {
    return (v << bits) | (v >> (32 - bits));
}

} // namespace md5_detail

// 计算 MD5 十六进制字符串（小写，32 字符）
inline std::string md5_hex(const std::string& input) {
    using namespace md5_detail;
    uint32_t a0 = 0x67452301, b0 = 0xefcdab89, c0 = 0x98badcfe, d0 = 0x10325476;

    std::vector<uint8_t> msg(input.begin(), input.end());
    uint64_t bit_len = uint64_t(msg.size()) * 8;
    msg.push_back(0x80);
    while (msg.size() % 64 != 56)
        msg.push_back(0x00);
    for (int i = 0; i < 8; ++i)
        msg.push_back(uint8_t((bit_len >> (i * 8)) & 0xFF));

    for (size_t off = 0; off < msg.size(); off += 64) {
        uint32_t m[16];
        for (int i = 0; i < 16; ++i) {
            m[i] = uint32_t(msg[off + i * 4]) | (uint32_t(msg[off + i * 4 + 1]) << 8) |
                   (uint32_t(msg[off + i * 4 + 2]) << 16) | (uint32_t(msg[off + i * 4 + 3]) << 24);
        }
        uint32_t A = a0, B = b0, C = c0, D = d0;
        for (int i = 0; i < 64; ++i) {
            uint32_t F;
            int g;
            if (i < 16) {
                F = (B & C) | ((~B) & D);
                g = i;
            } else if (i < 32) {
                F = (D & B) | ((~D) & C);
                g = (5 * i + 1) % 16;
            } else if (i < 48) {
                F = B ^ C ^ D;
                g = (3 * i + 5) % 16;
            } else {
                F = C ^ (B | (~D));
                g = (7 * i) % 16;
            }
            uint32_t tmp = D;
            D = C;
            C = B;
            B = B + rotl(A + F + K[i] + m[g], int(S[i]));
            A = tmp;
        }
        a0 += A;
        b0 += B;
        c0 += C;
        d0 += D;
    }

    auto hex32 = [](uint32_t v) {
        std::string s;
        const char* digits = "0123456789abcdef";
        for (int i = 0; i < 4; ++i) {
            uint8_t b = uint8_t((v >> (i * 8)) & 0xFF);
            s.push_back(digits[b >> 4]);
            s.push_back(digits[b & 0x0F]);
        }
        return s;
    };
    return hex32(a0) + hex32(b0) + hex32(c0) + hex32(d0);
}

} // namespace crypto
