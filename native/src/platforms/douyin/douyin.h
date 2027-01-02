// douyin.h —— 抖音解析器
// 只做纯计算：构造签名 query、解析接口响应；网络与文件 IO 在 Dart 层
#pragma once

#include <cctype>
#include <cstdlib>
#include <random>
#include <string>
#include <vector>

#include "../../core/abogus.h"
#include "../../core/json.h"
#include "../../core/jsonw.h"
#include "../../core/urlutil.h"

namespace mediadl {
namespace dy {

// 浏览器 UA（抖音接口校验 a_bogus 时使用的 UA 必须与请求一致）
inline const char* kUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/146.0.0.0 Safari/537.36";

// 详情类接口公共参数（顺序敏感：签名按顺序计算）
inline const std::vector<std::pair<std::string, std::string>>& base_params() {
    static const std::vector<std::pair<std::string, std::string>> kParams = {
        {"device_platform", "webapp"},
        {"aid", "6383"},
        {"channel", "channel_pc_web"},
        {"update_version_code", "170400"},
        {"pc_client_type", "1"},
        {"pc_libra_divert", "Mac"},
        {"support_h265", "1"},
        {"support_dash", "1"},
        {"version_code", "290100"},
        {"version_name", "29.1.0"},
        {"cookie_enabled", "true"},
        {"screen_width", "1536"},
        {"screen_height", "864"},
        {"browser_language", "zh-CN"},
        {"browser_platform", "MacIntel"},
        {"browser_name", "Chrome"},
        {"browser_version", "146.0.0.0"},
        {"browser_online", "true"},
        {"engine_name", "Blink"},
        {"engine_version", "146.0.0.0"},
        {"os_name", "Mac OS"},
        {"os_version", "10.15.7"},
        {"cpu_core_num", "16"},
        {"device_memory", "8"},
        {"platform", "PC"},
        {"downlink", "10"},
        {"effective_type", "4g"},
        {"round_trip_time", "200"},
    };
    return kParams;
}

// 已编码的公共参数串（k=v&k=v）
inline std::string base_params_encoded() {
    std::string q;
    for (const auto& kv : base_params()) {
        if (!q.empty())
            q.push_back('&');
        q += abogus::percent_encode(kv.first, "*-._") + "=" +
             abogus::percent_encode(kv.second, "*-._");
    }
    return q;
}

// cookie 中取字段（大小写不敏感）
inline std::string cookie_field(const std::string& cookie, const std::string& name) {
    std::string want = name;
    for (char& c : want)
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    size_t start = 0;
    while (start <= cookie.size()) {
        size_t semi = cookie.find(';', start);
        std::string part =
            cookie.substr(start, semi == std::string::npos ? std::string::npos : semi - start);
        size_t eq = part.find('=');
        if (eq != std::string::npos) {
            std::string key = part.substr(0, eq);
            size_t b = key.find_first_not_of(" \t"), e = key.find_last_not_of(" \t");
            if (b != std::string::npos)
                key = key.substr(b, e - b + 1);
            for (char& c : key)
                c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
            if (key == want) {
                std::string val = part.substr(eq + 1);
                size_t vb = val.find_first_not_of(" \t");
                size_t ve = val.find_last_not_of(" \t");
                return vb == std::string::npos ? "" : val.substr(vb, ve - vb + 1);
            }
        }
        if (semi == std::string::npos)
            break;
        start = semi + 1;
    }
    return "";
}

// 生成 UUID v4（cookie 无 UIFID 时使用）
inline std::string gen_uuid() {
    static thread_local std::mt19937 rng(std::random_device{}());
    std::uniform_int_distribution<int> dist(0, 255);
    unsigned char rnd[16];
    for (auto& v : rnd)
        v = static_cast<unsigned char>(dist(rng));
    rnd[6] = static_cast<unsigned char>((rnd[6] & 0x0F) | 0x40);
    rnd[8] = static_cast<unsigned char>((rnd[8] & 0x3F) | 0x80);
    char uuid[37];
    std::snprintf(uuid, sizeof(uuid),
                  "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x", rnd[0],
                  rnd[1], rnd[2], rnd[3], rnd[4], rnd[5], rnd[6], rnd[7], rnd[8], rnd[9], rnd[10],
                  rnd[11], rnd[12], rnd[13], rnd[14], rnd[15]);
    return uuid;
}

// 完整签名流程：
// query 末尾附加 uifid（cookie 优先，缺失生成随机 UUID）与 msToken，
// 再 normalize → a_bogus → web_sign，返回最终可请求的 query。
inline std::string sign(const std::string& query, const std::string& user_agent,
                        const std::string& cookie) {
    std::string q = query;
    std::string uifid = cookie_field(cookie, "uifid");
    if (uifid.empty())
        uifid = gen_uuid();
    if (!q.empty())
        q.push_back('&');
    q += "uifid=" + abogus::percent_encode(uifid, "*-._");
    std::string mstoken = cookie_field(cookie, "msToken");
    if (!mstoken.empty())
        q += "&msToken=" + abogus::percent_encode(mstoken, "*-._");

    std::string normalized = abogus::normalize_query(q);
    std::string a_bogus = abogus::get_value(normalized, user_agent);
    std::string with_bogus = normalized + "&a_bogus=" + abogus::percent_encode(a_bogus, "*-._");
    auto signed_pair = abogus::web_sign(with_bogus, uifid);
    return signed_pair.first;
}

// 仅 a_bogus（搜索接口用：无 uifid/web_sign）
inline std::string sign_search(const std::string& query, const std::string& user_agent,
                               const std::string& cookie) {
    std::string q = query;
    std::string mstoken = cookie_field(cookie, "msToken");
    if (!mstoken.empty()) {
        if (!q.empty())
            q.push_back('&');
        q += "msToken=" + abogus::percent_encode(mstoken, "*-._");
    }
    std::string a_bogus = abogus::get_value(q, user_agent);
    return q + "&a_bogus=" + abogus::percent_encode(a_bogus, "*-._");
}

// ============================== 链接提取 ==============================

// 从分享文案提取第一个 URL（中英文标点/空白/UTF-8 多字节视为边界）
inline std::string extract_url(const std::string& text) {
    size_t pos = text.find("http");
    while (pos != std::string::npos) {
        bool is_url = text.compare(pos, 7, "http://") == 0 ||
                      (pos + 8 <= text.size() && text.compare(pos, 8, "https://") == 0);
        if (is_url) {
            size_t end = pos;
            while (end < text.size()) {
                unsigned char c = static_cast<unsigned char>(text[end]);
                if (std::isspace(c) || c >= 0x80)
                    break;
                char ch = static_cast<char>(c);
                if (ch == '"' || ch == '\'' || ch == '`' || ch == '<' || ch == '>' || ch == ')' ||
                    ch == ']' || ch == '}' || ch == ',' || ch == ';' || ch == '!' || ch == '?')
                    break;
                ++end;
            }
            return text.substr(pos, end - pos);
        }
        pos = text.find("http", pos + 4);
    }
    return "";
}

// 作者主页链接提取 sec_user_id（形如 /user/MS4wLjABAAAA...）
inline std::string extract_sec_uid(const std::string& text) {
    size_t p = text.find("/user/");
    if (p == std::string::npos)
        return "";
    size_t s = p + 6;
    std::string id;
    for (size_t i = s; i < text.size(); ++i) {
        char c = text[i];
        if (std::isalnum(static_cast<unsigned char>(c)) || c == '_' || c == '-')
            id.push_back(c);
        else
            break;
    }
    return id;
}

// 直播间链接提取房间号：
// - live.douyin.com/<web_rid>
// - webcast.amemv.com/douyin/webcast/reflow/<room_id>（直播分享短链重定向的最终形态）
// - web_rid= / room_id= 查询参数
inline std::string extract_web_rid(const std::string& text) {
    auto digits_from = [&](size_t start) {
        size_t end = start;
        while (end < text.size() && std::isdigit(static_cast<unsigned char>(text[end])))
            ++end;
        return text.substr(start, end - start);
    };
    std::string v;
    size_t pos = text.find("live.douyin.com/");
    if (pos != std::string::npos) {
        v = digits_from(pos + std::strlen("live.douyin.com/"));
        if (!v.empty())
            return v;
    }
    pos = text.find("/douyin/webcast/reflow/");
    if (pos != std::string::npos) {
        v = digits_from(pos + std::strlen("/douyin/webcast/reflow/"));
        if (!v.empty())
            return v;
    }
    pos = text.find("web_rid=");
    if (pos != std::string::npos) {
        v = digits_from(pos + std::strlen("web_rid="));
        if (!v.empty())
            return v;
    }
    pos = text.find("room_id=");
    if (pos != std::string::npos) {
        v = digits_from(pos + std::strlen("room_id="));
        if (!v.empty())
            return v;
    }
    return "";
}

// 去掉 # 之后的话题标签并修整空白（标题用）
inline std::string trim_hashtags(const std::string& desc) {
    size_t pos = desc.find('#');
    std::string out = (pos == std::string::npos) ? desc : desc.substr(0, pos);
    size_t b = out.find_first_not_of(" \t\r\n");
    size_t e = out.find_last_not_of(" \t\r\n");
    if (b == std::string::npos)
        return "";
    return out.substr(b, e - b + 1);
}

// ============================== 响应解析 ==============================
// 统一作品 JSON 结构（所有平台共用）：
// {"work_id","title","cover","share_url","media_type","create_time","location",
//  "duration","digg","comment","view","share",
//  "author":{"id","sec_uid","name","avatar","signature","followers","following","likes","works"},
//  "medias":[{"url","type","ext","quality"}]}

// 取 url_list 第一个非空地址
inline std::string first_url(const mini_json::ValuePtr& node) {
    if (!node || node->type != mini_json::Type::Object)
        return "";
    auto urls = node->get("url_list");
    if (!urls || urls->type != mini_json::Type::Array || urls->arr.empty())
        return "";
    for (const auto& u : urls->arr) {
        std::string s = u ? u->as_str() : "";
        if (!s.empty())
            return s;
    }
    return "";
}

inline std::string trim_text(const std::string& s) {
    size_t b = s.find_first_not_of(" \t\r\n");
    size_t e = s.find_last_not_of(" \t\r\n");
    if (b == std::string::npos)
        return "";
    return s.substr(b, e - b + 1);
}

inline bool is_numeric_id(const std::string& s) {
    if (s.empty())
        return false;
    for (char c : s) {
        if (!std::isdigit(static_cast<unsigned char>(c)))
            return false;
    }
    return true;
}

inline std::string node_url_or_str(const mini_json::ValuePtr& node) {
    if (!node)
        return "";
    if (node->type == mini_json::Type::String)
        return node->as_str();
    if (node->type == mini_json::Type::Object) {
        auto urls = node->get("url_list");
        if (urls && urls->type == mini_json::Type::Array) {
            for (const auto& u : urls->arr) {
                std::string s = u ? u->as_str() : "";
                if (!s.empty())
                    return s;
            }
        }
    }
    return "";
}

// aweme 节点 → 统一作品 JSON（作者列表/合集/搜索共用）
inline std::string parse_aweme(const mini_json::ValuePtr& aweme) {
    using namespace mini_json;
    using namespace jsonw;
    if (!aweme || aweme->type != Type::Object)
        return "";

    // ---- 作者 ----
    std::string author_id, sec_uid, nickname, avatar, signature;
    int64_t followers = 0, following = 0, likes = 0, works = 0;
    ValuePtr author = aweme->get("author");
    if (author && author->type == Type::Object) {
        if (auto n = author->get("nickname"))
            nickname = n->as_str();
        if (nickname.empty()) {
            if (auto n = author->get("name"))
                nickname = n->as_str();
        }
        if (nickname.empty()) {
            // 某些账号没有 nickname，只有抖音号/短 ID；只在非纯数字时作为名字兜底，
            // 避免界面出现纯数字 ID
            ValuePtr uid = author->get("unique_id");
            if (!uid)
                uid = author->get("short_id");
            if (uid) {
                std::string cand = trim_text(uid->as_str());
                if (!cand.empty() && !is_numeric_id(cand))
                    nickname = cand;
            }
        }
        if (auto s = author->get("sec_uid"))
            sec_uid = s->as_str();
        if (auto u = author->get("uid"))
            author_id = u->as_str_or_num();
        if (author_id.empty()) {
            if (auto u = author->get("id_str"))
                author_id = u->as_str_or_num();
        }
        if (author_id.empty()) {
            if (auto u = author->get("id"))
                author_id = u->as_str_or_num();
        }
        if (auto sig = author->get("signature"))
            signature = sig->as_str();
        if (auto v = author->get("follower_count"))
            followers = v->as_int();
        if (auto v = author->get("following_count"))
            following = v->as_int();
        if (auto v = author->get("total_favorited"))
            likes = v->as_int();
        if (auto v = author->get("aweme_count"))
            works = v->as_int();
        for (const char* key : {"avatar_larger", "avatar_medium", "avatar_thumb"}) {
            avatar = first_url(author->get(key));
            if (!avatar.empty())
                break;
        }
    }

    // ---- 作品元数据 ----
    std::string work_id, share_url, create_time, location;
    if (auto aid = aweme->get("aweme_id"))
        work_id = aid->as_str_or_num();
    if (!work_id.empty())
        share_url = "https://www.douyin.com/video/" + work_id;
    if (auto ct = aweme->get("create_time"))
        create_time = ct->as_str_or_num();
    if (auto loc = aweme->get("location"))
        location = loc->as_str();

    int64_t digg = 0, comment = 0, view = 0;
    ValuePtr stat = aweme->get("statistics");
    if (stat && stat->type == Type::Object) {
        if (auto v = stat->get("digg_count"))
            digg = v->as_int();
        if (auto v = stat->get("comment_count"))
            comment = v->as_int();
        if (auto v = stat->get("play_count"))
            view = v->as_int();
    }

    std::string title, cover, desc_text;
    int64_t duration = 0;
    ValuePtr desc = aweme->get("desc");
    if (desc)
        desc_text = desc->as_str();
    title = trim_hashtags(desc_text);
    if (title.empty()) {
        // 描述以话题开头/全是话题时不要截成空标题，退回完整描述文本
        title = trim_text(desc_text);
    }
    if (title.empty()) {
        for (const char* key : {"item_title", "preview_title"}) {
            if (auto it = aweme->get(key)) {
                title = trim_text(it->as_str());
                if (!title.empty())
                    break;
            }
        }
    }
    if (title.empty() && !nickname.empty())
        title = nickname + "的作品";
    ValuePtr video = aweme->get("video");
    if (video && video->type == Type::Object) {
        if (auto d = video->get("duration"))
            duration = d->as_int() / 1000; // 毫秒 → 秒
        for (const char* key : {"cover", "origin_cover", "dynamic_cover"}) {
            cover = first_url(video->get(key));
            if (!cover.empty())
                break;
        }
    }

    // ---- 媒体 ----
    std::string medias;
    auto add_media = [&medias](const std::string& url, const char* type, const char* ext,
                               const std::string& quality, int64_t dur) {
        if (!medias.empty())
            medias += ",";
        medias += "{" + kv("url", url) + "," + kv("type", type) + "," + kv("ext", ext) + "," +
                  kv("quality", quality) + "," + knum("duration", dur) + "}";
    };

    auto images = aweme->get("images");
    bool is_images = images && images->type == Type::Array && !images->arr.empty();
    std::string first_image;
    if (is_images) {
        for (const auto& item : images->arr) {
            if (!item || item->type != Type::Object)
                continue;
            std::string link = first_url(item);
            if (!link.empty()) {
                if (first_image.empty())
                    first_image = link;
                add_media(link, "image", "jpg", "", 0);
            }
            // 实况图：images[].video 为随图动态片段
            ValuePtr live = item->get("video");
            if (live && live->type == Type::Object) {
                std::string live_url;
                int64_t best_rate = -1;
                ValuePtr br = live->get("bit_rate");
                if (br && br->type == Type::Array) {
                    for (const auto& b : br->arr) {
                        if (!b || b->type != Type::Object)
                            continue;
                        ValuePtr pa = b->get("play_addr");
                        std::string u = pa ? first_url(pa) : "";
                        if (u.empty())
                            continue;
                        int64_t r = 0;
                        if (auto rv = b->get("bit_rate"))
                            r = rv->as_int();
                        if (r > best_rate) {
                            best_rate = r;
                            live_url = u;
                        }
                    }
                }
                if (live_url.empty())
                    live_url = first_url(live->get("play_addr"));
                if (live_url.empty())
                    live_url = first_url(live->get("download_addr"));
                int64_t live_dur = 0;
                if (auto d = live->get("duration"))
                    live_dur = d->as_int() / 1000;
                if (!live_url.empty())
                    add_media(live_url, "video", "mp4", "", live_dur);
            }
        }
    } else if (video && video->type == Type::Object) {
        // 视频：优先选码率最高的
        std::string best;
        int64_t best_rate = -1;
        ValuePtr bit_rate = video->get("bit_rate");
        if (bit_rate && bit_rate->type == Type::Array) {
            for (const auto& br : bit_rate->arr) {
                if (!br || br->type != Type::Object)
                    continue;
                ValuePtr urls = br->get("play_addr") ? br->get("play_addr")->get("url_list")
                                                     : nullptr;
                if (!urls || urls->type != Type::Array || urls->arr.empty())
                    continue;
                ValuePtr rate = br->get("bit_rate");
                int64_t r = rate ? rate->as_int() : 0;
                std::string link = urls->arr[0] ? urls->arr[0]->as_str() : "";
                if (r > best_rate && !link.empty()) {
                    best_rate = r;
                    best = link;
                }
            }
        }
        if (best.empty())
            best = first_url(video->get("play_addr"));
        if (!best.empty())
            add_media(best, "video", "mp4", "", duration);
    }

    if (medias.empty())
        return "";
    // 图文作品通常没有 video.cover，用首图作为作品封面
    if (cover.empty() && !first_image.empty())
        cover = first_image;

    std::string author_json = "{" + kv("id", author_id) + "," + kv("sec_uid", sec_uid) + "," +
                              kv("name", nickname) + "," + kv("avatar", avatar) + "," +
                              kv("signature", signature) + "," + knum("followers", followers) +
                              "," + knum("following", following) + "," + knum("likes", likes) +
                              "," + knum("works", works) + "}";

    return "{" + kv("work_id", work_id) + "," + kv("title", title) + "," + kv("desc", desc_text) +
           "," + kv("cover", cover) + "," + kv("share_url", share_url) + "," +
           kv("media_type", is_images ? "images" : "video") + "," + kv("create_time", create_time) +
           "," + kv("location", location) + "," + knum("duration", duration) + "," +
           knum("digg", digg) + "," + knum("comment", comment) + "," + knum("view", view) + "," +
           knum("share", 0) + "," + q("author") + ":" + author_json + "," + q("medias") + ":[" +
           medias + "]}";
}

// 详情接口响应 → {"ok":1,"work":{...}} 或 {"ok":0,"error":"..."}
inline std::string parse_detail(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr aweme = root->get("aweme_detail");
    if (!aweme || aweme->type != Type::Object) {
        std::string reason = "作品不可见（私有/删除/限流）";
        ValuePtr fd = root->get("filter_detail");
        if (fd && fd->type == Type::Object) {
            ValuePtr msg = fd->get("detail_msg");
            if (msg && !msg->as_str().empty())
                reason = msg->as_str();
        }
        return "{\"ok\":0,\"error\":" + q(reason) + "}";
    }
    std::string work = parse_aweme(aweme);
    if (work.empty())
        return "{\"ok\":0,\"error\":\"未解析到媒体地址\"}";
    return "{\"ok\":1,\"work\":" + work + "}";
}

// 列表接口响应（作者作品 aweme_list[] 或搜索 data[].aweme_info）→ {"ok":1,"works":[...]}
inline std::string parse_aweme_list(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    std::string items;
    auto push = [&items](const ValuePtr& aweme) {
        std::string w = parse_aweme(aweme);
        if (!w.empty()) {
            if (!items.empty())
                items += ",";
            items += w;
        }
    };
    ValuePtr list = root->get("aweme_list");
    if (list && list->type == Type::Array) {
        for (const auto& it : list->arr)
            push(it);
    } else {
        ValuePtr data = root->get("data");
        if (data && data->type == Type::Array) {
            for (const auto& it : data->arr) {
                if (!it || it->type != Type::Object)
                    continue;
                ValuePtr info = it->get("aweme_info");
                push(info ? info : it);
            }
        }
    }
    return "{\"ok\":1,\"works\":[" + items + "]}";
}

// 评论接口响应 → {"ok":1,"comments":[...],"has_more":0/1,"cursor":"..."}
inline std::string parse_comments(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    std::string items;
    ValuePtr list = root->get("comments");
    if (list && list->type == Type::Array) {
        for (const auto& c : list->arr) {
            if (!c || c->type != Type::Object)
                continue;
            std::string nick, uid, avatar, text;
            int64_t digg = 0;
            ValuePtr user = c->get("user");
            if (user && user->type == Type::Object) {
                if (auto n = user->get("nickname"))
                    nick = n->as_str();
                if (auto u = user->get("uid"))
                    uid = u->as_str_or_num();
                avatar = first_url(user->get("avatar_thumb"));
            }
            if (auto t = c->get("text"))
                text = t->as_str();
            if (auto d = c->get("digg_count"))
                digg = d->as_int();
            if (!items.empty())
                items += ",";
            items += "{" + kv("user_id", uid) + "," + kv("nickname", nick) + "," +
                     kv("avatar", avatar) + "," + kv("text", text) + "," + knum("digg", digg) +
                     "}";
        }
    }
    ValuePtr hm = root->get("has_more");
    int has_more = (hm && hm->as_int() != 0) ? 1 : 0;
    std::string cursor;
    ValuePtr cv = root->get("cursor");
    if (cv)
        cursor = cv->as_str_or_num();
    return "{\"ok\":1,\"comments\":[" + items + "],\"has_more\":" + std::to_string(has_more) +
           "," + kv("cursor", cursor) + "}";
}

// 用户资料接口响应 → {"ok":1,"author":{...}}
inline std::string parse_user(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr user = root->get("user");
    if (!user || user->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 user 节点\"}";
    std::string author_id, sec_uid, nickname, avatar, signature;
    int64_t followers = 0, following = 0, likes = 0, works = 0;
    if (auto n = user->get("nickname"))
        nickname = n->as_str();
    if (auto su = user->get("sec_uid"))
        sec_uid = su->as_str();
    if (auto u = user->get("uid"))
        author_id = u->as_str_or_num();
    if (auto sig = user->get("signature"))
        signature = sig->as_str();
    if (auto v = user->get("follower_count"))
        followers = v->as_int();
    if (auto v = user->get("following_count"))
        following = v->as_int();
    if (auto v = user->get("total_favorited"))
        likes = v->as_int();
    if (auto v = user->get("aweme_count"))
        works = v->as_int();
    for (const char* key : {"avatar_larger", "avatar_medium", "avatar_thumb"}) {
        avatar = first_url(user->get(key));
        if (!avatar.empty())
            break;
    }
    std::string author_json = "{" + kv("id", author_id) + "," + kv("sec_uid", sec_uid) + "," +
                              kv("name", nickname) + "," + kv("avatar", avatar) + "," +
                              kv("signature", signature) + "," + knum("followers", followers) +
                              "," + knum("following", following) + "," + knum("likes", likes) +
                              "," + knum("works", works) + "}";
    return "{\"ok\":1,\"author\":" + author_json + "}";
}

// 直播间接口响应 → {"ok":1,"room_id","title","stream_url","quality"}
inline std::string parse_live(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr data = root->get("data");
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 data\"}";
    ValuePtr room;
    ValuePtr rdata = data->get("data");
    if (rdata && rdata->type == Type::Array && !rdata->arr.empty())
        room = rdata->arr[0];
    if (!room || room->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少房间数据\"}";

    std::string title, flv_url, hls_url, quality;
    std::string flv_quality, hls_quality;
    ValuePtr t = room->get("title");
    if (t)
        title = t->as_str();
    ValuePtr stream = room->get("stream_url");
    if (stream && stream->type == Type::Object) {
        ValuePtr flv = stream->get("flv_pull_url");
        if (flv && flv->type == Type::Object) {
            for (const char* key : {"FULL_HD1", "HD1", "SD1", "SD2"}) {
                ValuePtr u = flv->get(key);
                if (u && u->type == Type::String && !u->as_str().empty()) {
                    flv_url = u->as_str();
                    flv_quality = key;
                    break;
                }
            }
            if (flv_url.empty()) {
                for (const auto& kv2 : flv->obj) {
                    if (kv2.second && kv2.second->type == Type::String &&
                        !kv2.second->as_str().empty()) {
                        flv_url = kv2.second->as_str();
                        flv_quality = kv2.first;
                        break;
                    }
                }
            }
        }
        // HLS 流：Dart 端 HLS 引擎可直接录制（Android 无 ffmpeg 也能录）
        ValuePtr hls = stream->get("hls_pull_url_map");
        if (hls && hls->type == Type::Object) {
            for (const char* key : {"FULL_HD1", "HD1", "SD1", "SD2"}) {
                ValuePtr u = hls->get(key);
                if (u && u->type == Type::String && !u->as_str().empty()) {
                    hls_url = u->as_str();
                    hls_quality = key;
                    break;
                }
            }
            if (hls_url.empty()) {
                for (const auto& kv2 : hls->obj) {
                    if (kv2.second && kv2.second->type == Type::String &&
                        !kv2.second->as_str().empty()) {
                        hls_url = kv2.second->as_str();
                        hls_quality = kv2.first;
                        break;
                    }
                }
            }
        }
    }
    if (hls_url.empty() && flv_url.empty())
        return "{\"ok\":0,\"error\":\"未开播或无拉流地址\"}";
    // 主播信息（owner 节点）：作者名/ID/sec_uid/头像，供媒体库与详情展示
    std::string room_id, owner_id, owner_sec, owner_name, owner_avatar;
    if (auto v = room->get("id_str"))
        room_id = v->as_str_or_num();
    if (room_id.empty()) {
        if (auto v = room->get("id"))
            room_id = v->as_str_or_num();
    }
    ValuePtr owner = room->get("owner");
    if (!owner || owner->type != Type::Object)
        owner = room->get("owner_info");
    if (owner && owner->type == Type::Object) {
        if (auto n = owner->get("nickname"))
            owner_name = trim_text(n->as_str());
        if (owner_name.empty()) {
            if (auto n = owner->get("name"))
                owner_name = trim_text(n->as_str());
        }
        if (owner_name.empty()) {
            ValuePtr uid = owner->get("unique_id");
            if (!uid)
                uid = owner->get("display_id");
            if (uid) {
                std::string cand = trim_text(uid->as_str());
                if (!cand.empty() && !is_numeric_id(cand))
                    owner_name = cand;
            }
        }
        if (auto s = owner->get("sec_uid"))
            owner_sec = s->as_str();
        if (auto u = owner->get("id_str"))
            owner_id = u->as_str_or_num();
        if (owner_id.empty()) {
            if (auto u = owner->get("id"))
                owner_id = u->as_str_or_num();
        }
        if (owner_id.empty()) {
            if (auto u = owner->get("uid"))
                owner_id = u->as_str_or_num();
        }
        for (const char* key : {"avatar_larger", "avatar_medium", "avatar_thumb"}) {
            owner_avatar = node_url_or_str(owner->get(key));
            if (!owner_avatar.empty())
                break;
        }
    }
    // stream_url 为优先 HLS 的当前流地址；quality 跟随实际选中的流
    const bool useHls = !hls_url.empty();
    const std::string stream_url = useHls ? hls_url : flv_url;
    quality = useHls ? hls_quality : flv_quality;
    return "{\"ok\":1," + kv("title", title) + "," + kv("room_id", room_id) +
           ",\"owner\":{" + kv("id", owner_id) + "," + kv("sec_uid", owner_sec) +
           "," + kv("name", owner_name) + "," + kv("avatar", owner_avatar) +
           "}," + kv("hls_url", hls_url) + "," + kv("flv_url", flv_url) +
           "," + kv("stream_url", stream_url) + "," + kv("quality", quality) +
           "}";
}

} // namespace dy
} // namespace mediadl
