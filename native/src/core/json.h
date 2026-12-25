// json.h —— 轻量 JSON 解析器
// 支持常规结构：对象/数组/字符串/数字/布尔/null

#pragma once

#include <cctype>
#include <cstdint>
#include <map>
#include <memory>
#include <stdexcept>
#include <string>
#include <vector>

namespace mini_json {

struct Value;
using ValuePtr = std::shared_ptr<Value>;

enum class Type { Null, Bool, Number, String, Array, Object };

struct Value {
    Type type = Type::Null;
    bool b = false;
    double num = 0;
    bool is_int = false;
    int64_t inum = 0;
    std::string str;
    std::vector<ValuePtr> arr;
    std::vector<std::pair<std::string, ValuePtr>> obj; // 保持顺序，允许重复键

    // ---- 访问器 ----
    bool is_null() const {
        return type == Type::Null;
    }
    bool is_obj() const {
        return type == Type::Object;
    }
    bool is_arr() const {
        return type == Type::Array;
    }
    bool is_str() const {
        return type == Type::String;
    }

    // 取对象成员；不存在返回 nullptr
    ValuePtr get(const std::string& key) const {
        if (type != Type::Object)
            return nullptr;
        for (const auto& kv : obj) {
            if (kv.first == key)
                return kv.second;
        }
        return nullptr;
    }

    // 按路径取值：get_path({"aweme_detail", "video"})
    // 逐层查找对象成员，任一层缺失返回空指针
    ValuePtr get_path(const std::vector<std::string>& path) const {
        const Value* p = this;
        ValuePtr last;
        for (const auto& key : path) {
            if (!p || p->type != Type::Object)
                return nullptr;
            ValuePtr next;
            for (const auto& kv : p->obj) {
                if (kv.first == key) {
                    next = kv.second;
                    break;
                }
            }
            if (!next)
                return nullptr;
            last = next;
            p = next.get();
        }
        return last;
    }

    // 字符串值（非字符串返回空）
    std::string as_str() const {
        return type == Type::String ? str : "";
    }
    // 数字值（字符串数字也尝试解析）
    int64_t as_int() const {
        if (type == Type::Bool)
            return b ? 1 : 0;
        if (type == Type::Number)
            return is_int ? inum : int64_t(num);
        if (type == Type::String) {
            try {
                return std::stoll(str);
            } catch (...) {
                return 0;
            }
        }
        return 0;
    }
    std::string as_str_or_num() const {
        if (type == Type::String)
            return str;
        if (type == Type::Number) {
            if (is_int)
                return std::to_string(inum);
            return std::to_string(num);
        }
        return "";
    }
};

// ============================== 解析器 ==============================

class Parser {
public:
    explicit Parser(const std::string& text)
        : s_(text) {}

    ValuePtr parse() {
        skip_ws();
        ValuePtr v = parse_value();
        return v;
    }

private:
    const std::string& s_;
    size_t i_ = 0;

    void skip_ws() {
        while (i_ < s_.size() &&
               (s_[i_] == ' ' || s_[i_] == '\t' || s_[i_] == '\n' || s_[i_] == '\r'))
            ++i_;
    }

    char peek() const {
        return i_ < s_.size() ? s_[i_] : '\0';
    }

    ValuePtr parse_value() {
        skip_ws();
        char c = peek();
        switch (c) {
            case '{':
                return parse_object();
            case '[':
                return parse_array();
            case '"':
                return parse_string();
            case 't':
                return parse_literal("true", true);
            case 'f':
                return parse_literal("false", false);
            case 'n':
                return parse_null();
            default:
                return parse_number();
        }
    }

    ValuePtr parse_object() {
        auto v = std::make_shared<Value>();
        v->type = Type::Object;
        ++i_; // {
        skip_ws();
        if (peek() == '}') {
            ++i_;
            return v;
        }
        while (i_ < s_.size()) {
            skip_ws();
            if (peek() != '"')
                break;
            auto key = parse_string();
            skip_ws();
            if (peek() == ':')
                ++i_;
            auto val = parse_value();
            v->obj.emplace_back(key->str, val);
            skip_ws();
            if (peek() == ',') {
                ++i_;
                continue;
            }
            if (peek() == '}') {
                ++i_;
                break;
            }
            break;
        }
        return v;
    }

    ValuePtr parse_array() {
        auto v = std::make_shared<Value>();
        v->type = Type::Array;
        ++i_; // [
        skip_ws();
        if (peek() == ']') {
            ++i_;
            return v;
        }
        while (i_ < s_.size()) {
            auto val = parse_value();
            v->arr.push_back(val);
            skip_ws();
            if (peek() == ',') {
                ++i_;
                continue;
            }
            if (peek() == ']') {
                ++i_;
                break;
            }
            break;
        }
        return v;
    }

