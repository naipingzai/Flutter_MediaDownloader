// jsonw.h —— 极简 JSON 写入辅助（解析器产出统一 JSON 结果用）
#pragma once

#include <cstdint>
#include <string>

namespace jsonw {

// JSON 字符串转义（含 UTF-8 直通）
inline std::string escape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            default:
                if (c < 0x20) {
                    char buf[8];
                    std::snprintf(buf, sizeof(buf), "\\u%04x", c);
                    out += buf;
                } else {
                    out.push_back(static_cast<char>(c));
                }
        }
    }
    return out;
}

inline std::string q(const std::string& s) {
    return "\"" + escape(s) + "\"";
}

// "key":"value" 片段（无前导逗号）
inline std::string kv(const std::string& key, const std::string& value) {
    return q(key) + ":" + q(value);
}

inline std::string knum(const std::string& key, int64_t value) {
    return q(key) + ":" + std::to_string(value);
}

} // namespace jsonw
