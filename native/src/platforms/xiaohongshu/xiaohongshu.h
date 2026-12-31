// xiaohongshu.h —— 小红书解析器
// __INITIAL_STATE__ 提取 / 笔记解析 / 作者笔记列表
#pragma once

#include <cctype>
#include <cstring>
#include <string>

#include "../../core/json.h"
#include "../../core/jsonw.h"

namespace mediadl {
namespace xhs {

inline const char* kUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/146.0.0.0 Safari/537.36";

// ============================== 链接提取 ==============================

// 作者主页链接提取 userId（/user/profile/ + 20 位以上 hex）
inline std::string extract_user_id(const std::string& text) {
    size_t p = text.find("/user/profile/");
    if (p == std::string::npos)
        return "";
    size_t s = p + 14;
    size_t e = s;
    while (e < text.size() && std::isxdigit(static_cast<unsigned char>(text[e])))
        ++e;
    return (e - s >= 20) ? text.substr(s, e - s) : "";
}

// ============================== 页面数据提取 ==============================

// 从页面 HTML 提取 __INITIAL_STATE__ 的 JSON（括号配对，字符串感知）
inline std::string extract_initial_state(const std::string& html) {
    const std::string marker = "__INITIAL_STATE__";
    size_t pos = html.find(marker);
    while (pos != std::string::npos) {
        size_t eq = html.find('=', pos + marker.size());
        if (eq == std::string::npos || eq > pos + marker.size() + 8)
            break;
        size_t start = html.find('{', eq);
        if (start == std::string::npos)
            return "";
        int depth = 0;
        bool in_str = false;
        char quote = 0;
        for (size_t i = start; i < html.size(); ++i) {
            char c = html[i];
            if (in_str) {
                if (c == '\\') {
                    ++i;
                    continue;
                }
                if (c == quote)
                    in_str = false;
                continue;
            }
            if (c == '"' || c == '\'') {
                in_str = true;
                quote = c;
                continue;
            }
            if (c == '{')
                ++depth;
            else if (c == '}') {
                --depth;
                if (depth == 0)
                    return html.substr(start, i - start + 1);
            }
        }
        break;
    }
    return "";
}

inline std::string jstr(const mini_json::ValuePtr& obj, const char* key) {
    if (!obj)
        return "";
    auto v = obj->get(key);
    return v ? v->as_str() : "";
}

// ============================== 笔记解析 ==============================

// 笔记页 HTML → 统一作品 JSON（{"ok":1,"work":{...}}）
inline std::string parse_note_page(const std::string& html, const std::string& note_id) {
    using namespace mini_json;
    using namespace jsonw;
    std::string state = extract_initial_state(html);
    if (state.empty())
        return "{\"ok\":0,\"error\":\"页面无 __INITIAL_STATE__（多半需要登录 cookie 或被风控）\"}";
    ValuePtr root = parse(state);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"页面数据解析失败\"}";
    ValuePtr ndm = root->get("noteDetailMap");
    if (!ndm || ndm->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 noteDetailMap（笔记数据为空，多半需要登录 cookie）\"}";

    ValuePtr wrapper = ndm->get(note_id);
    if (!wrapper || wrapper->type != Type::Object) {
        if (!ndm->obj.empty())
            wrapper = ndm->obj.begin()->second;
    }
    if (!wrapper || wrapper->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少笔记数据\"}";
    ValuePtr note = wrapper->get("note");
    if (!note || note->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 note 节点\"}";

    // 作者
    std::string user_id, nickname, avatar;
    ValuePtr user = note->get("user");
    if (user && user->type == Type::Object) {
        user_id = jstr(user, "userId");
        nickname = jstr(user, "nickname");
        avatar = jstr(user, "avatar");
    }
    // 互动
    int64_t liked = 0, comment = 0, collected = 0, share = 0;
    ValuePtr ii = note->get("interactInfo");
    if (ii && ii->type == Type::Object) {
        auto num = [&](const char* k) {
            auto v = ii->get(k);
            return v ? v->as_int() : 0;
        };
        liked = num("likedCount");
        comment = num("commentCount");
        collected = num("collectedCount");
        share = num("shareCount");
    }
    // 标题（空则取 desc）
    std::string title = jstr(note, "title");
    if (title.empty())
        title = jstr(note, "desc");

    // 媒体：图集 + 视频（视频在最前）
    std::string medias;
    auto add_media = [&medias](const std::string& url, const char* type, const char* ext) {
        if (!medias.empty())
            medias += ",";
        medias += "{" + kv("url", url) + "," + kv("type", type) + "," + kv("ext", ext) + "," +
                  kv("quality", "") + "," + knum("duration", 0) + "}";
    };
    auto add_live_stream = [&add_media](const ValuePtr& stream) {
        if (!stream || stream->type != mini_json::Type::Object)
            return;
        for (const char* codec : {"h264", "h265", "av1"}) {
            ValuePtr arr = stream->get(codec);
            if (!arr || arr->type != mini_json::Type::Array || arr->arr.empty())
                continue;
            std::string u = jstr(arr->arr[0], "masterUrl");
            if (!u.empty()) {
                add_media(u, "video", "mp4");
                return;
            }
        }
    };
    ValuePtr images = note->get("imageList");
    if (images && images->type == Type::Array) {
        for (const auto& img : images->arr) {
            if (!img || img->type != Type::Object)
                continue;
            std::string u = jstr(img, "urlDefault");
            if (u.empty())
                u = jstr(img, "url");
            if (!u.empty())
                add_media(u, "image", "jpg");
            // 实况图：imageList[].stream / video.media.stream 为随图动态片段
            add_live_stream(img->get("stream"));
            ValuePtr v = img->get("video");
            if (v && v->type == Type::Object) {
                ValuePtr media = v->get("media");
                add_live_stream(media ? media->get("stream") : v->get("stream"));
            }
        }
    }
    std::string media_type = "image";
    ValuePtr video = note->get("video");
    if (video && video->type == Type::Object) {
        ValuePtr media = video->get("media");
        ValuePtr stream = media ? media->get("stream") : nullptr;
        if (stream && stream->type == Type::Object) {
            for (const char* codec : {"h264", "h265", "av1"}) {
                ValuePtr arr = stream->get(codec);
                if (arr && arr->type == Type::Array && !arr->arr.empty()) {
                    std::string u = jstr(arr->arr[0], "masterUrl");
                    if (!u.empty()) {
                        // 视频插入最前
                        medias = "{" + kv("url", u) + "," + kv("type", "video") + "," +
                                 kv("ext", "mp4") + "," + kv("quality", "") + "," +
                                 knum("duration", 0) + "}" + (medias.empty() ? "" : "," + medias);
                        media_type = "video";
                        break;
                    }
                }
            }
        }
    }

    if (medias.empty())
        return "{\"ok\":0,\"error\":\"未解析到媒体地址\"}";

    std::string cover;
    // 封面：优先首图（视频笔记为视频封面）
    {
        ValuePtr imgs = note->get("imageList");
        if (imgs && imgs->type == Type::Array && !imgs->arr.empty()) {
            ValuePtr img0 = imgs->arr[0];
            if (img0 && img0->type == Type::Object) {
                cover = jstr(img0, "urlDefault");
                if (cover.empty())
                    cover = jstr(img0, "url");
            }
        }
    }

    std::string author_json = "{" + kv("id", user_id) + "," + kv("name", nickname) + "," +
                              kv("avatar", avatar) + "}";
    return "{\"ok\":1,\"work\":{" + kv("work_id", note_id) + "," + kv("title", title) + "," +
           kv("cover", cover) + "," +
           kv("share_url", "https://www.xiaohongshu.com/explore/" + note_id) + "," +
           kv("media_type", media_type) + "," + kv("create_time", "") + "," + kv("location", "") +
           "," + knum("duration", 0) + "," + knum("digg", liked) + "," +
           knum("comment", comment) + "," + knum("view", 0) + "," + knum("share", share) + "," +
           knum("collected", collected) + "," + q("author") + ":" + author_json +
           ",\"medias\":[" + medias + "]}}";
}

// 作者主页 HTML → {"ok":1,"user_id","nickname","notes":[noteId...]}
inline std::string parse_user_page(const std::string& html) {
    using namespace mini_json;
    using namespace jsonw;
    std::string state = extract_initial_state(html);
    if (state.empty())
        return "{\"ok\":0,\"error\":\"页面无 __INITIAL_STATE__（需登录 cookie）\"}";
    ValuePtr root = parse(state);
    if (!root)
        return "{\"ok\":0,\"error\":\"页面数据解析失败\"}";
    ValuePtr user = root->get("user");
    if (!user || user->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 user 数据\"}";
    ValuePtr notes = user->get("noteList");
    if (!notes || notes->type != Type::Array)
        return "{\"ok\":0,\"error\":\"缺少 noteList（可能需登录或作者无公开笔记）\"}";
    std::string ids;
    for (const auto& n : notes->arr) {
        if (!n || n->type != Type::Object)
            continue;
        std::string nid = jstr(n, "noteId");
        if (nid.empty())
            nid = jstr(n, "id");
        if (!nid.empty()) {
            if (!ids.empty())
                ids += ",";
            ids += q(nid);
        }
    }
    return "{\"ok\":1," + kv("user_id", jstr(user, "userId")) + "," +
           kv("nickname", jstr(user, "nickname")) + ",\"notes\":[" + ids + "]}";
}

} // namespace xhs
} // namespace mediadl
