// net.h —— CLI 网络 / 下载 / ffmpeg / native API 适配（公共基础设施）
//
// 平台算法（签名 / 解析 / 提取）全部调用 native 核心 C API（mediadl.h），
// 本文件只负责网络请求、文件下载、ffmpeg 调用与统一作品 JSON 转换。

#pragma once

#include <curl/curl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <vector>

#include "../../../native/include/mediadl.h"
#include "common.h"
#include "log.h"

namespace cli {

inline std::string g_proxy;

// 接管 native C API 返回字符串（自动 mediadl_free）
inline std::string take(char* p) {
    if (!p)
        return "";
    std::string s(p);
    mediadl_free(p);
    return s;
}

struct HttpResult {
    long code = 0;
    std::string body;
    std::string final_url;
    std::string err;
};

inline size_t write_cb(char* ptr, size_t size, size_t nmemb, void* userdata) {
    auto* out = static_cast<std::string*>(userdata);
    out->append(ptr, size * nmemb);
    return size * nmemb;
}

inline HttpResult http_get(const std::string& url, const std::string& ua,
                           const std::string& referer = "", const std::string& cookie = "",
                           bool follow = true, int timeout = 20) {
    HttpResult r;
    CURL* h = curl_easy_init();
    if (!h) {
        r.code = -1;
        r.err = "curl init failed";
        return r;
    }
    curl_easy_setopt(h, CURLOPT_URL, url.c_str());
    curl_easy_setopt(h, CURLOPT_USERAGENT, ua.c_str());
    if (!referer.empty())
        curl_easy_setopt(h, CURLOPT_REFERER, referer.c_str());
    curl_easy_setopt(h, CURLOPT_TIMEOUT, static_cast<long>(timeout));
    curl_easy_setopt(h, CURLOPT_FOLLOWLOCATION, follow ? 1L : 0L);
    curl_easy_setopt(h, CURLOPT_MAXREDIRS, 5L);
    curl_easy_setopt(h, CURLOPT_SSL_VERIFYPEER, 0L);
    curl_easy_setopt(h, CURLOPT_SSL_VERIFYHOST, 0L);
    curl_easy_setopt(h, CURLOPT_WRITEFUNCTION, write_cb);
    curl_easy_setopt(h, CURLOPT_WRITEDATA, &r.body);
    curl_easy_setopt(h, CURLOPT_DNS_SERVERS, "223.5.5.5,119.29.29.29");
    if (!cookie.empty())
        curl_easy_setopt(h, CURLOPT_COOKIE, cookie.c_str());
    if (!g_proxy.empty())
        curl_easy_setopt(h, CURLOPT_PROXY, g_proxy.c_str());
    CURLcode rc = curl_easy_perform(h);
    if (rc != CURLE_OK) {
        r.code = -1;
        r.err = curl_easy_strerror(rc);
    } else {
        curl_easy_getinfo(h, CURLINFO_RESPONSE_CODE, &r.code);
        char* eff = nullptr;
        curl_easy_getinfo(h, CURLINFO_EFFECTIVE_URL, &eff);
        if (eff)
            r.final_url = eff;
    }
    curl_easy_cleanup(h);
    return r;
}

inline std::string resolve_redirect(const std::string& url, const std::string& ua,
                                    const std::string& cookie = "") {
    if (url.empty())
        return url;
    HttpResult r = http_get(url, ua, "", cookie, true, 15);
    return r.final_url.empty() ? url : r.final_url;
}

struct ProgressCtx {
    const char* label;
    std::chrono::steady_clock::time_point last = std::chrono::steady_clock::now();
    int last_pct = -1;
    bool done = false;
};

inline int progress_cb(void* p, curl_off_t dltotal, curl_off_t dlnow, curl_off_t, curl_off_t) {
    auto* ctx = static_cast<ProgressCtx*>(p);
    if (dltotal <= 0)
        return 0;
    bool finished = dlnow >= dltotal;
    if (finished && ctx->done)
        return 0;
    auto now = std::chrono::steady_clock::now();
    int pct = static_cast<int>(dlnow * 100 / dltotal);
    bool sec = now - ctx->last >= std::chrono::seconds(2);
    bool step = (pct / 10) > (ctx->last_pct / 10) || finished;
    if (!finished && !sec && !step)
        return 0;
    ctx->last = now;
    ctx->last_pct = pct;
    {
        std::lock_guard<std::mutex> lk(mdl::g_log_mtx);
        mdl::render_progress(ctx->label, pct, double(dlnow) / 1048576.0,
                             double(dltotal) / 1048576.0);
        std::fflush(stdout);
    }
    if (finished)
        ctx->done = true;
    return 0;
}

inline void random_delay(int min_ms, int max_ms) {
    if (max_ms <= min_ms) {
        std::this_thread::sleep_for(std::chrono::milliseconds(min_ms));
        return;
    }
    std::mt19937 rng(std::random_device{}());
    std::uniform_int_distribution<int> dist(min_ms, max_ms);
    std::this_thread::sleep_for(std::chrono::milliseconds(dist(rng)));
}

inline bool download_file(const std::string& url, const std::string& dest, const std::string& label,
                          const std::string& ua, const std::string& referer,
                          const std::string& cookie, std::string& err) {
    struct stat exist{};
    if (stat(dest.c_str(), &exist) == 0 && exist.st_size > 0) {
        mdl::log_info("已存在，跳过: " + dest);
        return true;
    }
    size_t slash = dest.find_last_of('/');
    if (slash != std::string::npos)
        mdl::ensure_dir(dest.substr(0, slash));
    for (int attempt = 1; attempt <= 3; ++attempt) {
        std::string tmp = dest + ".tmp";
        struct stat rst{};
        long resume =
            (stat(tmp.c_str(), &rst) == 0 && rst.st_size > 0) ? static_cast<long>(rst.st_size) : 0;
        FILE* fp = std::fopen(tmp.c_str(), resume > 0 ? "ab" : "wb");
        if (!fp) {
            err = "无法创建文件";
            return false;
        }
        CURL* h = curl_easy_init();
        curl_easy_setopt(h, CURLOPT_URL, url.c_str());
        if (resume > 0)
            curl_easy_setopt(h, CURLOPT_RESUME_FROM_LARGE, static_cast<curl_off_t>(resume));
        curl_easy_setopt(h, CURLOPT_USERAGENT, ua.c_str());
        if (!referer.empty())
            curl_easy_setopt(h, CURLOPT_REFERER, referer.c_str());
        curl_easy_setopt(h, CURLOPT_FOLLOWLOCATION, 1L);
        curl_easy_setopt(h, CURLOPT_MAXREDIRS, 5L);
        curl_easy_setopt(h, CURLOPT_SSL_VERIFYPEER, 0L);
        curl_easy_setopt(h, CURLOPT_SSL_VERIFYHOST, 0L);
        curl_easy_setopt(h, CURLOPT_CONNECTTIMEOUT, 20L);
        curl_easy_setopt(h, CURLOPT_LOW_SPEED_LIMIT, 1L);
        curl_easy_setopt(h, CURLOPT_LOW_SPEED_TIME, 30L);
        curl_easy_setopt(h, CURLOPT_DNS_SERVERS, "223.5.5.5,119.29.29.29");
        if (!cookie.empty())
            curl_easy_setopt(h, CURLOPT_COOKIE, cookie.c_str());
        if (!g_proxy.empty())
            curl_easy_setopt(h, CURLOPT_PROXY, g_proxy.c_str());
        curl_easy_setopt(h, CURLOPT_WRITEFUNCTION, write_cb);
        curl_easy_setopt(h, CURLOPT_WRITEDATA, fp);
        curl_easy_setopt(h, CURLOPT_NOPROGRESS, 0L);
        ProgressCtx ctx{label.c_str()};
        curl_easy_setopt(h, CURLOPT_XFERINFOFUNCTION, progress_cb);
        curl_easy_setopt(h, CURLOPT_XFERINFODATA, &ctx);
        char errbuf[CURL_ERROR_SIZE] = {0};
        curl_easy_setopt(h, CURLOPT_ERRORBUFFER, errbuf);
        CURLcode rc = curl_easy_perform(h);
        long code = 0;
        curl_easy_getinfo(h, CURLINFO_RESPONSE_CODE, &code);
        curl_easy_cleanup(h);
        std::fclose(fp);
        if (rc == CURLE_OK && (code == 200 || code == 206)) {
            struct stat st{};
            if (stat(tmp.c_str(), &st) == 0 && st.st_size > 0) {
                std::rename(tmp.c_str(), dest.c_str());
                return true;
            }
        }
        std::remove(tmp.c_str());
        err = "HTTP=" + std::to_string(code) + (errbuf[0] ? std::string(" ") + errbuf : "");
        if (attempt < 3) {
            mdl::log_warn("下载重试 (" + std::to_string(attempt) + "/3): " + err);
            random_delay(500, 1500);
        }
    }
    return false;
}

inline std::string shell_quote(const std::string& s) {
    std::string out = "'";
    for (char c : s) {
        if (c == '\'')
            out += "'\\''";
        else
            out.push_back(c);
    }
    out.push_back('\'');
    return out;
}

inline std::string find_ffmpeg() {
    const std::string dir = mdl::exe_dir();
    const char* names[] = {"ffmpeg-x64", "ffmpeg-arm64", "ffmpeg"};
    for (const char* n : names) {
        std::string p = dir + "/" + n;
        if (access(p.c_str(), X_OK) == 0)
            return p;
    }
    return "ffmpeg";
}

inline bool ffmpeg_merge(const std::string& video, const std::string& audio,
                         const std::string& out) {
    std::string cmd = find_ffmpeg() + " -y -loglevel error -i " + shell_quote(video);
    if (!audio.empty())
        cmd += " -i " + shell_quote(audio);
    cmd += " -c copy -movflags +faststart " + shell_quote(out);
    if (std::system(cmd.c_str()) != 0)
        return false;
    struct stat st{};
    return stat(out.c_str(), &st) == 0 && st.st_size > 0;
}

inline bool ffmpeg_remux(const std::string& in, const std::string& out) {
    std::string cmd = find_ffmpeg() + " -y -loglevel error -i " + shell_quote(in) +
                      " -c copy -movflags +faststart " + shell_quote(out);
    if (std::system(cmd.c_str()) != 0)
        return false;
    struct stat st{};
    return stat(out.c_str(), &st) == 0 && st.st_size > 0;
}

inline bool ffmpeg_record(const std::string& url, const std::string& out, int duration_sec) {
    std::string ts = out + ".ts";
    std::string cmd =
        find_ffmpeg() + " -y -loglevel warning -rw_timeout 15000000 -i " + shell_quote(url);
    if (duration_sec > 0)
        cmd += " -t " + std::to_string(duration_sec);
    cmd += " -c copy -f mpegts " + shell_quote(ts);
    if (std::system(cmd.c_str()) != 0)
        return false;
    if (ffmpeg_remux(ts, out)) {
        std::remove(ts.c_str());
        return true;
    }
    std::rename(ts.c_str(), out.c_str());
    struct stat st{};
    return stat(out.c_str(), &st) == 0 && st.st_size > 0;
}

// ============================== native 结果 JSON 解析 ==============================

struct MediaData {
    std::string url;
    std::string type; // video / image / audio
    std::string ext;
    int64_t duration = 0;
};

struct PageData {
    std::string cid;
    std::string part;
};

struct WorkData {
    mdl::AuthorInfo author;
    mdl::WorkInfo info;
    std::vector<MediaData> medias;
    std::vector<PageData> pages;
    std::string aid;
    std::string cid;
};

inline std::string join_path(const std::string& prefix, const char* key) {
    return prefix.empty() ? std::string(key) : prefix + "." + key;
}

inline std::string jstr(const std::string& json, const std::string& path) {
    return take(mediadl_json_get(json.c_str(), path.c_str()));
}

inline int64_t jnum(const std::string& json, const std::string& path) {
    const std::string s = jstr(json, path);
    return s.empty() ? 0 : std::strtoll(s.c_str(), nullptr, 10);
}

inline bool jhas(const std::string& json, const std::string& path) {
    return mediadl_json_has(json.c_str(), path.c_str()) == 1;
}

inline int jlen(const std::string& json, const std::string& path) {
    return mediadl_json_len(json.c_str(), path.c_str());
}

inline std::string jfield(const std::string& json, const std::string& prefix, const char* key) {
    return jstr(json, join_path(prefix, key));
}

inline int64_t jfield_num(const std::string& json, const std::string& prefix, const char* key) {
    return jnum(json, join_path(prefix, key));
}

inline bool parse_ok(const std::string& json, std::string& err) {
    if (mediadl_json_is_object(json.c_str()) != 1) {
        err = "响应解析失败";
        return false;
    }
    const std::string ok = jstr(json, "ok");
    if (!ok.empty() && ok != "1") {
        err = jstr(json, "error");
        if (err.empty())
            err = "接口返回失败";
        return false;
    }
    return true;
}

inline mdl::AuthorInfo author_from_json(const std::string& json, const std::string& prefix,
                                        const std::string& platform) {
    mdl::AuthorInfo a;
    a.author_id = jfield(json, prefix, "id");
    a.sec_user_id = jfield(json, prefix, "sec_uid");
    a.nickname = jfield(json, prefix, "name");
    a.avatar = jfield(json, prefix, "avatar");
    a.signature = jfield(json, prefix, "signature");
    a.follower_count = jfield_num(json, prefix, "followers");
    a.following_count = jfield_num(json, prefix, "following");
    a.total_favorited = jfield_num(json, prefix, "likes");
    a.aweme_count = jfield_num(json, prefix, "works");
    if (a.share_url.empty()) {
        if (platform == "douyin" && !a.sec_user_id.empty())
            a.share_url = "https://www.douyin.com/user/" + a.sec_user_id;
        else if (platform == "bilibili" && !a.author_id.empty())
            a.share_url = "https://space.bilibili.com/" + a.author_id;
        else if (platform == "xiaohongshu" && !a.author_id.empty())
            a.share_url = "https://www.xiaohongshu.com/user/profile/" + a.author_id;
        else if (platform == "weibo" && !a.author_id.empty())
            a.share_url = "https://weibo.com/u/" + a.author_id;
    }
    return a;
}

inline WorkData work_from_json(const std::string& json, const std::string& prefix,
                               const std::string& platform) {
    WorkData out;
    out.info.platform = platform;
    out.info.work_id = jfield(json, prefix, "work_id");
    out.info.title = jfield(json, prefix, "title");
    out.info.cover_url = jfield(json, prefix, "cover");
    out.info.share_url = jfield(json, prefix, "share_url");
    out.info.media_type = jfield(json, prefix, "media_type");
    out.info.create_time = jfield(json, prefix, "create_time");
    out.info.location = jfield(json, prefix, "location");
    out.info.duration = jfield_num(json, prefix, "duration");
    out.info.stat.digg = jfield_num(json, prefix, "digg");
    out.info.stat.comment = jfield_num(json, prefix, "comment");
    out.info.stat.view = jfield_num(json, prefix, "view");
    out.info.stat.share = jfield_num(json, prefix, "share");
    out.author = author_from_json(json, join_path(prefix, "author"), platform);
    out.info.author = out.author;
    out.aid = jfield(json, prefix, "aid");
    out.cid = jfield(json, prefix, "cid");
    const std::string medias_path = join_path(prefix, "medias");
    const int media_count = jlen(json, medias_path);
    for (int i = 0; i < media_count; ++i) {
        const std::string mp = medias_path + "[" + std::to_string(i) + "]";
        MediaData md;
        md.url = jfield(json, mp, "url");
        md.type = jfield(json, mp, "type");
        md.ext = jfield(json, mp, "ext");
        md.duration = jfield_num(json, mp, "duration");
        if (!md.url.empty())
            out.medias.push_back(md);
    }
    const std::string pages_path = join_path(prefix, "pages");
    const int page_count = jlen(json, pages_path);
    for (int i = 0; i < page_count; ++i) {
        const std::string pp = pages_path + "[" + std::to_string(i) + "]";
        PageData pd;
        pd.cid = jfield(json, pp, "cid");
        pd.part = jfield(json, pp, "part");
        if (!pd.cid.empty())
            out.pages.push_back(pd);
    }
    return out;
}

inline bool work_response(const std::string& resp, const std::string& platform, WorkData& out,
                          std::string& err) {
    if (!parse_ok(resp, err))
        return false;
    if (!jhas(resp, "work")) {
        err = "响应缺少 work";
        return false;
    }
    out = work_from_json(resp, "work", platform);
    if (out.medias.empty() && platform != "bilibili" && platform != "hongguo") {
        err = "未解析到媒体地址";
        return false;
    }
    return true;
}

inline std::string ext_from_url(const std::string& url, const std::string& fallback) {
    std::string clean = url;
    size_t q = clean.find_first_of("?#");
    if (q != std::string::npos)
        clean = clean.substr(0, q);
    size_t slash = clean.find_last_of('/');
    size_t dot = clean.find_last_of('.');
    if (dot != std::string::npos && (slash == std::string::npos || dot > slash)) {
        std::string ext = clean.substr(dot + 1);
        if (!ext.empty() && ext.size() <= 5) {
            for (char& c : ext)
                c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
            return ext;
        }
    }
    return fallback;
}

inline void write_info_line(const std::string& path, const std::string& json) {
    if (path.empty())
        return;
    std::ofstream of(path, std::ios::app);
    of << json << "\n";
}

} // namespace cli
