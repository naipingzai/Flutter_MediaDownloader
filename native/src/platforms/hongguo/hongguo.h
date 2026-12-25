// mdlhg.h —— 短剧解析器（算法移植自 MediaDownloader-CLI hongguo/src/main.cpp）
// 红果 _ROUTER_DATA / ReelShort 与 DramaBox __NEXT_DATA__ / ld+json 直链
#pragma once

#include <cstring>
#include <string>

#include "core/json.h"
#include "core/jsonw.h"

namespace mediadl {
namespace hg {

inline const char* kUA =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36";

// ============================== HTML 数据提取 ==============================

// 括号配对提取完整 JSON 对象（字符串感知，支持转义）
inline std::string extract_balanced_json(const std::string& html, size_t start) {
    int depth = 0;
    bool in_str = false, esc = false;
    for (size_t i = start; i < html.size(); ++i) {
        char c = html[i];
        if (in_str) {
            if (esc)
                esc = false;
            else if (c == '\\')
                esc = true;
            else if (c == '"')
                in_str = false;
            continue;
        }
        if (c == '"')
            in_str = true;
        else if (c == '{')
            ++depth;
        else if (c == '}') {
            if (--depth == 0)
                return html.substr(start, i - start + 1);
        }
    }
    return "";
}

// _ROUTER_DATA = { ... }
inline std::string extract_router_json(const std::string& html) {
    size_t marker = html.find("_ROUTER_DATA");
    if (marker == std::string::npos)
        return "";
    size_t eq = html.find('=', marker);
    if (eq == std::string::npos)
        return "";
    size_t start = html.find('{', eq);
    if (start == std::string::npos)
        return "";
    return extract_balanced_json(html, start);
}

// __NEXT_DATA__ { ... }（type="application/json" 的脚本体）
inline std::string extract_next_data(const std::string& html) {
    size_t m = html.find("__NEXT_DATA__");
    if (m == std::string::npos)
        return "";
    size_t start = html.find('{', m);
    if (start == std::string::npos)
        return "";
    return extract_balanced_json(html, start);
}

// 遍历 ld+json，返回 VideoObject.contentUrl（红果单集直链）
inline std::string extract_ld_video_url(const std::string& html) {
    size_t pos = 0;
    const std::string tag = "<script";
    while ((pos = html.find(tag, pos)) != std::string::npos) {
        size_t tag_end = html.find('>', pos);
        if (tag_end == std::string::npos)
            break;
        std::string attrs = html.substr(pos, tag_end - pos);
        bool is_ld = attrs.find("application/ld+json") != std::string::npos;
        size_t close = html.find("</script", tag_end);
        if (close == std::string::npos)
            break;
        if (is_ld) {
            std::string body = html.substr(tag_end + 1, close - tag_end - 1);
            auto v = mini_json::parse(body);
            if (v && v->type == mini_json::Type::Object) {
                auto type = v->get("@type");
                auto cu = v->get("contentUrl");
                std::string url = cu ? cu->as_str() : "";
                bool is_video = type && type->as_str() == "VideoObject";
                if (url.rfind("http", 0) == 0 && is_video)
                    return url;
            }
        }
        pos = close + 8;
    }
    return "";
}

// ============================== 链接识别 ==============================

// 按输入判断平台（reelshort / dramabox / hongguo 默认）
inline std::string detect_platform(const std::string& raw) {
    if (raw.find("reelshort.com") != std::string::npos)
        return "reelshort";
    if (raw.find("dramabox.com") != std::string::npos)
        return "dramabox";
    return "hongguo";
}

// 链接 → {platform, series_id, book_id, slug}
// 红果: ?series_id= / ?video_series_id= / /player/{sid} / 纯数字
// ReelShort: /movie/{slug}-{bookId}
// DramaBox: /drama/{bookId}
inline std::string parse_link(const std::string& raw) {
    using namespace jsonw;
    auto digits_from = [&](size_t s) {
        std::string id;
        for (size_t i = s; i < raw.size(); ++i) {
            char c = raw[i];
            if (c >= '0' && c <= '9')
                id.push_back(c);
            else
                break;
        }
        return id;
    };
    std::string platform = detect_platform(raw);
    std::string series_id, book_id, slug;
    if (platform == "reelshort") {
        size_t p = raw.find("/movie/");
        if (p != std::string::npos) {
            size_t s = p + 7;
            size_t e = raw.find_first_of("?#", s);
            std::string seg = raw.substr(s, e == std::string::npos ? std::string::npos : e - s);
            while (!seg.empty() && seg.back() == '/')
                seg.pop_back();
            size_t dash = seg.rfind('-');
            if (dash != std::string::npos) {
                slug = seg.substr(0, dash);
                book_id = seg.substr(dash + 1);
            }
        }
    } else if (platform == "dramabox") {
        size_t p = raw.find("/drama/");
        if (p != std::string::npos) {
            size_t s = p + 7;
            size_t e = raw.find_first_of("/?#", s);
            book_id = raw.substr(s, e == std::string::npos ? std::string::npos : e - s);
        }
    } else {
        for (const char* key : {"video_series_id=", "series_id="}) {
            size_t p = raw.find(key);
            if (p != std::string::npos) {
                series_id = digits_from(p + std::strlen(key));
                if (!series_id.empty())
                    break;
            }
        }
        if (series_id.empty()) {
            size_t p = raw.find("/player/");
            if (p != std::string::npos)
                series_id = digits_from(p + 8);
        }
        if (series_id.empty()) {
            bool all_digits = !raw.empty();
            for (char c : raw)
                if (!(c >= '0' && c <= '9') && c != ' ' && c != '\r' && c != '\n' && c != '\t') {
                    all_digits = false;
                    break;
                }
            if (all_digits) {
                size_t b = raw.find_first_not_of(" \t\r\n");
                size_t e = raw.find_last_not_of(" \t\r\n");
                series_id = raw.substr(b, e - b + 1);
            }
        }
    }
    return "{\"ok\":" + std::string(
                           (platform != "hongguo" || !series_id.empty()) &&
                                   (platform != "reelshort" || (!book_id.empty() && !slug.empty())) &&
                                   (platform != "dramabox" || !book_id.empty())
                               ? "1"
                               : "0") +
           "," + kv("platform", platform) + "," + kv("series_id", series_id) + "," +
           kv("book_id", book_id) + "," + kv("slug", slug) + "}";
}

// ============================== 剧集列表解析 ==============================

inline std::string jstrnum(const mini_json::ValuePtr& obj, const char* key) {
    if (!obj)
        return "";
    auto v = obj->get(key);
    return v ? v->as_str_or_num() : "";
}

inline bool ep_locked(const mini_json::ValuePtr& ep) {
    for (const char* k : {"locked", "is_locked", "is_lock", "isCharge"}) {
        auto v = ep->get(k);
        if (!v)
            continue;
        if (v->type == mini_json::Type::Bool)
            return v->b;
        std::string s = v->as_str_or_num();
        if (s == "1" || s == "true")
            return true;
    }
    return false;
}

// 红果 _ROUTER_DATA JSON → {ok,title,eps:[{vid}]}
inline std::string parse_series_hongguo(const std::string& router_json) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr router = parse(router_json);
    ValuePtr loader = router ? router->get("loaderData") : nullptr;
    ValuePtr detail;
    if (loader && loader->type == Type::Object) {
        for (const auto& kv : loader->obj) {
            const std::string& k = kv.first;
            if (k.rfind("player_", 0) == 0 || k == "detail_page") {
                ValuePtr d = kv.second ? kv.second->get("seriesDetail") : nullptr;
                if (d && d->type == Type::Object) {
                    detail = d;
                    break;
                }
            }
        }
    }
    if (!detail)
        return "{\"ok\":0,\"error\":\"未找到 seriesDetail 节点\"}";
    std::string title = jstrnum(detail, "series_name");
    ValuePtr vids = detail->get("vid_list");
    if (!vids || vids->type != Type::Array || vids->arr.empty())
        return "{\"ok\":0,\"error\":\"vid_list 为空\"}";
    std::string eps;
    int idx = 0;
    for (const auto& v : vids->arr) {
        if (++idx > 200)
            break;
        std::string vid = v ? v->as_str_or_num() : "";
        if (!vid.empty()) {
            if (!eps.empty())
                eps += ",";
            eps += "{" + kv("vid", vid) + "," + kv("title", "") + "," + kv("url", "") + "}";
        }
    }
    if (eps.empty())
        return "{\"ok\":0,\"error\":\"未解析到分集\"}";
    return "{\"ok\":1,\"platform\":\"hongguo\"," + kv("title", title) + ",\"eps\":[" + eps + "]}";
}

// ReelShort __NEXT_DATA__ JSON → {ok,title,eps:[{vid,title}]}
// vid 组合串: reelshort:{bookId}:{serial}:{chapterId}:{slug}
inline std::string parse_series_reelshort(const std::string& next_json,
                                          const std::string& book_id,
                                          const std::string& slug) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(next_json);
    ValuePtr data = root ? root->get_path({"props", "pageProps", "data"}) : nullptr;
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"ReelShort 页面数据缺失\"}";
    std::string title = jstrnum(data, "book_title");
    ValuePtr ob = data->get("online_base");
    if (!ob || ob->type != Type::Array || ob->arr.empty())
        return "{\"ok\":0,\"error\":\"ReelShort online_base 为空\"}";
    std::string eps;
    for (const auto& ep : ob->arr) {
        if (!ep || ep->type != Type::Object)
            continue;
        std::string serial = jstrnum(ep, "serial_number");
        std::string cid = jstrnum(ep, "chapter_id");
        if (serial.empty() || cid.empty())
            continue;
        if (ep_locked(ep))
            continue;
        std::string vid = "reelshort:" + book_id + ":" + serial + ":" + cid + ":" + slug;
        if (!eps.empty())
            eps += ",";
        eps += "{" + kv("vid", vid) + "," + kv("title", jstrnum(ep, "chapter_name")) + "," +
               kv("url", "") + "}";
        if (eps.size() > 200 * 80)
            break;
    }
    if (eps.empty())
        return "{\"ok\":0,\"error\":\"未解析到分集（可能全部锁定）\"}";
    return "{\"ok\":1,\"platform\":\"reelshort\"," + kv("title", title) + ",\"eps\":[" + eps +
           "]}";
}

