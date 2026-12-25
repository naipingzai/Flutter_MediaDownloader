// mdlbili.h —— B 站解析器（算法移植自 MediaDownloader-CLI bilibili/src/main.cpp）
// WBI 签名 / 视频信息 / 播放地址 / 空间投稿 / 收藏夹 / 评论
#pragma once

#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstring>
#include <string>
#include <vector>

#include "core/crypto.h"
#include "core/json.h"
#include "core/jsonw.h"

namespace mediadl {
namespace bili {

inline const char* kUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/146.0.0.0 Safari/537.36";

// ============================== 工具 ==============================

// RFC3986 百分号编码（WBI 签名用大写 hex，仅字母数字 -_.~ 不转义）
inline std::string url_encode(const std::string& s) {
    static const char* hex = "0123456789ABCDEF";
    std::string out;
    out.reserve(s.size() * 3);
    for (unsigned char c : s) {
        if (std::isalnum(c) || c == '-' || c == '_' || c == '.' || c == '~') {
            out.push_back(static_cast<char>(c));
        } else {
            out.push_back('%');
            out.push_back(hex[c >> 4]);
            out.push_back(hex[c & 0x0F]);
        }
    }
    return out;
}

// 画质 id → 名称（对齐 CLI quality_name）
inline std::string quality_name(int q) {
    switch (q) {
        case 127: return "8K 超高清";
        case 126: return "杜比视界";
        case 125: return "HDR 真彩";
        case 120: return "4K 超清";
        case 116: return "1080P 60帧";
        case 112: return "1080P 高码率";
        case 80: return "1080P 高清";
        case 74: return "720P 60帧";
        case 64: return "720P 高清";
        case 32: return "480P 清晰";
        case 16: return "360P 流畅";
        default: return "未知";
    }
}

inline std::string normalize_fps(const std::string& fps) {
    if (fps.empty())
        return fps;
    double v = std::atof(fps.c_str());
    if (v > 0 && std::fabs(v - std::floor(v + 0.5)) < 0.01)
        return std::to_string(static_cast<int>(v + 0.5));
    char buf[32];
    std::snprintf(buf, sizeof(buf), "%g", v);
    return buf;
}

// ============================== 链接提取 ==============================

inline std::string extract_bvid(const std::string& text) {
    const std::string prefix = "BV";
    size_t pos = text.find(prefix);
    while (pos != std::string::npos) {
        if (pos + 12 <= text.size()) {
            std::string bv = text.substr(pos, 12);
            bool valid = true;
            for (char c : bv)
                if (!std::isalnum(static_cast<unsigned char>(c))) {
                    valid = false;
                    break;
                }
            if (valid)
                return bv;
        }
        pos = text.find(prefix, pos + 1);
    }
    return "";
}

// 空间链接/BV 号中提取 UP 主 mid（space.bilibili.com/<mid> 或纯数字）
inline std::string extract_mid(const std::string& text) {
    size_t p = text.find("space.bilibili.com/");
    if (p == std::string::npos)
        p = text.find("/space/");
    size_t start;
    if (p != std::string::npos) {
        size_t slash = text.find('/', p);
        // space.bilibili.com/<mid>：取域名后的数字
        if (text.find("space.bilibili.com/") == p) {
            start = p + std::strlen("space.bilibili.com/");
        } else {
            start = (slash == std::string::npos) ? p : slash + 1;
        }
    } else {
        for (char c : text)
            if (!std::isdigit(static_cast<unsigned char>(c)))
                return "";
        return text;
    }
    std::string mid;
    for (size_t i = start; i < text.size(); ++i) {
        if (std::isdigit(static_cast<unsigned char>(text[i])))
            mid.push_back(text[i]);
        else
            break;
    }
    return mid;
}

// ============================== WBI 签名 ==============================

inline const int* mixin_tab() {
    static const int kTab[64] = {46, 47, 18, 2,  53, 8,  23, 32, 15, 50, 10, 31, 58, 3,  45, 35,
                                 27, 43, 5,  49, 33, 9,  42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
                                 37, 48, 7,  16, 24, 55, 40, 61, 26, 17, 0,  1,  60, 51, 30, 4,
                                 22, 25, 54, 21, 56, 59, 6,  63, 57, 62, 11, 36, 20, 34, 44, 52};
    return kTab;
}

// img_key + sub_key → 32 位混淆 key
inline std::string mixin_key(const std::string& img_key, const std::string& sub_key) {
    std::string raw = img_key + sub_key;
    const int* tab = mixin_tab();
    std::string mixin;
    for (int i = 0; i < 64; ++i) {
        int idx = tab[i];
        if (idx < 0 || idx >= static_cast<int>(raw.size()))
            break;
        mixin.push_back(raw[idx]);
    }
    return mixin.substr(0, 32);
}

// WBI 签名：params_json 为 JSON 对象（{"mid":"1",...}），
// 附加 wts 后按 key 排序、清洗值中的 !'()*、urlencode 拼接，
// w_rid = md5(query + mixin_key)，返回 "k=v&...&wts=..&w_rid=.."。
// wts 显式传入（Dart 层传当前秒级时间戳，便于测试复现）。
inline std::string wbi_sign(const std::string& params_json, const std::string& img_key,
                            const std::string& sub_key, const std::string& wts) {
    using namespace mini_json;
    std::vector<std::pair<std::string, std::string>> params;
    ValuePtr root = parse(params_json);
    if (root && root->type == Type::Object) {
        for (const auto& kv : root->obj)
            params.emplace_back(kv.first, kv.second ? kv.second->as_str_or_num() : "");
    }
    params.emplace_back("wts", wts);
    for (auto& kv : params) {
        std::string clean;
        for (char c : kv.second) {
            if (c == '!' || c == '\'' || c == '(' || c == ')' || c == '*')
                continue;
            clean.push_back(c);
        }
        kv.second = clean;
    }
    std::sort(params.begin(), params.end(),
              [](const auto& a, const auto& b) { return a.first < b.first; });
    std::string query;
    for (size_t i = 0; i < params.size(); ++i) {
        if (i)
            query.push_back('&');
        query += url_encode(params[i].first) + "=" + url_encode(params[i].second);
    }
    std::string w_rid = crypto::md5_hex(query + mixin_key(img_key, sub_key));
    return query + "&w_rid=" + w_rid;
}

// ============================== 响应解析 ==============================

inline std::string jstr(const mini_json::ValuePtr& obj, const char* key) {
    if (!obj)
        return "";
    auto v = obj->get(key);
    return v ? v->as_str() : "";
}

inline std::string jstrnum(const mini_json::ValuePtr& obj, const char* key) {
    if (!obj)
        return "";
    auto v = obj->get(key);
    return v ? v->as_str_or_num() : "";
}

// 视频详情接口响应 → 统一作品 JSON + pages[{cid,part}]
inline std::string parse_view(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr code = root->get("code");
    if (!code || code->as_int() != 0) {
        auto msg = root->get("message");
        return "{\"ok\":0,\"error\":" + q(msg ? msg->as_str() : "接口返回错误") + "}";
    }
    ValuePtr data = root->get("data");
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 data\"}";

    std::string title, bvid, aid, cid, owner_mid, owner_name, owner_face, owner_sign, cover, desc,
        pubdate;
    int64_t duration = 0, view = 0, danmaku = 0, reply = 0, like = 0, share = 0;
    if (auto t = data->get("title"))
        title = t->as_str();
    if (auto c = data->get("cid"))
        cid = std::to_string(c->as_int());
    if (auto a = data->get("aid"))
        aid = std::to_string(a->as_int());
    if (auto b = data->get("bvid"))
        bvid = b->as_str();
    ValuePtr owner = data->get("owner");
    if (owner && owner->type == Type::Object) {
        if (auto m = owner->get("mid"))
            owner_mid = std::to_string(m->as_int());
        owner_name = jstr(owner, "name");
        owner_face = jstr(owner, "face");
        owner_sign = jstr(owner, "sign");
    }
    if (auto p = data->get("pic"))
        cover = p->as_str();
    if (auto de = data->get("desc"))
        desc = de->as_str();
    if (auto pd = data->get("pubdate"))
        pubdate = pd->as_str_or_num();
    if (auto du = data->get("duration"))
        duration = du->as_int();
    ValuePtr st = data->get("stat");
    if (st && st->type == Type::Object) {
        if (auto v = st->get("view"))
            view = v->as_int();
        if (auto v = st->get("danmaku"))
            danmaku = v->as_int();
        if (auto v = st->get("reply"))
            reply = v->as_int();
        if (auto v = st->get("like"))
            like = v->as_int();
        if (auto v = st->get("share"))
            share = v->as_int();
    }

    std::string pages;
    ValuePtr pgs = data->get("pages");
    if (pgs && pgs->type == Type::Array) {
        for (const auto& p : pgs->arr) {
            if (!p || p->type != Type::Object)
                continue;
            std::string pcid, ppart;
            if (auto pc = p->get("cid"))
                pcid = std::to_string(pc->as_int());
            if (auto pp = p->get("part"))
                ppart = pp->as_str();
            if (pcid.empty())
                continue;
            if (!pages.empty())
                pages += ",";
            pages += "{" + kv("cid", pcid) + "," + kv("part", ppart) + "}";
        }
    }

    std::string author_json = "{" + kv("id", owner_mid) + "," + kv("name", owner_name) + "," +
                              kv("avatar", owner_face) + "," + kv("signature", owner_sign) + "}";
    return "{\"ok\":1,\"work\":{" + kv("work_id", bvid) + "," + kv("aid", aid) + "," +
           kv("cid", cid) + "," + kv("title", title) + "," + kv("cover", cover) + "," +
           kv("share_url", bvid.empty() ? "" : "https://www.bilibili.com/video/" + bvid) + "," +
           kv("media_type", "video") + "," + kv("create_time", pubdate) + "," +
           kv("location", "") + "," + knum("duration", duration) + "," + knum("digg", like) + "," +
           knum("comment", reply) + "," + knum("view", view) + "," + knum("share", share) + "," +
           knum("danmaku", danmaku) + "," + kv("desc", desc) + "," + q("author") + ":" +
           author_json + ",\"pages\":[" + pages + "]}}";
}

// 播放地址接口响应 → {ok,video,audio,quality,quality_name,frame_rate,available[[id,name]...]}
inline std::string parse_playurl(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr code = root->get("code");
    if (!code || code->as_int() != 0) {
        auto msg = root->get("message");
        return "{\"ok\":0,\"error\":" + q(msg ? msg->as_str() : "接口返回错误") +
               "（Cookie 可能失效或需大会员）}";
    }
    ValuePtr data = root->get("data");
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 data\"}";

    auto best_of = [](const ValuePtr& arr) -> std::string {
        if (!arr || arr->type != Type::Array)
            return "";
        std::string best;
        int64_t best_bw = -1;
        for (const auto& it : arr->arr) {
            if (!it || it->type != Type::Object)
                continue;
            std::string url = jstr(it, "baseUrl");
            if (url.empty())
                url = jstr(it, "base_url");
            if (url.empty()) {
                auto backup = it->get("backupUrl");
                if (!backup)
                    backup = it->get("backup_url");
                if (backup && backup->type == Type::Array && !backup->arr.empty())
                    url = backup->arr[0] ? backup->arr[0]->as_str() : "";
            }
            if (url.empty())
                continue;
            auto bw = it->get("bandwidth");
            int64_t b = bw ? bw->as_int() : 0;
            if (b > best_bw) {
                best_bw = b;
                best = url;
            }
        }
        return best;
    };

    std::string video, audio, frame_rate;
    int quality = 0;
    std::string available;
    ValuePtr dash = data->get("dash");
    if (dash && dash->type == Type::Object) {
        ValuePtr varr = dash->get("video");
        if (varr && varr->type == Type::Array) {
            int64_t best_bw = -1;
            for (const auto& v : varr->arr) {
                if (!v || v->type != Type::Object)
                    continue;
                auto idv = v->get("id");
                int qid = idv ? static_cast<int>(idv->as_int()) : 0;
                if (!available.empty())
                    available += ",";
                available += "[" + std::to_string(qid) + "," + q(quality_name(qid)) + "]";
                std::string url = jstr(v, "baseUrl");
                if (url.empty())
                    url = jstr(v, "base_url");
                if (url.empty()) {
                    auto backup = v->get("backupUrl");
                    if (!backup)
                        backup = v->get("backup_url");
                    if (backup && backup->type == Type::Array && !backup->arr.empty())
                        url = backup->arr[0] ? backup->arr[0]->as_str() : "";
                }
                auto bw = v->get("bandwidth");
                int64_t b = bw ? bw->as_int() : 0;
                if (b > best_bw && !url.empty()) {
                    best_bw = b;
                    video = url;
                    quality = qid;
                    auto fr = v->get("frameRate");
                    if (!fr)
                        fr = v->get("frame_rate");
                    if (fr) {
                        std::string s = fr->as_str();
                        if (s.empty())
                            s = std::to_string(fr->as_int());
                        frame_rate = normalize_fps(s);
                    }
                }
            }
        }
        audio = best_of(dash->get("audio"));
        if (audio.empty()) {
            ValuePtr dolby = dash->get("dolby");
            if (dolby && dolby->type == Type::Object)
                audio = best_of(dolby->get("audio"));
        }
        if (quality == 0) {
            auto q = dash->get("quality");
            if (q)
                quality = static_cast<int>(q->as_int());
        }
    }

    if (video.empty()) {
        // 老格式 durl（FLV/MP4 直链）
        ValuePtr durl = data->get("durl");
        if (durl && durl->type == Type::Array && !durl->arr.empty()) {
            ValuePtr d0 = durl->arr[0];
            if (d0 && d0->type == Type::Object) {
                video = jstr(d0, "url");
                auto q = data->get("quality");
                quality = q ? static_cast<int>(q->as_int()) : 0;
            }
        }
    }
    if (video.empty())
        return "{\"ok\":0,\"error\":\"响应中无播放地址\"}";

    return "{\"ok\":1," + kv("video", video) + "," + kv("audio", audio) + "," +
           knum("quality", quality) + "," + kv("quality_name", quality_name(quality)) + "," +
           kv("frame_rate", frame_rate) + ",\"available\":[" + available + "]}";
}

// 空间投稿接口响应 → {ok,bvids[],total_pages,count}
inline std::string parse_space(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root || root->type != Type::Object)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr code = root->get("code");
    if (!code || code->as_int() != 0) {
        auto msg = root->get("message");
        return "{\"ok\":0,\"error\":" + q(msg ? msg->as_str() : "接口返回错误") + "}";
    }
    ValuePtr data = root->get("data");
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 data\"}";
    int64_t total_pages = 1, count = 0;
    ValuePtr pg = data->get("page");
    if (pg && pg->type == Type::Object) {
        if (auto tp = pg->get("count")) {
            count = tp->as_int();
            total_pages = (count + 29) / 30;
        }
    }
    std::string bvids;
    ValuePtr list = data->get("list");
    if (list && list->type == Type::Object) {
        ValuePtr vlist = list->get("vlist");
        if (vlist && vlist->type == Type::Array) {
            for (const auto& v : vlist->arr) {
                std::string bv = jstr(v, "bvid");
                if (!bv.empty()) {
                    if (!bvids.empty())
                        bvids += ",";
                    bvids += q(bv);
                }
            }
        }
    }
    return "{\"ok\":1,\"bvids\":[" + bvids + "]," + knum("total_pages", total_pages) + "," +
           knum("count", count) + "}";
}

// 收藏夹接口响应 → {ok,items[{bvid,title,up}],has_more}
inline std::string parse_favlist(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    std::string items;
    int has_more = 0;
    ValuePtr data = root->get("data");
    if (data && data->type == Type::Object) {
        ValuePtr medias = data->get("medias");
        if (medias && medias->type == Type::Array) {
            for (const auto& m : medias->arr) {
                if (!m || m->type != Type::Object)
                    continue;
                std::string bv = jstr(m, "bvid");
                if (bv.empty())
                    continue;
                std::string title = jstr(m, "title");
                std::string up;
                ValuePtr upper = m->get("upper");
                if (upper && upper->type == Type::Object)
                    up = jstr(upper, "name");
                if (!items.empty())
                    items += ",";
                items += "{" + kv("bvid", bv) + "," + kv("title", title) + "," + kv("up", up) +
                         "}";
            }
        }
        ValuePtr hm = data->get("has_more");
        has_more = (hm && hm->as_int() != 0) ? 1 : 0;
    }
    return "{\"ok\":1,\"items\":[" + items + "],\"has_more\":" + std::to_string(has_more) + "}";
}

// 评论接口响应 → {ok,comments[{user_id,nickname,avatar,signature,text,like,ctime}]}
inline std::string parse_comments(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr code = root->get("code");
    if (!code || code->as_int() != 0)
        return "{\"ok\":0,\"error\":\"接口返回错误\"}";
    std::string items;
    int64_t count = 0;
    ValuePtr data = root->get("data");
    if (data && data->type == Type::Object) {
        ValuePtr reps = data->get("replies");
        if (reps && reps->type == Type::Array) {
            for (const auto& rp : reps->arr) {
                if (!rp || rp->type != Type::Object)
                    continue;
                std::string nick, mid, avatar, sign, message;
                int64_t like = 0, ctime = 0;
                ValuePtr member = rp->get("member");
                if (member && member->type == Type::Object) {
                    if (auto u = member->get("uname"))
                        nick = u->as_str();
                    if (auto m = member->get("mid"))
                        mid = std::to_string(m->as_int());
                    if (auto f = member->get("face"))
                        avatar = f->as_str();
                    if (auto sg = member->get("sign"))
                        sign = sg->as_str();
                }
                ValuePtr content = rp->get("content");
                if (content && content->type == Type::Object) {
                    if (auto m = content->get("message"))
                        message = m->as_str();
                }
                if (auto lk = rp->get("like"))
                    like = lk->as_int();
                if (auto ct = rp->get("ctime"))
                    ctime = ct->as_int();
                if (!items.empty())
                    items += ",";
                items += "{" + kv("user_id", mid) + "," + kv("nickname", nick) + "," +
                         kv("avatar", avatar) + "," + kv("signature", sign) + "," +
                         kv("text", message) + "," + knum("like", like) + "," +
                         knum("ctime", ctime) + "}";
            }
        }
        ValuePtr page = data->get("page");
        if (page && page->type == Type::Object) {
            if (auto cnt = page->get("count"))
                count = cnt->as_int();
        }
    }
    return "{\"ok\":1,\"comments\":[" + items + "]," + knum("count", count) + "}";
}

// 合集/系列列表响应（seasons_archives_list / series/archives，形状一致）
// → {"ok":1,"name":合集名,"total":总数,"items":[{bvid,title}]}
inline std::string parse_season(const std::string& body) {
    using namespace mini_json;
    using namespace jsonw;
    ValuePtr root = parse(body);
    if (!root)
        return "{\"ok\":0,\"error\":\"响应不是有效 JSON\"}";
    ValuePtr code = root->get("code");
    if (code && code->as_int() != 0) {
        ValuePtr msg = root->get("message");
        std::string m = msg ? msg->as_str() : "";
        return "{\"ok\":0,\"error\":" +
               q("合集接口返回错误 " +
                 (m.empty() ? ("code=" + std::to_string(code->as_int()))
                            : m) +
                 "（可能需要登录 Cookie）") +
               "}";
    }
    ValuePtr data = root->get("data");
    if (!data || data->type != Type::Object)
        return "{\"ok\":0,\"error\":\"缺少 data\"}";
    ValuePtr meta = data->get("meta");
    std::string name = meta ? jstr(meta, "name") : "";
    int64_t total = 0;
    if (meta) {
        ValuePtr t = meta->get("total");
        if (t)
            total = t->as_int();
    }
    std::string items;
    ValuePtr archives = data->get("archives");
    if (archives && archives->type == Type::Array) {
        for (const auto& a : archives->arr) {
            if (!a || a->type != Type::Object)
                continue;
            std::string bv = jstr(a, "bvid");
            if (bv.empty())
                continue;
            std::string title = jstr(a, "title");
            if (!items.empty())
                items += ",";
            items += "{" + kv("bvid", bv) + "," + kv("title", title) + "}";
        }
    }
    return "{\"ok\":1," + kv("name", name) + "," + knum("total", total) +
           ",\"items\":[" + items + "]}";
}

} // namespace bili
} // namespace mediadl
