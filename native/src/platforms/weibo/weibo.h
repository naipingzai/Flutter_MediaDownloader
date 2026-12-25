// mdlwb.h —— 微博解析器（算法移植自 MediaDownloader-CLI weibo/src/main.cpp）
// m.weibo.cn getIndex 接口：pics[].large.url 即原图，stream_url 为动态视频
#pragma once

#include <string>

#include "core/json.h"
#include "core/jsonw.h"

namespace mediadl {
namespace wb {

inline const char* kUA =
    "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) "
    "Version/16.0 Mobile/15E148 Safari/604.1";

inline std::string jstrnum(const mini_json::ValuePtr& obj, const char* key) {
    if (!obj)
        return "";
    auto v = obj->get(key);
    return v ? v->as_str_or_num() : "";
}

// 把微博图片 URL 的尺寸段升级为原图 /large/（如 /mw690/、/orj1080/、/thumb150/）
inline std::string to_large(const std::string& url) {
    size_t scheme = url.find("://");
    if (scheme == std::string::npos)
        return url;
    size_t slash = url.find('/', scheme + 3);
    if (slash == std::string::npos)
        return url;
    size_t next = url.find('/', slash + 1);
    if (next == std::string::npos)
        return url;
    return url.substr(0, slash + 1) + "large" + url.substr(next);
}

// getIndex 一页响应 → {"ok":1,"items":[{"url","video","mid","index"}],"has_more":0/1}
// has_more 依据本页是否出现 mblog 卡片（对齐 CLI 逻辑）
inline std::string parse_index(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr ok = root->get("ok");
    if (ok && ok->as_int() == 0)
        return "{\"ok\":0,\"error\":\"接口返回失败（可能触发反爬，需要登录 cookie）\"}";
    ValuePtr cards = root->get_path({"data", "cards"});
    if (!cards || cards->type != Type::Array)
        return "{\"ok\":0,\"error\":\"缺少 data.cards\"}";

    std::string items;
    int mblog_count = 0;
    for (const auto& card : cards->arr) {
        if (!card || card->type != Type::Object)
            continue;
        ValuePtr mblog = card->get("mblog");
        if (!mblog || mblog->type != Type::Object)
            continue;
        ++mblog_count;
        std::string mid = jstrnum(mblog, "mid");
        if (mid.empty())
            mid = jstrnum(mblog, "id");
        // 置顶微博跳过
        ValuePtr top = mblog->get("isTop");
        if (top && top->b)
            continue;

        ValuePtr pics = mblog->get("pics");
        if (!pics || pics->type != Type::Array) {
            // 无图：检查动态视频 page_info.media_info.stream_url
            ValuePtr pi = mblog->get("page_info");
            if (pi && pi->type == Type::Object) {
                ValuePtr mi = pi->get("media_info");
                if (mi && mi->type == Type::Object) {
                    std::string vu = jstrnum(mi, "stream_url");
                    if (vu.empty())
                        vu = jstrnum(mi, "mp4_720p_mp4_hd");
                    if (!vu.empty()) {
                        if (!items.empty())
                            items += ",";
                        items += "{" + kv("url", vu) + "," + kv("video", "1") + "," +
                                 kv("mid", mid) + "," + knum("index", 1) + "}";
                    }
                }
            }
            continue;
        }
        int idx = 0;
        for (const auto& pic : pics->arr) {
            ++idx;
            if (!pic || pic->type != Type::Object)
                continue;
            std::string u = jstrnum(pic, "large_url");
            ValuePtr large = pic->get("large");
            if (large && large->type == Type::Object) {
                std::string lu = jstrnum(large, "url");
                if (!lu.empty())
                    u = lu;
            }
            if (u.empty())
                u = jstrnum(pic, "url");
            if (u.empty())
                continue;
            if (!items.empty())
                items += ",";
            items += "{" + kv("url", to_large(u)) + "," + kv("video", "0") + "," +
                     kv("mid", mid) + "," + knum("index", idx) + "}";
        }
    }
    int has_more = mblog_count > 0 ? 1 : 0;
    return "{\"ok\":1,\"items\":[" + items + "],\"has_more\":" + std::to_string(has_more) + "}";
}

// uid → 昵称接口响应（getIndex?type=uid）→ screen_name
inline std::string parse_user_name(const std::string& body) {
    using namespace mini_json;
    ValuePtr root = parse(body);
    ValuePtr name = root ? root->get_path({"data", "userInfo", "screen_name"}) : nullptr;
    return name ? name->as_str() : "";
}

// UTF-8 边界安全的截断
inline std::string utf8_trunc(const std::string& s, size_t max_bytes) {
    if (s.size() <= max_bytes)
        return s;
    size_t cut = max_bytes;
    while (cut > 0 && (static_cast<unsigned char>(s[cut]) & 0xC0) == 0x80)
        --cut;
    return s.substr(0, cut) + "…";
}

// statuses/show 接口响应（单条微博）→
// {"ok":1,"text":...,"author":...,"items":[{url,video,index}]}
// 图片取 pics[].large.url（升级 /large/），视频取 playback_list → mp4_720p_mp4
// → mp4_hd_mp4 → mp4_ld_mp4 → stream_url_hd → stream_url 的首个非空。
inline std::string parse_show(const std::string& body) {    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr ok = root->get("ok");
    if (ok && ok->as_int() == 0) {
        ValuePtr msg = root->get("message");
        std::string m = msg ? msg->as_str() : "";
        return "{\"ok\":0,\"error\":" +
               q("接口返回失败" + (m.empty() ? "" : ("：" + m)) +
                 "（可能需要登录 cookie）") +
               "}";
    }
    ValuePtr data = root->get("data");
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 data\"}";

    std::string text = jstrnum(data, "text_raw");
    if (text.empty())
        text = jstrnum(data, "text");
    text = utf8_trunc(text, 120);
    ValuePtr uname = data->get_path({"user", "screen_name"});
    std::string author = uname ? uname->as_str() : "";

    std::string items;
    int idx = 0;
    ValuePtr pics = data->get("pics");
    if (pics && pics->type == Type::Array) {
        for (const auto& pic : pics->arr) {
            ++idx;
            if (!pic || pic->type != Type::Object)
                continue;
            std::string u = jstrnum(pic, "large_url");
            ValuePtr large = pic->get("large");
            if (large && large->type == Type::Object) {
                std::string lu = jstrnum(large, "url");
                if (!lu.empty())
                    u = lu;
            }
            if (u.empty())
                u = jstrnum(pic, "url");
            if (u.empty())
                continue;
            if (!items.empty())
                items += ",";
            items += "{" + kv("url", to_large(u)) + "," + kv("video", "0") +
                     "," + knum("index", idx) + "}";
        }
    }

    std::string video;
    ValuePtr pi = data->get("page_info");
    if (pi && pi->type == Type::Object && jstrnum(pi, "type") == "video") {
        ValuePtr mi = pi->get("media_info");
        if (mi && mi->type == Type::Object) {
            ValuePtr pl = mi->get("playback_list");
            if (pl && pl->type == Type::Array && !pl->arr.empty()) {
                auto& first = pl->arr[0];
                if (first && first->type == Type::Object) {
                    ValuePtr u = first->get_path({"play_info", "url"});
                    if (u)
                        video = u->as_str();
                }
            }
            if (video.empty())
                video = jstrnum(mi, "mp4_720p_mp4");
            if (video.empty())
                video = jstrnum(mi, "mp4_hd_mp4");
            if (video.empty())
                video = jstrnum(mi, "mp4_ld_mp4");
            if (video.empty())
                video = jstrnum(mi, "stream_url_hd");
            if (video.empty())
                video = jstrnum(mi, "stream_url");
        }
    }
    if (!video.empty()) {
        ++idx;
        if (!items.empty())
            items += ",";
        items += "{" + kv("url", video) + "," + kv("video", "1") + "," +
                 knum("index", idx) + "}";
    }

    return "{\"ok\":1," + kv("text", text) + "," + kv("author", author) +
           ",\"items\":[" + items + "]}";
}

// ── weibo.com 新版 ajax 接口（m.weibo.cn 老接口在部分网络下被风控 -100，
//    ajax 接口族：/ajax/statuses/show、/ajax/statuses/mymblog） ──

// 从微博对象的媒体字段提取媒体条目（pics 图集 + pic_ids 构造 + page_info 视频）
// → items JSON 片段（不含外层括号）
inline std::string ajax_media_items(const mini_json::ValuePtr& mblog,
                                    int& index_out) {
    using namespace mini_json;
    using namespace jsonw;
    std::string items;
    int idx = 0;
    ValuePtr pics = mblog->get("pics");
    if (pics && pics->type == Type::Array) {
        for (const auto& pic : pics->arr) {
            ++idx;
            if (!pic || pic->type != Type::Object)
                continue;
            std::string u = jstrnum(pic, "large_url");
            ValuePtr large = pic->get("large");
            if (large && large->type == Type::Object) {
                std::string lu = jstrnum(large, "url");
                if (!lu.empty())
                    u = lu;
            }
            if (u.empty())
                u = jstrnum(pic, "url");
            if (u.empty())
                continue;
            if (!items.empty())
                items += ",";
            items += "{" + kv("url", to_large(u)) + "," + kv("video", "0") +
                     "," + knum("index", idx) + "}";
        }
    }
    // 新版 ajax 列表接口不给 pics，只给 pic_ids：
    // 图片 URL 可按 https://wx<N>.sinaimg.cn/large/<pic_id>.jpg 构造
    if (idx == 0) {
        ValuePtr ids = mblog->get("pic_ids");
        if (ids && ids->type == Type::Array) {
            for (const auto& pid : ids->arr) {
                if (!pid || pid->type != Type::String)
                    continue;
                ++idx;
                if (!items.empty())
                    items += ",";
                items += "{" +
                         kv("url", "https://wx1.sinaimg.cn/large/" +
                                       pid->as_str() + ".jpg") +
                         "," + kv("video", "0") + "," +
                         knum("index", idx) + "}";
            }
        }
    }
    ValuePtr pi = mblog->get("page_info");
    if (pi && pi->type == Type::Object && jstrnum(pi, "type") == "video") {
        ValuePtr mi = pi->get("media_info");
        if (mi && mi->type == Type::Object) {
            std::string video;
            ValuePtr pl = mi->get("playback_list");
            if (pl && pl->type == Type::Array && !pl->arr.empty()) {
                auto& first = pl->arr[0];
                if (first && first->type == Type::Object) {
                    ValuePtr u = first->get_path({"play_info", "url"});
                    if (u)
                        video = u->as_str();
                }
            }
            if (video.empty())
                video = jstrnum(mi, "mp4_720p_mp4");
            if (video.empty())
                video = jstrnum(mi, "mp4_hd_mp4");
            if (video.empty())
                video = jstrnum(mi, "mp4_ld_mp4");
            if (video.empty())
                video = jstrnum(mi, "stream_url_hd");
            if (video.empty())
                video = jstrnum(mi, "stream_url");
            if (!video.empty()) {
                ++idx;
                if (!items.empty())
                    items += ",";
                items += "{" + kv("url", video) + "," + kv("video", "1") +
                         "," + knum("index", idx) + "}";
            }
        }
    }
    index_out = idx;
    return items;
}

// /ajax/statuses/show 响应（顶层即微博对象）→
// {"ok":1,"text":...,"author":...,"items":[{url,video,index}]}
inline std::string parse_ajax_show(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    if ((root->get("ok") ? root->get("ok")->as_int() : 1) != 1) {
        ValuePtr msg = root->get("message");
        return "{\"ok\":0,\"error\":" +
               q("接口返回失败" +
                 (msg ? ("：" + msg->as_str()) : std::string("")) +
                 "（Cookie 可能失效）") +
               "}";
    }
    std::string text = jstrnum(root, "text_raw");
    if (text.empty())
        text = jstrnum(root, "text");
    text = utf8_trunc(text, 120);
    ValuePtr uname = root->get_path({"user", "screen_name"});
    std::string author = uname ? uname->as_str() : "";
    int idx = 0;
    std::string items = ajax_media_items(root, idx);
    if (idx == 0)
        return "{\"ok\":1," + kv("text", text) + "," + kv("author", author) +
               ",\"items\":[]}";
    return "{\"ok\":1," + kv("text", text) + "," + kv("author", author) +
           ",\"items\":[" + items + "]}";
}

// /ajax/statuses/mymblog 响应（用户相册一页）→
// {"ok":1,"items":[{url,video,mblogid,index}]（扁平化全部微博的媒体）,
//  "has_more":0/1}
inline std::string parse_ajax_mymblog(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    if ((root->get("ok") ? root->get("ok")->as_int() : 1) != 1) {
        ValuePtr msg = root->get("message");
        return "{\"ok\":0,\"error\":" +
               q("接口返回失败" +
                 (msg ? ("：" + msg->as_str()) : std::string("")) +
                 "（Cookie 可能失效）") +
               "}";
    }
    ValuePtr data = root->get("data");
    ValuePtr list = data ? data->get("list") : nullptr;
    if (!list || list->type != Type::Array)
        return "{\"ok\":0,\"error\":\"缺少 data.list\"}";

    std::string items;
    int total = 0;
    for (const auto& mblog : list->arr) {
        if (!mblog || mblog->type != Type::Object)
            continue;
        std::string mid = jstrnum(mblog, "mid");
        if (mid.empty())
            mid = jstrnum(mblog, "mblogid");
        int idx = 0;
        std::string one = ajax_media_items(mblog, idx);
        if (!one.empty()) {
            // 拆分对象并注入所属微博 id
            std::string injected;
            size_t pos = 0;
            while (pos < one.size()) {
                size_t obj_end = one.find('}', pos);
                if (obj_end == std::string::npos)
                    break;
                std::string obj = one.substr(pos, obj_end - pos + 1);
                ++total;
                if (!injected.empty())
                    injected += ",";
                injected += obj.substr(0, obj.size() - 1) + "," +
                            kv("mid", mid) + "}";
                pos = obj_end + 1;
                while (pos < one.size() && one[pos] == ',')
                    ++pos;
            }
            if (!injected.empty() && !items.empty())
                items += ",";
            items += injected;
        }
    }
    int has_more = list->arr.size() > 0 ? 1 : 0;
    return "{\"ok\":1,\"items\":[" + items + "],\"has_more\":" +
           std::to_string(has_more) + "}";
}

} // namespace wb
} // namespace mediadl
