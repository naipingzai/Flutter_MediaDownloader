// mdlhls.h —— m3u8 解析器（算法移植自 MediaDownloader-CLI hls/src/main.cpp）
// 主播放列表选最高码率 / 媒体列表分片 / EXT-X-KEY 加密信息 / EXT-X-MAP 初始化段
#pragma once

#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "core/jsonw.h"

namespace mediadl {
namespace hls {

// 相对 URL 解析为绝对 URL
inline std::string resolve_url(const std::string& base, const std::string& rel) {
    if (rel.rfind("http://", 0) == 0 || rel.rfind("https://", 0) == 0)
        return rel;
    if (!rel.empty() && rel[0] == '/') {
        size_t scheme = base.find("://");
        if (scheme == std::string::npos)
            return rel;
        size_t host_end = base.find('/', scheme + 3);
        std::string origin = host_end == std::string::npos ? base : base.substr(0, host_end);
        return origin + rel;
    }
    size_t slash = base.find_last_of('/');
    if (slash == std::string::npos)
        return rel;
    return base.substr(0, slash + 1) + rel;
}

// m3u8 内容 → 结构化 JSON
// {"master":0/1,"best_variant":"url","media_sequence":N,"init":"url"|"",
//  "segments":[{"url","key_method","key_uri","key_iv","key_seq"}...]}
// 每个分片携带生效的密钥信息（KEY 行后到下一个 KEY 行之前的分片共用）。
// key_iv 为十六进制串（无 0x 前缀）；无显式 IV 时 key_seq 为 media sequence，
// 由解密方用 seq 大端 16 字节作 IV。
inline std::string parse(const std::string& content, const std::string& base_url) {
    using namespace jsonw;

    std::vector<std::string> lines;
    {
        std::string cur;
        for (char c : content) {
            if (c == '\n') {
                if (!cur.empty() && cur.back() == '\r')
                    cur.pop_back();
                lines.push_back(cur);
                cur.clear();
            } else {
                cur.push_back(c);
            }
        }
        if (!cur.empty())
            lines.push_back(cur);
    }

    bool master = content.find("#EXT-X-STREAM-INF") != std::string::npos;
    int64_t media_sequence = 0;
    {
        size_t p = content.find("#EXT-X-MEDIA-SEQUENCE:");
        if (p != std::string::npos)
            media_sequence = std::atol(content.c_str() + p + std::strlen("#EXT-X-MEDIA-SEQUENCE:"));
    }

    if (master) {
        long cur_bw = -1, top_bw = -1;
        std::string top_url;
        for (const auto& raw : lines) {
            size_t b = raw.find_first_not_of(" \t");
            if (b == std::string::npos)
                continue;
            std::string line = raw.substr(b);
            if (line.rfind("#EXT-X-STREAM-INF", 0) == 0) {
                size_t bp = line.find("BANDWIDTH=");
                cur_bw = bp != std::string::npos ? std::atol(line.c_str() + bp + 10) : 0;
            } else if (!line.empty() && line[0] != '#' && cur_bw >= 0) {
                if (cur_bw > top_bw) {
                    top_bw = cur_bw;
                    top_url = resolve_url(base_url, line);
                }
                cur_bw = -1;
            }
        }
        return "{\"master\":1," + kv("best_variant", top_url) + "," +
               knum("media_sequence", media_sequence) + ",\"init\":\"\",\"segments\":[]}";
    }

    // 当前生效密钥
    std::string key_method, key_uri, key_iv_hex;
    bool has_key = false;
    std::string init_url;
    std::string segments;
    int64_t seq = media_sequence;

    auto attr_value = [](const std::string& line, const char* name) -> std::string {
        std::string needle = std::string(name) + "=";
        size_t p = line.find(needle);
        if (p == std::string::npos)
            return "";
        size_t s = p + needle.size();
        if (s < line.size() && line[s] == '"') {
            size_t e = line.find('"', s + 1);
            return e == std::string::npos ? "" : line.substr(s + 1, e - s - 1);
        }
        size_t e = line.find(',', s);
        return e == std::string::npos ? line.substr(s) : line.substr(s, e - s);
    };

    for (const auto& raw : lines) {
        size_t b = raw.find_first_not_of(" \t");
        if (b == std::string::npos)
            continue;
        std::string line = raw.substr(b);
        if (line.rfind("#EXT-X-KEY", 0) == 0) {
            key_method = attr_value(line, "METHOD");
            key_uri = attr_value(line, "URI");
            key_iv_hex = attr_value(line, "IV");
            has_key = !key_method.empty() && key_method != "NONE";
            if (!has_key) {
                key_method.clear();
                key_uri.clear();
                key_iv_hex.clear();
            }
            continue;
        }
        if (line.rfind("#EXT-X-MAP", 0) == 0) {
            std::string u = attr_value(line, "URI");
            if (!u.empty())
                init_url = resolve_url(base_url, u);
            continue;
        }
        if (line[0] == '#')
            continue;
        if (!segments.empty())
            segments += ",";
        segments += "{" + kv("url", resolve_url(base_url, line)) + "," +
                    kv("key_method", has_key ? key_method : "") + "," +
                    kv("key_uri", has_key ? resolve_url(base_url, key_uri) : "") + "," +
                    kv("key_iv", has_key ? key_iv_hex : "") + "," +
                    knum("key_seq", seq) + "}";
        ++seq;
    }

    return "{\"master\":0,\"best_variant\":\"\"," + knum("media_sequence", media_sequence) + "," +
           kv("init", init_url) + ",\"segments\":[" + segments + "]}";
}

} // namespace hls
} // namespace mediadl