    ValuePtr parse_string() {
        auto v = std::make_shared<Value>();
        v->type = Type::String;
        ++i_; // "
        while (i_ < s_.size()) {
            char c = s_[i_];
            if (c == '"') {
                ++i_;
                break;
            }
            if (c == '\\' && i_ + 1 < s_.size()) {
                char e = s_[i_ + 1];
                i_ += 2;
                switch (e) {
                    case 'n':
                        v->str.push_back('\n');
                        break;
                    case 't':
                        v->str.push_back('\t');
                        break;
                    case 'r':
                        v->str.push_back('\r');
                        break;
                    case 'b':
                        v->str.push_back('\b');
                        break;
                    case 'f':
                        v->str.push_back('\f');
                        break;
                    case '/':
                        v->str.push_back('/');
                        break;
                    case '\\':
                        v->str.push_back('\\');
                        break;
                    case '"':
                        v->str.push_back('"');
                        break;
                    case 'u': {
                        // \uXXXX → UTF-8（含代理对）
                        auto hex4 = [&](size_t pos) -> uint32_t {
                            uint32_t r = 0;
                            for (int k = 0; k < 4 && pos + k < s_.size(); ++k) {
                                char h = s_[pos + k];
                                r <<= 4;
                                if (h >= '0' && h <= '9')
                                    r |= uint32_t(h - '0');
                                else if (h >= 'a' && h <= 'f')
                                    r |= uint32_t(h - 'a' + 10);
                                else if (h >= 'A' && h <= 'F')
                                    r |= uint32_t(h - 'A' + 10);
                            }
                            return r;
                        };
                        uint32_t cp = hex4(i_);
                        i_ += 4;
                        if (cp >= 0xD800 && cp <= 0xDBFF && i_ + 1 < s_.size() && s_[i_] == '\\' &&
                            s_[i_ + 1] == 'u') {
                            i_ += 2;
                            uint32_t lo = hex4(i_);
                            i_ += 4;
                            cp = 0x10000 + ((cp - 0xD800) << 10) + (lo - 0xDC00);
                        }
                        append_utf8(v->str, cp);
                        break;
                    }
                    default:
                        v->str.push_back(e);
                        break;
                }
                continue;
            }
            v->str.push_back(c);
            ++i_;
        }
        return v;
    }

    static void append_utf8(std::string& out, uint32_t cp) {
        if (cp < 0x80) {
            out.push_back(char(cp));
        } else if (cp < 0x800) {
            out.push_back(char(0xC0 | (cp >> 6)));
            out.push_back(char(0x80 | (cp & 0x3F)));
        } else if (cp < 0x10000) {
            out.push_back(char(0xE0 | (cp >> 12)));
            out.push_back(char(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(char(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(char(0xF0 | (cp >> 18)));
            out.push_back(char(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(char(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(char(0x80 | (cp & 0x3F)));
        }
    }

    ValuePtr parse_number() {
        auto v = std::make_shared<Value>();
        v->type = Type::Number;
        size_t start = i_;
        bool is_float = false;
        if (peek() == '-' || peek() == '+')
            ++i_;
        while (i_ < s_.size()) {
            char c = s_[i_];
            if (c >= '0' && c <= '9') {
                ++i_;
            } else if (c == '.' || c == 'e' || c == 'E' || c == '+' || c == '-') {
                if (c == '.' || c == 'e' || c == 'E')
                    is_float = true;
                ++i_;
            } else {
                break;
            }
        }
        std::string num_str = s_.substr(start, i_ - start);
        try {
            if (!is_float) {
                v->inum = std::stoll(num_str);
                v->is_int = true;
                v->num = double(v->inum);
            } else {
                v->num = std::stod(num_str);
            }
        } catch (...) {
            v->num = 0;
        }
        return v;
    }

    ValuePtr parse_literal(const char* lit, bool bv) {
        size_t len = std::strlen(lit);
        if (s_.compare(i_, len, lit) == 0)
            i_ += len;
        auto v = std::make_shared<Value>();
        v->type = Type::Bool;
        v->b = bv;
        return v;
    }

    ValuePtr parse_null() {
        if (s_.compare(i_, 4, "null") == 0)
            i_ += 4;
        return std::make_shared<Value>();
    }
};

// 按点路径取节点："aweme_detail.video.play_addr.url_list[0]"
inline ValuePtr resolve_path(const ValuePtr& root, const std::string& dotted) {
    if (!root)
        return nullptr;
    ValuePtr cur = root;
    std::string part;
    auto step = [&cur](const std::string& seg) {
        // 数组索引
        if (seg.size() >= 2 && seg.front() == '[' && seg.back() == ']') {
            long idx = std::strtol(seg.c_str() + 1, nullptr, 10);
            if (idx < 0 || !cur || static_cast<size_t>(idx) >= cur->arr.size())
                return false;
            cur = cur->arr[static_cast<size_t>(idx)];
            return true;
        }
        auto next = cur->get(seg);
        if (!next)
            return false;
        cur = next;
        return true;
    };
    for (size_t i = 0; i <= dotted.size(); ++i) {
        if (i == dotted.size() || dotted[i] == '.') {
            if (part.empty())
                continue;
            if (!step(part))
                return nullptr;
            part.clear();
            continue;
        }
        if (dotted[i] == '[') {
            if (!part.empty()) {
                if (!step(part))
                    return nullptr;
                part.clear();
            }
            size_t close = dotted.find(']', i);
            if (close == std::string::npos)
                return nullptr;
            part = dotted.substr(i, close - i + 1);
            if (!step(part))
                return nullptr;
            part.clear();
            i = close;
            continue;
        }
        part.push_back(dotted[i]);
    }
    return cur;
}

inline ValuePtr parse(const std::string& text) {
    return Parser(text).parse();
}

} // namespace mini_json