// DramaBox __NEXT_DATA__ JSON → {ok,title,eps:[{vid,title,url}]}
inline std::string parse_series_dramabox(const std::string& next_json) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(next_json);
    ValuePtr page = root ? root->get_path({"props", "pageProps"}) : nullptr;
    if (!page)
        return "{\"ok\":0,\"error\":\"DramaBox 页面数据缺失\"}";
    std::string title;
    ValuePtr book = page->get("bookInfo");
    if (book)
        title = jstrnum(book, "bookName");
    ValuePtr chapters = page->get("chapterList");
    if (!chapters || chapters->type != Type::Array || chapters->arr.empty())
        return "{\"ok\":0,\"error\":\"DramaBox chapterList 为空\"}";
    std::string eps;
    for (const auto& ch : chapters->arr) {
        if (!ch || ch->type != Type::Object)
            continue;
        std::string mp4 = jstrnum(ch, "mp4");
        if (mp4.empty())
            continue; // 无可播放 mp4（未解锁/加密）
        if (!eps.empty())
            eps += ",";
        eps += "{" + kv("vid", jstrnum(ch, "id")) + "," + kv("title", jstrnum(ch, "name")) + "," +
               kv("url", mp4) + "}";
        if (eps.size() > 200 * 80)
            break;
    }
    if (eps.empty())
        return "{\"ok\":0,\"error\":\"未解析到分集（可能未解锁）\"}";
    return "{\"ok\":1,\"platform\":\"dramabox\"," + kv("title", title) + ",\"eps\":[" + eps +
           "]}";
}

// 单集页面 HTML → 播放直链
// 红果: ld+json VideoObject.contentUrl；ReelShort: __NEXT_DATA__.data.video_url
inline std::string parse_episode(const std::string& platform, const std::string& html) {
    using namespace jsonw;
    if (platform == "reelshort") {
        std::string next = extract_next_data(html);
        if (next.empty())
            return "{\"ok\":0,\"error\":\"页面无 __NEXT_DATA__\"}";
        auto root = mini_json::parse(next);
        auto data = root ? root->get_path({"props", "pageProps", "data"}) : nullptr;
        std::string vurl = data ? jstrnum(data, "video_url") : "";
        if (vurl.rfind("http", 0) != 0)
            return "{\"ok\":0,\"error\":\"未取到 video_url\"}";
        return "{\"ok\":1," + kv("url", vurl) + "}";
    }
    std::string vurl = extract_ld_video_url(html);
    if (vurl.empty())
        return "{\"ok\":0,\"error\":\"未找到 ld+json 直链\"}";
    return "{\"ok\":1," + kv("url", vurl) + "}";
}

} // namespace hg
} // namespace mediadl
