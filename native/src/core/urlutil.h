// urlutil.h —— URL / 文件名 / 分享链接解析（header-only）
#pragma once

#include <cctype>
#include <cstdlib>
#include <cstring>
#include <string>

namespace mediadl {

// strdup 语义的内存分配（api.cpp / 测试共用）
inline char* mediadl_strdup(const std::string& s) {
    char* p = static_cast<char*>(std::malloc(s.size() + 1));
    if (!p)
        return nullptr;
    std::memcpy(p, s.c_str(), s.size() + 1);
    return p;
}

namespace urlutil {

// 抖音 aweme_id 提取
inline std::string extract_aweme_id(const std::string& text) {
    static const char* keys[] = {"/video/",       "/note/",       "/slides/",
                                 "/share/video/", "/share/note/", "/share/slides/"};
    for (const char* key : keys) {
        size_t pos = text.find(key);
        if (pos != std::string::npos) {
            size_t start = pos + std::strlen(key);
            size_t end = start;
            while (end < text.size() && std::isdigit(static_cast<unsigned char>(text[end])))
                ++end;
            if (end - start >= 15)
                return text.substr(start, end - start);
        }
    }
    // 兼容带查询参数的作品链接：?modal_id= / aweme_id= / item_id= / video_id=
    static const char* query_keys[] = {"modal_id=", "aweme_id=", "item_id=", "video_id="};
    for (const char* key : query_keys) {
        size_t pos = text.find(key);
        if (pos == std::string::npos)
            continue;
        size_t start = pos + std::strlen(key);
        size_t end = start;
        while (end < text.size() && std::isdigit(static_cast<unsigned char>(text[end])))
            ++end;
        if (end - start >= 15)
            return text.substr(start, end - start);
    }
    std::string digits;
    for (char c : text) {
        if (std::isspace(static_cast<unsigned char>(c)))
            continue;
        if (!std::isdigit(static_cast<unsigned char>(c)))
            return "";
        digits.push_back(c);
    }
    if (digits.size() >= 15 && digits.size() <= 25)
        return digits;
    return "";
}

// 小红书 note_id 提取（24 位 hex）
inline std::string extract_note_id(const std::string& text) {
    static const char* keys[] = {"/explore/", "/discovery/item/", "/note/"};
    auto is_hex = [](char c) { return std::isxdigit(static_cast<unsigned char>(c)); };
    for (const char* key : keys) {
        size_t pos = text.find(key);
        if (pos == std::string::npos)
            continue;
        size_t start = pos + std::strlen(key);
        size_t end = start;
        while (end < text.size() && is_hex(text[end]))
            ++end;
        if (end - start >= 20)
            return text.substr(start, end - start);
    }
    std::string hex;
    for (char c : text) {
        if (std::isspace(static_cast<unsigned char>(c)))
            continue;
        if (!is_hex(c))
            return "";
        hex.push_back(c);
    }
    if (hex.size() >= 20 && hex.size() <= 32)
        return hex;
    return "";
}

// 文件名清理（非法字符 -> '_'，UTF-8 边界截断）
inline std::string sanitize_filename(const std::string& name, int max_bytes) {
    static const char* illegal = "/\\:*?\"<>|\r\n\t";
    std::string out = name;
    for (char& c : out) {
        if (std::strchr(illegal, c))
            c = '_';
    }
    size_t b = out.find_first_not_of(" .");
    size_t e = out.find_last_not_of(" .");
    if (b == std::string::npos)
        return "untitled";
    out = out.substr(b, e - b + 1);
    if (max_bytes > 0) {
        int bytes = 0;
        size_t cut = 0;
        size_t i = 0;
        while (i < out.size()) {
            unsigned char c = static_cast<unsigned char>(out[i]);
            int step = 1;
            if ((c & 0xE0) == 0xC0)
                step = 2;
            else if ((c & 0xF0) == 0xE0)
                step = 3;
            else if ((c & 0xF8) == 0xF0)
                step = 4;
            if (i + step > out.size() || bytes + step > max_bytes)
                break;
            i += step;
            bytes += step;
            cut = i;
        }
        out = out.substr(0, cut);
        e = out.find_last_not_of(" .");
        if (e != std::string::npos)
            out = out.substr(0, e + 1);
    }
    return out.empty() ? "untitled" : out;
}

} // namespace urlutil
} // namespace mediadl
