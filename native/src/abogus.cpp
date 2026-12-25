// abogus.cpp —— abogus.h 的转译单元 + 扩展函数
// sign_full_query: 在未签名 query 上补 uifid/timestamp/a_bogus/web_sign，产出最终 query

#include "core/abogus.h"

#include <random>

namespace mediadl {
// 从 urlutil.h 引入 strdup（此处声明避免循环 include）
char* mediadl_strdup(const std::string& s);
} // namespace mediadl

namespace abogus {

// 完整签名流程（对齐 CLI build_query + fetch_detail_json 的签名部分）
// input: 未签名 query（已 urlencode）；UA: 浏览器 UA
// output: normalized + uifid + timestamp + a_bogus + x-secsdk-web-signature
std::string sign_full_query(const std::string& query, const std::string& user_agent) {
    // 1. 从 cookie/query 提取或生成 uifid（这里 query 无 cookie，直接生成）
    std::string uifid;
    {
        unsigned char rnd[16];
        FILE* rf = std::fopen("/dev/urandom", "rb");
        if (rf) {
            if (std::fread(rnd, 1, 16, rf) != 16) {
                for (auto& v : rnd)
                    v = static_cast<unsigned char>(std::rand() & 0xFF);
            }
            std::fclose(rf);
        } else {
            for (auto& v : rnd)
                v = static_cast<unsigned char>(std::rand() & 0xFF);
        }
        rnd[6] = static_cast<unsigned char>((rnd[6] & 0x0F) | 0x40);
        rnd[8] = static_cast<unsigned char>((rnd[8] & 0x3F) | 0x80);
        char uuid[37];
        std::snprintf(uuid, sizeof(uuid),
                      "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
                      rnd[0], rnd[1], rnd[2], rnd[3], rnd[4], rnd[5], rnd[6], rnd[7], rnd[8],
                      rnd[9], rnd[10], rnd[11], rnd[12], rnd[13], rnd[14], rnd[15]);
        uifid = uuid;
    }

    // 2. 附加 uifid → 规范化 → a_bogus → web_sign
    std::string with_uifid = query + "&uifid=" + uifid;
    std::string normalized = normalize_query(with_uifid);
    std::string a_bogus = get_value(normalized, user_agent);
    std::string with_bogus = normalized + "&a_bogus=" + percent_encode(a_bogus, "*-._");
    auto signed_pair = web_sign(with_bogus, uifid);
    return signed_pair.first;
}

} // namespace abogus
