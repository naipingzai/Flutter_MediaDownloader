// abogus.h —— 抖音 a_bogus 签名 + x-secsdk-web-signature 签名
// 原始算法改编自 Evil0ctal/Douyin_TikTok_Download_API (Apache-2.0)

#pragma once

#include <cstdint>
#include <ctime>
#include <cstdio>
#include <random>
#include <string>
#include <vector>

#include "crypto.h"

namespace abogus {

// 当前 Unix 毫秒时间戳（MSVC 无 clock_gettime，走 C11 timespec_get）
inline uint64_t realtime_unix_ms() {
#if defined(_WIN32)
    struct timespec ts;
    timespec_get(&ts, TIME_UTC);
#else
    struct timespec ts;
    clock_gettime(CLOCK_REALTIME, &ts);
#endif
    return uint64_t(ts.tv_sec) * 1000ULL + uint64_t(ts.tv_nsec) / 1000000ULL;
}

// ============================== 常量 ==============================

// 两套字母表：s4 编码最终签名，s3 编码进入第三个摘要的 User-Agent
inline const std::string ALPHABET_S3 =
    "ckdp1h4ZKsUB80/Mfvw36XIgR25+WQAlEi7NLboqYTOPuzmFjJnryx9HVGDaStCe";
inline const std::string ALPHABET_S4 =
    "Dkdpgh2ZmsQB80/MfvV36XI1R45-WUAlEixNLwoqYTOPuzKFjJnry79HbGcaStCe";

inline const std::string SALT = "dhzx"; // 哈希前附加在 query/body 末尾
constexpr int HEADER_MAGIC0 = 3;        // 签名头部两个明文字节
constexpr int HEADER_MAGIC1 = 82;
constexpr int PAYLOAD_KEY = 0xD3; // 单字节载荷密钥
constexpr uint64_t FORTNIGHT_EPOCH_MS = 1721836800000ULL;
constexpr int PAGE_ID = 6241;
constexpr int AID = 6383;

constexpr int NOISE_MASKS[3] = {0x91, 0x42, 0x2C};
constexpr int DATA_MASKS[3] = {0x6E, 0xBD, 0xD3};

// SDK 版本块 (1,0,1,0)
constexpr int SDK_VER0 = 1, SDK_VER1 = 0, SDK_VER2 = 1, SDK_VER3 = 0;

// 未被篡改的浏览器环境报告值
constexpr int ENV_FLAGS = 1;
constexpr int DETECT_FLAGS = 14;
constexpr int NR_FLAGS = 0x21;
constexpr int TRIPWIRE_LOCKED = 3;
constexpr int CALL_BUCKET = 6;
constexpr int TRIPWIRE_SET = 0xB2;
constexpr int TRIPWIRE_FREE = 0x4D;

inline const std::string DEFAULT_BROWSER_INFO = "1536|742|1536|864|1536|864|1536|864|MacIntel";

// 五十个标量字段的固定排列顺序
inline const std::vector<std::string> FIELD_ORDER = {
    "L34", "L44", "L56", "L61", "L73", "L29", "L70", "L45", "L35", "L49", "L38", "L66", "L51",
    "L68", "L28", "L48", "L64", "L47", "L30", "L71", "L26", "L55", "L31", "L69", "L59", "L40",
    "L62", "L63", "L27", "L72", "L41", "L74", "L57", "L52", "L42", "L39", "L33", "L67", "L53",
    "L43", "L65", "L46", "L36", "L24", "L60", "L32", "L79", "L80", "L84", "L85"};

// 三条哈希链：slots 为字段名，indices 为摘要下标，canary 为哨兵三元组
struct DigestChain {
    std::vector<std::string> slots;
    int idx0, idx1;
    int canary_offset, canary_sentinel, canary_fallback;
};

inline const DigestChain CHAIN_QUERY = {{"L48", "L49", "L51"}, 9, 18, 3, 11, 12};
inline const DigestChain CHAIN_BODY = {{"L52", "L53", "L55"}, 10, 19, 4, 8, 9};
inline const DigestChain CHAIN_UA = {{"L56", "L57", "L59"}, 11, 21, 5, 12, 13};

// ============================== 工具函数 ==============================

// 按 SDK 的 charCodeAt 规则把字符串转为字节：
// 逐 UTF-16 码元读取，< U+0100 输出一字节，否则输出两大端字节
inline std::vector<uint8_t> js_bytes(const std::string& text) {
    // 先解码 UTF-8 为码点，再转 UTF-16 码元
    std::vector<uint16_t> units;
    size_t i = 0;
    while (i < text.size()) {
        unsigned char c = static_cast<unsigned char>(text[i]);
        uint32_t cp = 0;
        int extra = 0;
        if (c < 0x80) {
            cp = c;
        } else if ((c & 0xE0) == 0xC0) {
            cp = c & 0x1F;
            extra = 1;
        } else if ((c & 0xF0) == 0xE0) {
            cp = c & 0x0F;
            extra = 2;
        } else if ((c & 0xF8) == 0xF0) {
            cp = c & 0x07;
            extra = 3;
        } else {
            ++i;
            continue; // 非法字节跳过
        }
        if (i + size_t(extra) >= text.size())
            break;
        for (int k = 1; k <= extra; ++k) {
            cp = (cp << 6) | (static_cast<unsigned char>(text[i + k]) & 0x3F);
        }
        i += size_t(extra) + 1;
        if (cp >= 0x10000) {
            cp -= 0x10000;
            units.push_back(uint16_t(0xD800 + (cp >> 10)));
            units.push_back(uint16_t(0xDC00 + (cp & 0x3FF)));
        } else {
            units.push_back(uint16_t(cp));
        }
    }

    std::vector<uint8_t> out;
    for (uint16_t code : units) {
        if (code & 0xFF00)
            out.push_back(uint8_t((code >> 8) & 0xFF));
        out.push_back(uint8_t(code & 0xFF));
    }
    return out;
}

// value 的小端字节
inline std::vector<int> le_bytes(uint64_t value, int count) {
    std::vector<int> out;
    for (int i = 0; i < count; ++i)
        out.push_back(int((value >> (8 * i)) & 0xFF));
    return out;
}

// SDK 的非标准 RC4：S 盒降序初始化，密钥调度使用乘法
inline std::vector<uint8_t> rc4(const std::vector<uint8_t>& key, const std::vector<uint8_t>& data) {
    uint8_t box[256];
    for (int i = 0; i < 256; ++i)
        box[255 - i] = uint8_t(i);
    int j = 0;
    int klen = int(key.size());
    for (int i = 0; i < 256; ++i) {
        j = (j * box[i] + j + key[size_t(i % klen)]) % 256;
        uint8_t t = box[i];
        box[i] = box[j];
        box[j] = t;
    }
    std::vector<uint8_t> out(data.size());
    int a = 0, b = 0;
    for (size_t idx = 0; idx < data.size(); ++idx) {
        a = (a + 1) % 256;
        b = (b + box[a]) % 256;
        uint8_t t = box[a];
        box[a] = box[b];
        box[b] = t;
        out[idx] = data[idx] ^ box[(box[a] + box[b]) % 256];
    }
    return out;
}

// SDK 字母表上的 base64 编码，字面量 "=" 填充
inline std::string encode_base64(const std::vector<uint8_t>& data, const std::string& alphabet) {
    std::string out;
    for (size_t off = 0; off < data.size(); off += 3) {
        size_t remain = data.size() - off;
        size_t chunk = remain >= 3 ? 3 : remain;
        uint32_t block = uint32_t(data[off]) << 16;
        if (chunk >= 2)
            block |= uint32_t(data[off + 1]) << 8;
        if (chunk >= 3)
            block |= uint32_t(data[off + 2]);
        int digits[4] = {int((block >> 18) & 0x3F), int((block >> 12) & 0x3F),
                         int((block >> 6) & 0x3F), int(block & 0x3F)};
        for (size_t k = 0; k < chunk + 1; ++k)
            out.push_back(alphabet[digits[k]]);
    }
    size_t pad = (4 - out.size() % 4) % 4;
    out.append(pad, '=');
    return out;
}

// ============================== 摘要链 ==============================

// SM3(SM3(text + SALT))
inline std::vector<int> digest_of(const std::string& text) {
    auto first = crypto::sm3_to_array(text + SALT);
    std::string first_str;
    for (int v : first)
        first_str.push_back(char(v));
    return crypto::sm3_to_array(first_str);
}

// 第三条链：RC4 加密 User-Agent，base64 编码后做一次 SM3
inline std::vector<int> user_agent_digest(const std::string& user_agent) {
    std::vector<uint8_t> key = {uint8_t((ENV_FLAGS / 256) & 0xFF), uint8_t(ENV_FLAGS % 256),
                                uint8_t(DETECT_FLAGS % 256)};
    // 去掉首尾空白
    size_t b = user_agent.find_first_not_of(" \t\r\n");
    size_t e = user_agent.find_last_not_of(" \t\r\n");
    std::string ua = (b == std::string::npos) ? "" : user_agent.substr(b, e - b + 1);
    std::vector<uint8_t> raw = js_bytes(ua);
    for (auto& v : raw)
        v &= 0xFF;
    auto sealed = rc4(key, raw);
    std::string b64 = encode_base64(sealed, ALPHABET_S3);
    return crypto::sm3_to_array(b64);
}

inline int canary(const std::vector<int>& digest, int offset, int sentinel, int fallback) {
    for (size_t i = size_t(offset); i < digest.size(); ++i) {
        if (digest[i] != sentinel)
            return digest[i];
    }
    return fallback;
}

inline std::vector<int> chain_bytes(const DigestChain& chain, const std::vector<int>& digest) {
    return {digest[size_t(chain.idx0)], digest[size_t(chain.idx1)],
            canary(digest, chain.canary_offset, chain.canary_sentinel, chain.canary_fallback)};
}

// ============================== 掩码混流 ==============================

inline std::vector<int> mask_pair(int p0, int p1, std::mt19937& rng, int low = -1, int high = -1) {
    uint32_t noise = rng() % 65535u;
    if (low < 0)
        low = int(noise & 0xFF);
    if (high < 0)
        high = int((noise >> 8) & 0xFF);
    low &= 0xFF;
    high &= 0xFF;
    return {(low & 0xAA) | (p0 & 0x55), (low & 0x55) | (p0 & 0xAA), (high & 0xAA) | (p1 & 0x55),
            (high & 0x55) | (p1 & 0xAA)};
}

inline std::string family_of(const std::string& ua) {
    std::string lower;
    for (char c : ua)
        lower.push_back(char(std::tolower(static_cast<unsigned char>(c))));
    struct Band {
        const char* name;
        const char* band;
    };
    const Band bands[] = {{"edg", "edge"},
                          {"huawei", "huawei"},
                          {"firefox", "firefox"},
                          {"chrome", "chrome"},
                          {"safari", "safari"}};
    for (const auto& b : bands) {
        if (lower.find(b.name) != std::string::npos)
            return b.band;
    }
    return "other";
}

inline int header_noise(const std::string& ua, std::mt19937& rng) {
    std::string fam = family_of(ua);
    int base = 210;
    if (fam == "chrome")
        base = 0;
    else if (fam == "firefox")
        base = 40;
    else if (fam == "safari")
        base = 81;
    else if (fam == "edge")
        base = 125;
    else if (fam == "huawei")
        base = 170;
    return (base + int(double(rng() % 10000) / 10000.0 * 40)) & 0xFF;
}

inline int probe_noise(std::mt19937& rng) {
    int value = int(double(rng() % 10000) / 10000.0 * 240);
    return value > 109 ? value + value % 2 + 1 : value;
}

inline int tripwire_noise(std::mt19937& rng) {
    return (int(rng() % 255) & TRIPWIRE_FREE) | TRIPWIRE_SET;
}

// 三个数据字节与一个噪声字节混成四个载体字节
inline std::vector<uint8_t> expand_noise(const std::vector<uint8_t>& body, std::mt19937& rng) {
    std::vector<uint8_t> out;
    for (size_t off = 0; off < body.size(); off += 3) {
        size_t remain = body.size() - off;
        if (remain < 3) {
            out.push_back(body[off]);
            if (remain > 1 && body[off + 1])
                out.push_back(body[off + 1]);
            continue;
        }
        int noise = int(rng() % 1000) & 0xFF;
        for (int k = 0; k < 3; ++k) {
            out.push_back(
                uint8_t((noise & NOISE_MASKS[k]) | (body[off + size_t(k)] & DATA_MASKS[k])));
        }
        out.push_back(uint8_t((body[off] & NOISE_MASKS[0]) | (body[off + 1] & NOISE_MASKS[1]) |
                              (body[off + 2] & NOISE_MASKS[2])));
    }
    return out;
}

// ============================== 主算法 ==============================

// 计算一次请求的 a_bogus 值
inline std::string get_value(const std::string& query, const std::string& user_agent,
                             const std::string& body = "", uint64_t now_ms = 0) {
    std::mt19937 rng(std::random_device{}());
    if (now_ms == 0) {
        now_ms = realtime_unix_ms();
    }

    std::vector<int> dq = digest_of(query);
    std::vector<int> db = digest_of(body);
    std::vector<int> du = user_agent_digest(user_agent);

    uint64_t ink = now_ms - 1;
    uint64_t fortnights = (now_ms - FORTNIGHT_EPOCH_MS) / (1000ULL * 60 * 60 * 24 * 14);
    auto info_bytes = js_bytes(DEFAULT_BROWSER_INFO);
    std::string tail_src = std::to_string((now_ms + 3) & 0xFF) + ",";
    auto tail_bytes = js_bytes(tail_src);

    std::vector<int> fields(100, 0); // 按编号索引，仅用 L24..L85
    auto setf = [&fields](const char* name, int value) {
        int id = std::atoi(name + 1);
        if (id >= 0 && id < int(fields.size()))
            fields[size_t(id)] = value;
    };

    setf("L24", 41);
    setf("L26", int(fortnights));
    setf("L27", CALL_BUCKET);
    setf("L28", 3);
    setf("L35", ENV_FLAGS & 0xFF);
    setf("L36", (ENV_FLAGS / 256) & 0xFF);
    setf("L38", NR_FLAGS & 0xFF);
    setf("L39", (NR_FLAGS >> 8) & 0xFF);
    setf("L66", TRIPWIRE_LOCKED);
    setf("L79", int(info_bytes.size()) & 0xFF);
    setf("L80", (int(info_bytes.size()) >> 8) & 0xFF);
    setf("L84", int(tail_bytes.size()) & 0xFF);
    setf("L85", (int(tail_bytes.size()) >> 8) & 0xFF);

    auto now_le = le_bytes(now_ms, 6);
    for (int i = 0; i < 6; ++i)
        setf(("L" + std::to_string(29 + i)).c_str(), now_le[size_t(i)]);
    auto det_le = le_bytes(DETECT_FLAGS, 4);
    for (int i = 0; i < 4; ++i)
        setf(("L" + std::to_string(44 + i)).c_str(), det_le[size_t(i)]);
    for (int i = 0; i < 4; ++i)
        setf(("L" + std::to_string(40 + i)).c_str(), 0); // NR_TAG
    auto ink_le = le_bytes(ink, 6);
    for (int i = 0; i < 6; ++i)
        setf(("L" + std::to_string(60 + i)).c_str(), ink_le[size_t(i)]);
    auto page_le = le_bytes(PAGE_ID, 4);
    for (int i = 0; i < 4; ++i)
        setf(("L" + std::to_string(67 + i)).c_str(), page_le[size_t(i)]);
    auto aid_le = le_bytes(AID, 4);
    for (int i = 0; i < 4; ++i)
        setf(("L" + std::to_string(71 + i)).c_str(), aid_le[size_t(i)]);

    // 三条哈希链写入
    struct ChainRef {
        const DigestChain* chain;
        const std::vector<int>* digest;
    };
    ChainRef refs[3] = {{&CHAIN_QUERY, &dq}, {&CHAIN_BODY, &db}, {&CHAIN_UA, &du}};
    for (const auto& ref : refs) {
        auto written = chain_bytes(*ref.chain, *ref.digest);
        for (size_t k = 0; k < ref.chain->slots.size(); ++k) {
            setf(ref.chain->slots[k].c_str(), written[k]);
        }
    }

    // 版本块掩码
    std::vector<int> version;
    auto v01 = mask_pair(SDK_VER0, SDK_VER1, rng);
    version.insert(version.end(), v01.begin(), v01.end());
    auto v23 = mask_pair(SDK_VER2, SDK_VER3, rng, probe_noise(rng), tripwire_noise(rng));
    version.insert(version.end(), v23.begin(), v23.end());

    // 校验和
    int checksum = 0;
    for (int b : version)
        checksum ^= b;
    for (const auto& name : FIELD_ORDER) {
        int id = std::atoi(name.c_str() + 1);
        checksum ^= fields[size_t(id)];
    }

    std::vector<uint8_t> body_bytes;
    for (const auto& name : FIELD_ORDER) {
        int id = std::atoi(name.c_str() + 1);
        body_bytes.push_back(uint8_t(fields[size_t(id)]));
    }
    auto info2 = js_bytes(DEFAULT_BROWSER_INFO);
    body_bytes.insert(body_bytes.end(), info2.begin(), info2.end());
    std::string tail_src2 = std::to_string((now_ms + 3) & 0xFF) + ",";
    auto tail2 = js_bytes(tail_src2);
    body_bytes.insert(body_bytes.end(), tail2.begin(), tail2.end());
    body_bytes.push_back(uint8_t(checksum));

    auto header = mask_pair(HEADER_MAGIC0, HEADER_MAGIC1, rng, -1, header_noise(user_agent, rng));
    auto frame = expand_noise(body_bytes, rng);

    std::vector<uint8_t> sealed_in;
    for (int v : version)
        sealed_in.push_back(uint8_t(v));
    sealed_in.insert(sealed_in.end(), frame.begin(), frame.end());
    auto sealed = rc4({uint8_t(PAYLOAD_KEY)}, sealed_in);

    std::vector<uint8_t> final_in;
    for (int v : header)
        final_in.push_back(uint8_t(v));
    final_in.insert(final_in.end(), sealed.begin(), sealed.end());
    return encode_base64(final_in, ALPHABET_S4);
}

// ============================== WebSign ==============================

inline const std::string WEBSIGN_SALT = "A96D855A08C0A9707F8BEF0D9A527E4E";

// 百分号编码，safe 字符不转义
inline std::string percent_encode(const std::string& s, const std::string& safe) {
    static const char* HEX = "0123456789ABCDEF";
    std::string out;
    for (unsigned char c : s) {
        if (std::isalnum(c) || safe.find(char(c)) != std::string::npos) {
            out.push_back(char(c));
        } else {
            out.push_back('%');
            out.push_back(HEX[c >> 4]);
            out.push_back(HEX[c & 0x0F]);
        }
    }
    return out;
}

// 百分号解码（保留字面 + 号）
inline std::string percent_decode(const std::string& s) {
    std::string out;
    for (size_t i = 0; i < s.size(); ++i) {
        if (s[i] == '%' && i + 2 < s.size()) {
            auto hexval = [](char c) -> int {
                if (c >= '0' && c <= '9')
                    return c - '0';
                if (c >= 'a' && c <= 'f')
                    return c - 'a' + 10;
                if (c >= 'A' && c <= 'F')
                    return c - 'A' + 10;
                return -1;
            };
            int h = hexval(s[i + 1]), l = hexval(s[i + 2]);
            if (h >= 0 && l >= 0) {
                out.push_back(char(h * 16 + l));
                i += 2;
                continue;
            }
        }
        out.push_back(s[i]);
    }
    return out;
}

using Pairs = std::vector<std::pair<std::string, std::string>>;

inline Pairs query_pairs(const std::string& query) {
    Pairs pairs;
    size_t start = 0;
    while (start <= query.size()) {
        size_t amp = query.find('&', start);
        std::string part =
            query.substr(start, amp == std::string::npos ? std::string::npos : amp - start);
        if (!part.empty()) {
            size_t eq = part.find('=');
            std::string name = eq == std::string::npos ? part : part.substr(0, eq);
            std::string value = eq == std::string::npos ? "" : part.substr(eq + 1);
            pairs.emplace_back(percent_decode(name), percent_decode(value));
        }
        if (amp == std::string::npos)
            break;
        start = amp + 1;
    }
    return pairs;
}

inline std::string encode_pairs(const Pairs& pairs) {
    std::string out;
    for (size_t i = 0; i < pairs.size(); ++i) {
        if (i)
            out.push_back('&');
        out += percent_encode(pairs[i].first, "*-._");
        out.push_back('=');
        out += percent_encode(pairs[i].second, "*-._");
    }
    return out;
}

inline std::string normalize_query(const std::string& query) {
    return encode_pairs(query_pairs(query));
}

// 追加 timestamp 并计算 x-secsdk-web-signature，返回 (signed_query, signature)
inline std::pair<std::string, std::string> web_sign(const std::string& query,
                                                    const std::string& uifid,
                                                    uint64_t timestamp = 0) {
    if (timestamp == 0) {
        timestamp = realtime_unix_ms() / 1000ULL;
    }
    std::string stamp = std::to_string(timestamp);
    Pairs pairs = query_pairs(query);
    bool has_uifid = false;
    for (const auto& p : pairs) {
        if (p.first == "uifid") {
            has_uifid = true;
            break;
        }
    }
    if (!has_uifid)
        pairs.emplace_back("uifid", uifid);
    pairs.emplace_back("timestamp", stamp);
    std::string hashed = encode_pairs(pairs);
    std::string signature =
        crypto::md5_hex(uifid + "_" + stamp + "_" + WEBSIGN_SALT + "_" + hashed);
    return {hashed + "&x-secsdk-web-signature=" + signature, signature};
}

// ============================== 完整签名流程 ==============================

// 在未签名 query 上补 uifid + timestamp + a_bogus + x-secsdk-web-signature，
// 返回最终可直接请求的 query（定义在 src/abogus.cpp）
std::string sign_full_query(const std::string& query, const std::string& user_agent);

} // namespace abogus
