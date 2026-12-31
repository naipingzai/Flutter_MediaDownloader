// main.cpp —— MediaDownloader 统一命令行工具
//
// 所有平台算法（签名 / 解析 / 提取 / HLS 解密）直接复用 native 核心 C API（mediadl.h），
// 本文件只负责交互、参数解析、网络请求、文件下载与存储组织。

#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <ctime>
#include <fstream>
#include <map>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "core/common.h"
#include "core/log.h"
#include "core/net.h"

namespace {

using cli::download_file;
using cli::ext_from_url;
using cli::http_get;
using cli::HttpResult;
using cli::jnum;
using cli::jstr;
using cli::MediaData;
using cli::parse_ok;
using cli::resolve_redirect;
using cli::take;
using cli::work_response;
using cli::WorkData;

const char* VERSION = "1.0.0";

const char* UA_PC =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/146.0.0.0 Safari/537.36";
const char* UA_DY = UA_PC;
const char* UA_BILI = UA_PC;
const char* UA_XHS = UA_PC;
const char* UA_WB =
    "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) "
    "AppleWebKit/605.1.15 (KHTML, like Gecko) "
    "Version/16.0 Mobile/15E148 Safari/604.1";
const char* UA_HG =
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36";
const char* UA_HLS = UA_PC;

struct Options {
    std::string platform;
    std::string mode;
    std::string file;
    std::string search_kw;
    std::string out_dir;
    int threads = 4;
    int duration = 0;
    bool comments = false;
};

void usage(const char* prog) {
    std::printf(
        "MediaDownloader 命令行工具（统一工具，所有平台算法复用 native 核心）\n\n"
        "用法: %s --platform <平台> [选项]\n\n"
        "平台:\n"
        "      douyin | bilibili | xiaohongshu | weibo | hongguo | hls\n\n"
        "选项:\n"
        "      --platform, -p   平台\n"
        "      --mode, -m       模式（douyin: works/author/live/search；bilibili: "
        "view/author/favlist；\n"
        "                       其余平台自动识别输入类型）\n"
        "      --file, -f       输入文件（默认 data/<平台>/ 下对应文件）\n"
        "      --search         抖音关键词搜索\n"
        "      --threads        并发线程数（默认 4）\n"
        "      --proxy          HTTP/SOCKS 代理\n"
        "      --duration       直播录制时长（秒，0=手动停止）\n"
        "      --comments       额外抓取作品评论（抖音/B站）\n"
        "      --flat           平铺存储：媒体直接存下载输出目录\n"
        "      --no-work-dir    按作者目录但不建作品子目录\n"
        "      --no-avatar      不下载作者头像\n"
        "      --no-meta        不保存 json 元数据\n"
        "      --help           显示帮助\n"
        "      --version        显示版本\n",
        prog);
}

std::string data_dir() {
    std::string dir = mdl::exe_dir() + "/data";
    mdl::ensure_dir(dir);
    return dir;
}

// 各内容平台完全隔离：data/<平台>/ 下放各自 cookie、输入文件与下载输出目录
std::string platform_data_dir(const std::string& platform) {
    std::string dir = data_dir() + "/" + platform;
    mdl::ensure_dir(dir);
    mdl::ensure_dir(dir + "/" + mdl::kOutputDirName);
    return dir;
}

std::string default_input_file(const Options& opt) {
    const std::string dir = platform_data_dir(opt.platform);
    if (opt.platform == "douyin") {
        if (opt.mode == "author")
            return dir + "/authors.txt";
        if (opt.mode == "live")
            return dir + "/live.txt";
        return dir + "/works.txt";
    }
    if (opt.platform == "bilibili")
        return dir + "/videos.txt";
    if (opt.platform == "xiaohongshu")
        return dir + "/notes.txt";
    if (opt.platform == "weibo")
        return dir + "/users.txt";
    if (opt.platform == "hongguo")
        return dir + "/series.txt";
    if (opt.platform == "hls")
        return dir + "/links.txt";
    return dir + "/links.txt";
}

std::vector<std::string> read_lines(const std::string& path) {
    struct stat st{};
    if (stat(path.c_str(), &st) != 0) {
        std::ofstream of(path);
        of << "# 每行一条链接（以 # 开头为注释）\n";
        mdl::log_warn("已创建输入文件: " + path);
        return {};
    }
    std::vector<std::string> out;
    std::ifstream in(path);
    std::string line;
    while (std::getline(in, line)) {
        while (!line.empty() && (line.back() == '\r' || line.back() == ' ' || line.back() == '\t'))
            line.pop_back();
        size_t b = line.find_first_not_of(" \t");
        if (b == std::string::npos)
            continue;
        line = line.substr(b);
        if (line.empty() || line[0] == '#')
            continue;
        out.push_back(line);
    }
    return out;
}

std::string read_cookie(const std::string& path, const std::string& platform) {
    struct stat st{};
    if (stat(path.c_str(), &st) != 0) {
        std::ofstream of(path);
        of << "# 粘贴浏览器复制的 Cookie 到此文件（F12 -> Network -> 请求头 Cookie: 整行）\n";
        return "";
    }
    std::ifstream in(path);
    std::string line, cookie;
    while (std::getline(in, line)) {
        std::string s = line;
        while (!s.empty() && (s.back() == '\r' || s.back() == ' ' || s.back() == '\t'))
            s.pop_back();
        if (s.empty() || s[0] == '#')
            continue;
        if (s.rfind("Cookie:", 0) == 0)
            s = s.substr(7);
        cookie += (cookie.empty() ? "" : " ") + s;
    }
    (void)platform;
    return cookie;
}

// 通用作者头像 / 封面 / 媒体下载
bool download_work_media(const WorkData& work, const Options& opt, const std::string& cookie,
                         const std::string& ua, const std::string& referer,
                         const std::string& platform) {
    const mdl::AuthorInfo& a = work.author;
    std::string author_dir = mdl::ensure_author_dir(opt.out_dir, a);
    if (!mdl::g_store.no_avatar && !a.avatar.empty()) {
        std::string info_dir = author_dir + "/作者信息";
        mdl::ensure_dir(info_dir);
        std::string dest = info_dir + "/avatar." + ext_from_url(a.avatar, "jpg");
        std::string err;
        download_file(a.avatar, dest, "头像", ua, referer, cookie, err);
    }
    std::string work_dir = mdl::ensure_work_dir(author_dir, work.info);
    mdl::save_work_json(author_dir, work.info);
    std::string base = mdl::format_filename("", a.nickname, work.info.title, work.info.work_id,
                                            work.info.create_time, platform);
    if (!work.info.cover_url.empty()) {
        std::string cover =
            work_dir + "/" + base + "_cover." + ext_from_url(work.info.cover_url, "jpg");
        std::string err;
        download_file(work.info.cover_url, cover, base + " 封面", ua, referer, cookie, err);
    }
    const auto& medias = work.medias;
    bool any = false;
    bool ok = true;
    for (size_t i = 0; i < medias.size(); ++i) {
        const MediaData& m = medias[i];
        std::string def_ext = m.type == "image" ? "jpg" : (m.type == "audio" ? "m4a" : "mp4");
        std::string ext = m.ext.empty() ? ext_from_url(m.url, def_ext) : m.ext;
        std::string suffix = medias.size() > 1 ? "_" + std::to_string(i + 1) : "";
        std::string dest = work_dir + "/" + base + suffix + "." + ext;
        std::string err;
        if (download_file(m.url, dest, base + suffix, ua, referer, cookie, err)) {
            any = true;
        } else {
            ok = false;
            mdl::log_error("下载失败: " + m.url + "（" + err + "）");
        }
        if (i + 1 < medias.size())
            cli::random_delay(300, 1000);
    }
    if (medias.empty())
        any = true;
    mdl::log_info("完成: " + (work.info.title.empty() ? work.info.work_id : work.info.title));
    return any && ok;
}

std::string url_encode(const std::string& s) {
    return take(mediadl_url_encode(s.c_str(), ""));
}

// ============================== 抖音 ==============================

std::string dy_base_query() {
    return take(mediadl_dy_base_params());
}

bool dy_fetch_comments(const WorkData& work, const std::string& dir, const std::string& cookie) {
    if (work.info.work_id.empty())
        return false;
    std::string cursor = "0";
    std::ofstream out(dir + "/comments.jsonl", std::ios::app);
    int pages = 0;
    while (pages++ < 20) {
        std::string q =
            dy_base_query() + "&aweme_id=" + work.info.work_id + "&cursor=" + cursor + "&count=20";
        std::string signed_q = take(mediadl_dy_sign(q.c_str(), UA_DY, cookie.c_str()));
        HttpResult r = http_get("https://www.douyin.com/aweme/v1/web/comment/list/?" + signed_q,
                                UA_DY, "https://www.douyin.com/", cookie);
        if (r.code != 200 || r.body.empty())
            break;
        std::string parsed = take(mediadl_dy_parse_comments(r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err))
            break;
        const int comment_count = cli::jlen(parsed, "comments");
        if (comment_count <= 0)
            break;
        for (int ci = 0; ci < comment_count; ++ci) {
            const std::string cp = "comments[" + std::to_string(ci) + "]";
            std::string user_id, nickname, avatar, text;
            const std::string user_prefix = cp + ".user";
            if (cli::jhas(parsed, user_prefix)) {
                nickname = jstr(parsed, user_prefix + ".nickname");
                user_id = jstr(parsed, user_prefix + ".uid");
                avatar = jstr(parsed, user_prefix + ".avatar");
            }
            text = jstr(parsed, cp + ".text");
            const int64_t digg = jnum(parsed, cp + ".digg");
            out << "{\"work_id\":" << mdl::json_quote(work.info.work_id)
                << ",\"user_id\":" << mdl::json_quote(user_id)
                << ",\"nickname\":" << mdl::json_quote(nickname)
                << ",\"avatar\":" << mdl::json_quote(avatar)
                << ",\"text\":" << mdl::json_quote(text) << ",\"digg\":" << digg << "}\n";
        }
        if (jnum(parsed, "has_more") == 0)
            break;
        std::string next = jstr(parsed, "cursor");
        if (next.empty() || next == cursor)
            break;
        cursor = next;
        cli::random_delay(600, 1000);
    }
    return true;
}

bool dy_download_one(const std::string& aweme_id, const Options& opt, const std::string& cookie) {
    std::string q = dy_base_query() + "&aweme_id=" + url_encode(aweme_id);
    std::string signed_q = take(mediadl_dy_sign(q.c_str(), UA_DY, cookie.c_str()));
    HttpResult r = http_get("https://www.douyin.com/aweme/v1/web/aweme/detail/?" + signed_q, UA_DY,
                            "https://www.douyin.com/", cookie);
    if (r.code != 200 || r.body.empty()) {
        mdl::log_error("详情请求失败 HTTP=" + std::to_string(r.code));
        return false;
    }
    std::string parsed = take(mediadl_dy_parse_detail(r.body.c_str()));
    WorkData work;
    std::string err;
    if (!work_response(parsed, "douyin", work, err)) {
        mdl::log_error("解析失败: " + err);
        return false;
    }
    mdl::log_info("作品: " + work.info.title + "（@" + work.author.nickname + "）");
    bool ok = download_work_media(work, opt, cookie, UA_DY, "https://www.douyin.com/", "douyin");
    if (opt.comments && ok) {
        std::string adir = mdl::ensure_author_dir(opt.out_dir, work.author);
        std::string wdir = mdl::ensure_work_dir(adir, work.info);
        dy_fetch_comments(work, wdir, cookie);
    }
    return ok;
}

bool dy_download_author(const std::string& raw, const Options& opt, const std::string& cookie) {
    std::string text = raw;
    std::string sec_uid = take(mediadl_dy_extract_sec_uid(text.c_str()));
    if (sec_uid.empty()) {
        std::string url = take(mediadl_extract_url(text.c_str()));
        if (!url.empty()) {
            std::string final_url = resolve_redirect(url, UA_DY, cookie);
            sec_uid = take(mediadl_dy_extract_sec_uid(final_url.c_str()));
        }
    }
    if (sec_uid.empty()) {
        mdl::log_error("无法提取作者 sec_user_id: " + raw);
        return false;
    }
    // 作者资料
    mdl::AuthorInfo author;
    author.sec_user_id = sec_uid;
    author.share_url = "https://www.douyin.com/user/" + sec_uid;
    {
        std::string q = dy_base_query() + "&sec_user_id=" + url_encode(sec_uid) +
                        "&publish_video_strategy_type=2";
        std::string signed_q = take(mediadl_dy_sign(q.c_str(), UA_DY, cookie.c_str()));
        HttpResult r =
            http_get("https://www.douyin.com/aweme/v1/web/user/profile/other/?" + signed_q, UA_DY,
                     "https://www.douyin.com/", cookie);
        if (r.code == 200 && !r.body.empty()) {
            std::string parsed = take(mediadl_dy_parse_user(r.body.c_str()));
            std::string author_err;
            if (parse_ok(parsed, author_err)) {
                if (cli::jhas(parsed, "author"))
                    author = cli::author_from_json(parsed, "author", "douyin");
                if (author.sec_user_id.empty())
                    author.sec_user_id = sec_uid;
                if (author.share_url.empty())
                    author.share_url = "https://www.douyin.com/user/" + sec_uid;
                mdl::log_info("作者: " + mdl::author_summary(author));
            }
        }
    }
    std::string cursor = "0";
    int page = 0;
    int total = 0;
    while (page++ < 50) {
        std::string q = dy_base_query() + "&sec_user_id=" + url_encode(sec_uid) +
                        "&max_cursor=" + url_encode(cursor) + "&count=20&locate_query=false";
        std::string signed_q = take(mediadl_dy_sign(q.c_str(), UA_DY, cookie.c_str()));
        HttpResult r = http_get("https://www.douyin.com/aweme/v1/web/aweme/post/?" + signed_q,
                                UA_DY, "https://www.douyin.com/", cookie);
        if (r.code != 200 || r.body.empty()) {
            mdl::log_warn("作者作品请求失败 HTTP=" + std::to_string(r.code));
            break;
        }
        std::string parsed = take(mediadl_dy_parse_aweme_list(r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err))
            break;
        const int work_count = cli::jlen(parsed, "works");
        if (work_count <= 0)
            break;
        for (int wi = 0; wi < work_count; ++wi) {
            WorkData w = cli::work_from_json(
                parsed, "works[" + std::to_string(wi) + "]", "douyin");
            if (w.author.nickname.empty()) {
                w.author = author;
                w.info.author = author;
            }
            mdl::log_info("作品: " + w.info.title + "（@" + w.author.nickname + "）");
            download_work_media(w, opt, cookie, UA_DY, "https://www.douyin.com/", "douyin");
            ++total;
            cli::random_delay(600, 1200);
        }
        const int has_more = static_cast<int>(jnum(r.body, "has_more"));
        std::string next = jstr(r.body, "max_cursor");
        if (has_more == 0 || next.empty() || next == cursor)
            break;
        cursor = next;
    }
    mdl::log_info("作者作品完成，共 " + std::to_string(total) + " 个");
    return total > 0;
}

bool dy_search(const Options& opt, const std::string& cookie) {
    std::string keyword = opt.search_kw;
    if (keyword.empty()) {
        mdl::log_error("搜索需要提供 --search 关键词");
        return false;
    }
    int total = 0;
    for (int page = 0; page < 10; ++page) {
        std::string q = "keyword=" + url_encode(keyword) +
                        "&search_channel=aweme_general&sort_type=0&publish_time=0&offset=" +
                        std::to_string(page * 20) +
                        "&count=20&device_platform=webapp&aid=6383&channel=channel_pc_web"
                        "&version_code=170400&version_name=17.4.0&cookie_enabled=true"
                        "&screen_width=1920&screen_height=1080&browser_language=zh-CN"
                        "&browser_platform=Win32&browser_name=Chrome&browser_version=146.0.0.0";
        std::string signed_q = take(mediadl_dy_sign_search(q.c_str(), UA_DY, cookie.c_str()));
        HttpResult r = http_get("https://www.douyin.com/aweme/v1/web/search/item/?" + signed_q,
                                UA_DY, "https://www.douyin.com/", cookie);
        if (r.code != 200 || r.body.empty()) {
            mdl::log_warn("搜索请求失败（第 " + std::to_string(page + 1) + " 页）");
            break;
        }
        std::string parsed = take(mediadl_dy_parse_aweme_list(r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err))
            break;
        const int work_count = cli::jlen(parsed, "works");
        if (work_count <= 0)
            break;
        for (int wi = 0; wi < work_count; ++wi) {
            WorkData w = cli::work_from_json(
                parsed, "works[" + std::to_string(wi) + "]", "douyin");
            mdl::log_info("作品: " + w.info.title + "（@" + w.author.nickname + "）");
            download_work_media(w, opt, cookie, UA_DY, "https://www.douyin.com/", "douyin");
            ++total;
            if (total >= 200)
                break;
        }
        if (total >= 200)
            break;
        cli::random_delay(800, 1500);
    }
    mdl::log_info("搜索完成，共 " + std::to_string(total) + " 个作品");
    return total > 0;
}

bool dy_live(const std::string& raw, const Options& opt, const std::string& cookie) {
    std::string rid = take(mediadl_dy_extract_web_rid(raw.c_str()));
    if (rid.empty()) {
        std::string url = take(mediadl_extract_url(raw.c_str()));
        if (!url.empty()) {
            std::string final_url = resolve_redirect(url, UA_DY, cookie);
            rid = take(mediadl_dy_extract_web_rid(final_url.c_str()));
        }
    }
    if (rid.empty()) {
        mdl::log_error("无法提取直播间号: " + raw);
        return false;
    }
    std::string q =
        "aid=6383&app_name=douyin_web&live_id=1&device_platform=web&language=zh-CN"
        "&enter_from=web_live&cookie_enabled=true&browser_language=zh-CN"
        "&browser_platform=MacIntel&browser_name=Chrome&browser_version=146.0.0.0&web_rid=" +
        rid;
    std::string signed_q = take(mediadl_dy_sign(q.c_str(), UA_DY, cookie.c_str()));
    HttpResult r = http_get("https://live.douyin.com/webcast/room/web/enter/?" + signed_q, UA_DY,
                            "https://live.douyin.com/", cookie);
    if (r.code != 200 || r.body.empty()) {
        mdl::log_error("直播间请求失败 HTTP=" + std::to_string(r.code));
        return false;
    }
    std::string parsed = take(mediadl_dy_parse_live(r.body.c_str()));
    std::string err;
    if (!parse_ok(parsed, err)) {
        mdl::log_error("直播解析失败: " + err);
        return false;
    }
    std::string title = jstr(parsed, "title");
    std::string stream_url = jstr(parsed, "stream_url");
    if (stream_url.empty())
        stream_url = jstr(parsed, "flv_url");
    if (stream_url.empty()) {
        mdl::log_error("未开播或无拉流地址");
        return false;
    }
    std::string safe = mdl::sanitize_filename(title.empty() ? ("直播_" + rid) : title);
    std::string dir = opt.out_dir + "/直播_" + rid;
    mdl::ensure_dir(dir);
    std::string out = dir + "/" + safe + "_" + rid + ".mp4";
    {
        std::ofstream of(dir + "/info.json");
        of << "{\"room_id\":" << mdl::json_quote(rid) << ",\"title\":" << mdl::json_quote(title)
           << ",\"stream_url\":" << mdl::json_quote(stream_url) << "}\n";
    }
    mdl::log_info("开始录制: " + out);
    if (!cli::ffmpeg_record(stream_url, out, opt.duration)) {
        mdl::log_error("录制失败");
        return false;
    }
    mdl::log_info("录制完成: " + out);
    return true;
}

bool run_douyin(const Options& opt, const std::string& cookie, const std::string& file) {
    if (opt.mode == "search" || !opt.search_kw.empty())
        return dy_search(opt, cookie);
    auto lines = read_lines(file);
    if (lines.empty()) {
        mdl::log_warn("输入文件为空: " + file);
        return true;
    }
    int ok = 0;
    for (const auto& line : lines) {
        if (opt.mode == "author") {
            if (dy_download_author(line, opt, cookie))
                ++ok;
        } else if (opt.mode == "live") {
            if (dy_live(line, opt, cookie))
                ++ok;
        } else {
            std::string url = take(mediadl_extract_url(line.c_str()));
            std::string final_url = url.empty() ? line : resolve_redirect(url, UA_DY, cookie);
            std::string id = take(mediadl_dy_extract_aweme_id(final_url.c_str()));
            if (id.empty())
                id = take(mediadl_dy_extract_aweme_id(line.c_str()));
            if (id.empty()) {
                mdl::log_error("无法提取作品 ID: " + line);
                continue;
            }
            if (dy_download_one(id, opt, cookie))
                ++ok;
            cli::random_delay(800, 1500);
        }
    }
    mdl::log_info("抖音处理完成: " + std::to_string(ok) + "/" + std::to_string(lines.size()));
    return ok > 0 || lines.empty();
}

// ============================== B 站 ==============================

bool bili_wbi_keys(const std::string& cookie, std::string& img_key, std::string& sub_key) {
    HttpResult r = http_get("https://api.bilibili.com/x/web-interface/nav", UA_BILI,
                            "https://www.bilibili.com/", cookie);
    if (!cli::jhas(r.body, "data.wbi_img"))
        return false;
    auto key_from_url = [](const std::string& url) -> std::string {
        size_t slash = url.find_last_of('/');
        size_t dot = url.find_last_of('.');
        if (slash == std::string::npos)
            return "";
        size_t start = slash + 1;
        size_t end = (dot != std::string::npos && dot > start) ? dot : url.size();
        return url.substr(start, end - start);
    };
    img_key = key_from_url(jstr(r.body, "data.wbi_img.img_url"));
    sub_key = key_from_url(jstr(r.body, "data.wbi_img.sub_url"));
    return !img_key.empty() && !sub_key.empty();
}

std::string bili_signed_query(const std::string& params_json, const std::string& cookie,
                              bool& used_wbi) {
    std::string img_key, sub_key;
    if (bili_wbi_keys(cookie, img_key, sub_key)) {
        used_wbi = true;
        long long wts = static_cast<long long>(time(nullptr));
        return take(mediadl_bili_wbi_sign(params_json.c_str(), img_key.c_str(), sub_key.c_str(),
                                          std::to_string(wts).c_str()));
    }
    used_wbi = false;
    return "";
}

std::string bili_signed_query_str(const std::map<std::string, std::string>& kv,
                                  const std::string& cookie, bool& used_wbi) {
    std::string json = "{";
    bool first = true;
    for (const auto& e : kv) {
        if (!first)
            json += ",";
        first = false;
        json += mdl::json_quote(e.first) + ":" + mdl::json_quote(e.second);
    }
    json += "}";
    return bili_signed_query(json, cookie, used_wbi);
}

std::string bili_unsigned_query(const std::map<std::string, std::string>& kv) {
    std::string q;
    for (const auto& e : kv) {
        if (!q.empty())
            q += "&";
        q += url_encode(e.first) + "=" + url_encode(e.second);
    }
    return q;
}

bool bili_download_video(const std::string& bvid, const Options& opt, const std::string& cookie,
                         std::string& err) {
    HttpResult vr = http_get("https://api.bilibili.com/x/web-interface/view?bvid=" + bvid, UA_BILI,
                             "https://www.bilibili.com/", cookie);
    if (vr.code != 200 || vr.body.empty()) {
        err = "视频信息请求失败 HTTP=" + std::to_string(vr.code);
        return false;
    }
    std::string parsed = take(mediadl_bili_parse_view(vr.body.c_str()));
    WorkData work;
    if (!work_response(parsed, "bilibili", work, err))
        return false;
    if (work.author.share_url.empty() && !work.author.author_id.empty())
        work.author.share_url = "https://space.bilibili.com/" + work.author.author_id;
    work.info.author = work.author;
    mdl::log_info("视频: " + work.info.title + "（UP @" + work.author.nickname + "）");

    std::string author_dir = mdl::ensure_author_dir(opt.out_dir, work.author);
    if (!mdl::g_store.no_avatar && !work.author.avatar.empty()) {
        std::string info_dir = author_dir + "/作者信息";
        mdl::ensure_dir(info_dir);
        std::string e;
        download_file(work.author.avatar,
                      info_dir + "/avatar." + ext_from_url(work.author.avatar, "jpg"), "头像",
                      UA_BILI, "https://www.bilibili.com/", cookie, e);
    }
    std::string work_dir = mdl::ensure_work_dir(author_dir, work.info);
    mdl::save_work_json(author_dir, work.info);
    std::string base = mdl::format_filename("", work.author.nickname, work.info.title,
                                            work.info.work_id, work.info.create_time, "bilibili");
    if (!work.info.cover_url.empty()) {
        std::string e;
        download_file(work.info.cover_url,
                      work_dir + "/" + base + "_cover." + ext_from_url(work.info.cover_url, "jpg"),
                      base + " 封面", UA_BILI, "https://www.bilibili.com/", cookie, e);
    }

    std::vector<cli::PageData> pages = work.pages;
    if (pages.empty()) {
        cli::PageData p;
        p.cid = work.cid;
        p.part = "";
        pages.push_back(p);
    }
    bool all_ok = true;
    for (size_t pi = 0; pi < pages.size(); ++pi) {
        const auto& pg = pages[pi];
        if (pg.cid.empty()) {
            mdl::log_error("缺少 cid");
            all_ok = false;
            continue;
        }
        std::map<std::string, std::string> kv = {{"bvid", bvid}, {"cid", pg.cid}, {"fnval", "4048"},
                                                 {"fnver", "0"}, {"fourk", "1"},  {"qn", "127"}};
        bool used_wbi = false;
        std::string signed_q = bili_signed_query_str(kv, cookie, used_wbi);
        std::string query = used_wbi ? signed_q : bili_unsigned_query(kv);
        const char* endpoints[2] = {"https://api.bilibili.com/x/player/wbi/playurl?",
                                    "https://api.bilibili.com/x/player/playurl?"};
        HttpResult pr;
        for (int attempt = 0; attempt < 2; ++attempt) {
            std::string url =
                used_wbi ? endpoints[attempt] + query
                         : std::string("https://api.bilibili.com/x/player/playurl?") + query;
            pr = http_get(url, UA_BILI, "https://www.bilibili.com/", cookie);
            if (pr.code == 200 && !pr.body.empty())
                break;
        }
        if (pr.code != 200 || pr.body.empty()) {
            mdl::log_error("获取播放地址失败 HTTP=" + std::to_string(pr.code));
            all_ok = false;
            continue;
        }
        std::string play_json = take(mediadl_bili_parse_playurl(pr.body.c_str()));
        std::string perr;
        if (!parse_ok(play_json, perr)) {
            mdl::log_error("播放地址解析失败: " + perr);
            all_ok = false;
            continue;
        }
        std::string video_url = jstr(play_json, "video");
        std::string audio_url = jstr(play_json, "audio");
        std::string quality_name = jstr(play_json, "quality_name");
        if (video_url.empty()) {
            mdl::log_error("未解析到视频流");
            all_ok = false;
            continue;
        }
        std::string suffix = pages.size() > 1 ? "_P" + std::to_string(pi + 1) : "";
        std::string tmp_video = work_dir + "/" + base + suffix + ".video.m4s";
        std::string tmp_audio = work_dir + "/" + base + suffix + ".audio.m4s";
        std::string out_mp4 = work_dir + "/" + base + suffix + ".mp4";
        std::string e;
        bool ok_v = download_file(video_url, tmp_video, base + suffix + " 视频", UA_BILI,
                                  "https://www.bilibili.com/", cookie, e);
        bool ok_a = true;
        if (ok_v && !audio_url.empty()) {
            ok_a = download_file(audio_url, tmp_audio, base + suffix + " 音频", UA_BILI,
                                 "https://www.bilibili.com/", cookie, e);
        }
        if (!ok_v) {
            mdl::log_error("视频下载失败: " + e);
            all_ok = false;
            continue;
        }
        bool merged = false;
        if (ok_a) {
            merged = cli::ffmpeg_merge(tmp_video, audio_url.empty() ? "" : tmp_audio, out_mp4);
        }
        if (merged) {
            std::remove(tmp_video.c_str());
            if (!audio_url.empty())
                std::remove(tmp_audio.c_str());
        } else {
            std::rename(tmp_video.c_str(), out_mp4.c_str());
            if (!audio_url.empty())
                std::remove(tmp_audio.c_str());
            if (!ok_a)
                mdl::log_warn("音频下载失败，仅保留视频");
        }
        mdl::log_info("已保存: " + out_mp4 +
                      (quality_name.empty() ? "" : "（" + quality_name + "）"));
        if (pi + 1 < pages.size())
            cli::random_delay(500, 1000);
    }
    if (opt.comments && !work.aid.empty()) {
        HttpResult cr = http_get(
            "https://api.bilibili.com/x/v2/reply?oid=" + work.aid + "&type=1&pn=1&ps=20&sort=1",
            UA_BILI, "https://www.bilibili.com/", cookie);
        if (cr.code == 200 && !cr.body.empty()) {
            std::string cj = take(mediadl_bili_parse_comments(cr.body.c_str()));
            std::string cerr;
            if (parse_ok(cj, cerr)) {
                std::ofstream of(work_dir + "/comments.jsonl", std::ios::app);
                const int comment_count = cli::jlen(cj, "comments");
                for (int i = 0; i < comment_count; ++i) {
                    const std::string cp = "comments[" + std::to_string(i) + "]";
                    of << "{\"nickname\":" << mdl::json_quote(jstr(cj, cp + ".nickname"))
                       << ",\"text\":" << mdl::json_quote(jstr(cj, cp + ".text"))
                       << ",\"like\":" << jnum(cj, cp + ".like") << "}\n";
                }
            }
        }
    }
    return all_ok;
}

bool bili_download_space(const std::string& raw, const Options& opt, const std::string& cookie) {
    std::string mid = take(mediadl_bili_extract_mid(raw.c_str()));
    if (mid.empty()) {
        std::string url = take(mediadl_extract_url(raw.c_str()));
        if (!url.empty()) {
            std::string final_url = resolve_redirect(url, UA_BILI, cookie);
            mid = take(mediadl_bili_extract_mid(final_url.c_str()));
        }
    }
    if (mid.empty()) {
        mdl::log_error("无法提取 UP 主 mid: " + raw);
        return false;
    }
    int page = 1;
    int total_pages = 1;
    int total = 0;
    int failed = 0;
    do {
        std::map<std::string, std::string> kv = {
            {"mid", mid},         {"ps", "30"},        {"pn", std::to_string(page)},
            {"order", "pubdate"}, {"platform", "web"}, {"web_location", "1550101"},
        };
        bool used_wbi = false;
        std::string signed_q = bili_signed_query_str(kv, cookie, used_wbi);
        if (!used_wbi) {
            mdl::log_error("获取 WBI key 失败");
            return false;
        }
        HttpResult r = http_get("https://api.bilibili.com/x/space/wbi/arc/search?" + signed_q,
                                UA_BILI, "https://www.bilibili.com/", cookie);
        if (r.code != 200 || r.body.empty()) {
            mdl::log_warn("空间投稿请求失败 HTTP=" + std::to_string(r.code));
            break;
        }
        std::string parsed = take(mediadl_bili_parse_space(r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err)) {
            mdl::log_error("空间解析失败: " + err);
            break;
        }
        total_pages = static_cast<int>(jnum(parsed, "total_pages"));
        const int bvid_count = cli::jlen(parsed, "bvids");
        if (bvid_count <= 0)
            break;
        for (int bi = 0; bi < bvid_count; ++bi) {
            std::string bvid = jstr(parsed, "bvids[" + std::to_string(bi) + "]");
            if (bvid.empty())
                continue;
            std::string e;
            if (bili_download_video(bvid, opt, cookie, e)) {
                ++total;
            } else {
                ++failed;
                mdl::log_error("下载失败 " + bvid + ": " + e);
            }
            cli::random_delay(500, 1000);
        }
        ++page;
        if (page > 50)
            break;
    } while (page <= total_pages);
    mdl::log_info("UP 主作品完成: 成功 " + std::to_string(total) + "，失败 " +
                  std::to_string(failed));
    return total > 0;
}

std::string fav_id_from_input(const std::string& raw) {
    std::string url = take(mediadl_extract_url(raw.c_str()));
    std::string text = url.empty() ? raw : url;
    size_t p = text.find("media_id=");
    if (p != std::string::npos) {
        std::string id;
        for (size_t i = p + 9; i < text.size() && std::isdigit(static_cast<unsigned char>(text[i]));
             ++i)
            id.push_back(text[i]);
        if (!id.empty())
            return id;
    }
    std::string s = text;
    if (s.rfind("ml", 0) == 0)
        s = s.substr(2);
    bool digits = !s.empty();
    for (char c : s)
        if (!std::isdigit(static_cast<unsigned char>(c)))
            digits = false;
    return digits ? s : "";
}

bool bili_download_favlist(const std::string& raw, const Options& opt, const std::string& cookie) {
    std::string fid = fav_id_from_input(raw);
    if (fid.empty()) {
        mdl::log_error("无法提取收藏夹 ID: " + raw);
        return false;
    }
    int page = 1;
    bool has_more = true;
    int total = 0;
    while (has_more && page <= 50) {
        std::string url = "https://api.bilibili.com/x/v3/fav/resource/list?media_id=" + fid +
                          "&pn=" + std::to_string(page) + "&ps=20&platform=web";
        HttpResult r = http_get(url, UA_BILI, "https://www.bilibili.com/", cookie);
        if (r.code != 200 || r.body.empty()) {
            mdl::log_warn("收藏夹请求失败 HTTP=" + std::to_string(r.code));
            break;
        }
        std::string parsed = take(mediadl_bili_parse_favlist(r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err)) {
            mdl::log_error("收藏夹解析失败: " + err);
            break;
        }
        const int item_count = cli::jlen(parsed, "items");
        for (int ii = 0; ii < item_count; ++ii) {
            std::string bvid = jstr(parsed, "items[" + std::to_string(ii) + "].bvid");
            if (bvid.empty())
                continue;
            std::string e;
            if (bili_download_video(bvid, opt, cookie, e))
                ++total;
            else
                mdl::log_error("下载失败 " + bvid + ": " + e);
            cli::random_delay(500, 1000);
        }
        has_more = jnum(parsed, "has_more") != 0;
        ++page;
    }
    mdl::log_info("收藏夹完成，共 " + std::to_string(total) + " 个视频");
    return total > 0;
}

bool run_bilibili(const Options& opt, const std::string& cookie, const std::string& file) {
    auto lines = read_lines(file);
    if (lines.empty()) {
        mdl::log_warn("输入文件为空: " + file);
        return true;
    }
    int ok = 0;
    for (const auto& line : lines) {
        std::string mode = opt.mode;
        if (mode.empty()) {
            if (fav_id_from_input(line).empty() &&
                take(mediadl_bili_extract_bvid(line.c_str())).empty() &&
                line.find("space.bilibili.com") != std::string::npos)
                mode = "author";
            else
                mode = "view";
        }
        if (mode == "favlist") {
            if (bili_download_favlist(line, opt, cookie))
                ++ok;
        } else if (mode == "author") {
            if (bili_download_space(line, opt, cookie))
                ++ok;
        } else {
            std::string url = take(mediadl_extract_url(line.c_str()));
            std::string final_url = url.empty() ? line : resolve_redirect(url, UA_BILI, cookie);
            std::string bvid = take(mediadl_bili_extract_bvid(final_url.c_str()));
            if (bvid.empty())
                bvid = take(mediadl_bili_extract_bvid(line.c_str()));
            if (bvid.empty()) {
                std::string mid = take(mediadl_bili_extract_mid(final_url.c_str()));
                if (!mid.empty()) {
                    if (bili_download_space(line, opt, cookie))
                        ++ok;
                } else {
                    mdl::log_error("无法提取 BV 号: " + line);
                }
                continue;
            }
            std::string err;
            if (bili_download_video(bvid, opt, cookie, err))
                ++ok;
            else
                mdl::log_error("下载失败 " + bvid + ": " + err);
        }
    }
    mdl::log_info("B 站处理完成: " + std::to_string(ok) + "/" + std::to_string(lines.size()));
    return ok > 0 || lines.empty();
}

// ============================== 小红书 ==============================

bool xhs_download_note(const std::string& note_id, const Options& opt, const std::string& cookie) {
    HttpResult r = http_get("https://www.xiaohongshu.com/explore/" + note_id, UA_XHS,
                            "https://www.xiaohongshu.com/", cookie);
    if (r.code != 200 || r.body.empty()) {
        mdl::log_error("笔记请求失败 HTTP=" + std::to_string(r.code));
        return false;
    }
    std::string parsed = take(mediadl_xhs_parse_note(r.body.c_str(), note_id.c_str()));
    WorkData work;
    std::string err;
    if (!work_response(parsed, "xiaohongshu", work, err)) {
        mdl::log_error("笔记解析失败: " + err);
        return false;
    }
    mdl::log_info("笔记: " + work.info.title + "（@" + work.author.nickname + "）");
    return download_work_media(work, opt, cookie, UA_XHS, "https://www.xiaohongshu.com/",
                               "xiaohongshu");
}

bool xhs_download_user(const std::string& uid, const Options& opt, const std::string& cookie) {
    HttpResult r = http_get("https://www.xiaohongshu.com/user/profile/" + uid, UA_XHS,
                            "https://www.xiaohongshu.com/", cookie);
    if (r.code != 200 || r.body.empty()) {
        mdl::log_error("作者主页请求失败 HTTP=" + std::to_string(r.code));
        return false;
    }
    std::string parsed = take(mediadl_xhs_parse_user_page(r.body.c_str()));
    std::string err;
    if (!parse_ok(parsed, err)) {
        mdl::log_error("作者主页解析失败: " + err);
        return false;
    }
    mdl::log_info("作者: " + jstr(parsed, "nickname") + "（" + jstr(parsed, "user_id") + "）");
    const int notes_count = cli::jlen(parsed, "notes");
    if (notes_count <= 0) {
        mdl::log_warn("没有可下载的笔记");
        return false;
    }
    int total = 0;
    for (int ni = 0; ni < notes_count; ++ni) {
        std::string nid = jstr(parsed, "notes[" + std::to_string(ni) + "]");
        if (nid.empty())
            continue;
        if (xhs_download_note(nid, opt, cookie))
            ++total;
        cli::random_delay(500, 1000);
    }
    mdl::log_info("作者笔记完成: " + std::to_string(total));
    return total > 0;
}

bool run_xiaohongshu(const Options& opt, const std::string& cookie, const std::string& file) {
    auto lines = read_lines(file);
    if (lines.empty()) {
        mdl::log_warn("输入文件为空: " + file);
        return true;
    }
    int ok = 0;
    for (const auto& line : lines) {
        std::string url = take(mediadl_extract_url(line.c_str()));
        std::string final_url = url.empty() ? line : resolve_redirect(url, UA_XHS, cookie);
        std::string note_id = take(mediadl_xhs_extract_note_id(final_url.c_str()));
        if (note_id.empty())
            note_id = take(mediadl_xhs_extract_note_id(line.c_str()));
        if (!note_id.empty()) {
            if (xhs_download_note(note_id, opt, cookie))
                ++ok;
            cli::random_delay(600, 1200);
            continue;
        }
        std::string uid = take(mediadl_xhs_extract_user_id(final_url.c_str()));
        if (uid.empty())
            uid = take(mediadl_xhs_extract_user_id(line.c_str()));
        if (uid.empty()) {
            mdl::log_error("无法提取笔记 ID 或作者 ID: " + line);
            continue;
        }
        if (xhs_download_user(uid, opt, cookie))
            ++ok;
    }
    mdl::log_info("小红书处理完成: " + std::to_string(ok) + "/" + std::to_string(lines.size()));
    return ok > 0 || lines.empty();
}

// ============================== 微博 ==============================

std::string wb_extract_uid(const std::string& text) {
    size_t p = text.find("/u/");
    if (p != std::string::npos) {
        std::string id;
        for (size_t i = p + 3; i < text.size() && std::isdigit(static_cast<unsigned char>(text[i]));
             ++i)
            id.push_back(text[i]);
        if (!id.empty())
            return id;
    }
    if (!text.empty()) {
        bool digits = true;
        for (char c : text)
            if (!std::isdigit(static_cast<unsigned char>(c)))
                digits = false;
        if (digits)
            return text;
    }
    return "";
}

bool run_weibo(const Options& opt, const std::string& cookie, const std::string& file) {
    auto lines = read_lines(file);
    if (lines.empty()) {
        mdl::log_warn("输入文件为空: " + file);
        return true;
    }
    int ok = 0;
    for (const auto& raw : lines) {
        std::string line = raw;
        std::string url = take(mediadl_extract_url(line.c_str()));
        if (!url.empty())
            line = url;
        std::string uid = wb_extract_uid(line);
        if (uid.empty()) {
            std::string final_url =
                resolve_redirect("https://m.weibo.cn/n/" + url_encode(line), UA_WB, cookie);
            uid = wb_extract_uid(final_url);
        }
        if (uid.empty()) {
            mdl::log_error("无法解析微博 UID: " + raw);
            continue;
        }
        std::string nickname;
        {
            HttpResult nr =
                http_get("https://m.weibo.cn/api/container/getIndex?type=uid&value=" + uid, UA_WB,
                         "https://m.weibo.cn/", cookie);
            if (nr.code == 200 && !nr.body.empty())
                nickname = take(mediadl_wb_parse_user_name(nr.body.c_str()));
        }
        mdl::AuthorInfo author;
        author.author_id = uid;
        author.nickname = nickname.empty() ? ("微博_" + uid) : nickname;
        author.share_url = "https://weibo.com/u/" + uid;
        int page = 1;
        int total_media = 0;
        while (page <= 50) {
            std::string url2 =
                "https://m.weibo.cn/api/container/getIndex?count=25&page=" + std::to_string(page) +
                "&containerid=107603" + uid;
            HttpResult r = http_get(url2, UA_WB, "https://m.weibo.cn/", cookie);
            if (r.code == 418 || r.code == 432) {
                mdl::log_warn("触发反爬 HTTP=" + std::to_string(r.code) + "，请设置登录 Cookie");
                break;
            }
            if (r.code != 200 || r.body.empty())
                break;
            std::string parsed = take(mediadl_wb_parse_index(r.body.c_str()));
            std::string err;
            if (!parse_ok(parsed, err))
                break;
            const int item_count = cli::jlen(parsed, "items");
            if (item_count <= 0)
                break;
            std::map<std::string, WorkData> groups;
            for (int ii = 0; ii < item_count; ++ii) {
                const std::string ip = "items[" + std::to_string(ii) + "]";
                std::string url_media = jstr(parsed, ip + ".url");
                std::string mid = jstr(parsed, ip + ".mid");
                bool video = jstr(parsed, ip + ".video") == "1";
                int index = static_cast<int>(jnum(parsed, ip + ".index"));
                if (url_media.empty())
                    continue;
                WorkData& w = groups[mid];
                if (w.info.work_id.empty()) {
                    w.info.platform = "weibo";
                    w.info.work_id = mid;
                    w.info.title = "微博_" + mid;
                    w.info.share_url = "https://weibo.com/detail/" + mid;
                    w.info.media_type = "images";
                    w.author = author;
                    w.info.author = author;
                }
                MediaData md;
                md.url = url_media;
                md.type = video ? "video" : "image";
                md.ext = ext_from_url(url_media, video ? "mp4" : "jpg");
                w.medias.push_back(md);
                if (w.info.cover_url.empty())
                    w.info.cover_url = url_media;
                if (video)
                    w.info.media_type = "video";
                (void)index;
            }
            for (auto& kv : groups) {
                WorkData& w = kv.second;
                if (w.medias.empty())
                    continue;
                if (download_work_media(w, opt, cookie, UA_WB, "https://weibo.com/", "weibo"))
                    total_media += static_cast<int>(w.medias.size());
            }
            if (jnum(parsed, "has_more") == 0)
                break;
            ++page;
            cli::random_delay(800, 1500);
        }
        mdl::log_info("微博用户 " + author.nickname + " 完成，共 " + std::to_string(total_media) +
                      " 个媒体");
        if (total_media > 0)
            ++ok;
    }
    mdl::log_info("微博处理完成: " + std::to_string(ok) + "/" + std::to_string(lines.size()));
    return ok > 0 || lines.empty();
}

// ============================== 短剧 ==============================

bool hg_fetch_episode_url(const std::string& platform, const std::string& series_id,
                          const std::string& vid, const std::string& cookie, std::string& out) {
    if (platform == "reelshort" && vid.rfind("reelshort:", 0) == 0) {
        std::vector<std::string> parts;
        size_t s = 10;
        while (s <= vid.size()) {
            size_t c = vid.find(':', s);
            parts.push_back(vid.substr(s, c == std::string::npos ? std::string::npos : c - s));
            if (c == std::string::npos)
                break;
            s = c + 1;
        }
        if (parts.size() < 4)
            return false;
        std::string url = "https://www.reelshort.com/episodes/episode-" + parts[1] + "-" +
                          parts[3] + "-" + parts[0] + "-" + parts[2] + "?play_time=1";
        HttpResult r = http_get(url, UA_HG, "https://www.reelshort.com/", cookie);
        if (r.code != 200 || r.body.empty())
            return false;
        std::string parsed = take(mediadl_hg_parse_episode("reelshort", r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err))
            return false;
        out = jstr(parsed, "url");
        return !out.empty();
    }
    const std::string candidates[2] = {
        "https://hongguoduanju.com/player/" + series_id + "/" + vid,
        "https://hongguoduanju.com/player/_/" + vid,
    };
    for (const auto& url : candidates) {
        HttpResult r = http_get(url, UA_HG, "https://hongguoduanju.com/", cookie);
        if (r.code != 200 || r.body.empty())
            continue;
        std::string parsed = take(mediadl_hg_parse_episode("hongguo", r.body.c_str()));
        std::string err;
        if (!parse_ok(parsed, err))
            continue;
        out = jstr(parsed, "url");
        if (!out.empty())
            return true;
    }
    return false;
}

bool run_hongguo(const Options& opt, const std::string& cookie, const std::string& file) {
    auto lines = read_lines(file);
    if (lines.empty()) {
        mdl::log_warn("输入文件为空: " + file);
        return true;
    }
    int ok = 0;
    for (const auto& raw : lines) {
        std::string line = raw;
        std::string url = take(mediadl_extract_url(line.c_str()));
        if (!url.empty())
            line = url;
        std::string link_json = take(mediadl_hg_parse_link(line.c_str()));
        std::string err;
        if (!parse_ok(link_json, err)) {
            mdl::log_error("短剧链接解析失败: " + err);
            continue;
        }
        std::string platform = jstr(link_json, "platform");
        std::string series_id = jstr(link_json, "series_id");
        std::string book_id = jstr(link_json, "book_id");
        std::string slug = jstr(link_json, "slug");
        std::string page_url;
        std::string referer;
        if (platform == "reelshort") {
            referer = "https://www.reelshort.com/";
            page_url = referer + "movie/" + slug + "-" + book_id;
        } else if (platform == "dramabox") {
            referer = "https://www.dramabox.com/";
            page_url = referer + "drama/" + book_id;
        } else {
            platform = "hongguo";
            referer = "https://hongguoduanju.com/";
            page_url = referer + "player/" + series_id;
        }
        HttpResult r = http_get(page_url, UA_HG, referer, cookie);
        if (r.code != 200 || r.body.empty()) {
            mdl::log_error("短剧页面请求失败 HTTP=" + std::to_string(r.code));
            continue;
        }
        std::string series_json = take(mediadl_hg_parse_series(platform.c_str(), r.body.c_str(),
                                                               book_id.c_str(), slug.c_str()));
        if (!parse_ok(series_json, err)) {
            mdl::log_error("短剧解析失败: " + err);
            continue;
        }
        std::string title = jstr(series_json, "title");
        WorkData work;
        work.info.platform = "hongguo";
        work.info.work_id = !series_id.empty() ? series_id : book_id;
        work.info.title = title.empty() ? work.info.work_id : title;
        work.info.share_url = line;
        work.info.media_type = "video";
        work.author.nickname = "短剧";
        work.info.author = work.author;
        std::vector<std::pair<std::string, std::string>> ep_urls;
        const int ep_count = cli::jlen(series_json, "eps");
        for (int ei = 0; ei < ep_count; ++ei) {
            const std::string ep = "eps[" + std::to_string(ei) + "]";
            std::string vid = jstr(series_json, ep + ".vid");
            std::string ep_url = jstr(series_json, ep + ".url");
            if (ep_url.empty())
                hg_fetch_episode_url(platform, series_id, vid, cookie, ep_url);
            if (!ep_url.empty())
                ep_urls.push_back({jstr(series_json, ep + ".title"), ep_url});
        }
        if (ep_urls.empty()) {
            mdl::log_error("未获取到可播放剧集: " + title);
            continue;
        }
        for (const auto& ep : ep_urls) {
            MediaData md;
            md.url = ep.second;
            md.type = "video";
            md.ext = "mp4";
            work.medias.push_back(md);
        }
        if (download_work_media(work, opt, cookie, UA_HG, referer, "hongguo"))
            ++ok;
        cli::random_delay(500, 1000);
    }
    mdl::log_info("短剧处理完成: " + std::to_string(ok) + "/" + std::to_string(lines.size()));
    return ok > 0 || lines.empty();
}

// ============================== HLS ==============================

bool hls_download_one(const std::string& raw, const Options& opt, const std::string& cookie,
                      int index) {
    HttpResult probe = http_get(raw, UA_HLS, raw, cookie);
    if (probe.code != 200 || probe.body.empty()) {
        mdl::log_error("拉取失败 HTTP=" + std::to_string(probe.code) + ": " + raw);
        return false;
    }
    std::string name = "video_" + std::to_string(index + 1);
    {
        std::string u_path = raw;
        size_t q = u_path.find_first_of("?#");
        if (q != std::string::npos)
            u_path = u_path.substr(0, q);
        size_t slash = u_path.find_last_of('/');
        if (slash != std::string::npos && slash + 1 < u_path.size()) {
            std::string base = u_path.substr(slash + 1);
            size_t dot = base.find_last_of('.');
            if (dot != std::string::npos)
                base = base.substr(0, dot);
            if (!base.empty())
                name = mdl::sanitize_filename(base);
        }
    }
    if (probe.body.rfind("#EXTM3U", 0) != 0) {
        std::string dest = opt.out_dir + "/" + name + ".mp4";
        std::string err;
        if (!download_file(raw, dest, name, UA_HLS, raw, cookie, err)) {
            mdl::log_error("下载失败: " + err);
            return false;
        }
        mdl::log_info("已保存: " + dest);
        return true;
    }
    std::string playlist = probe.body;
    std::string base_url = raw;
    std::string err;
    std::string parsed = take(mediadl_hls_parse(playlist.c_str(), base_url.c_str()));
    if (!parse_ok(parsed, err)) {
        mdl::log_error("m3u8 解析失败: " + err);
        return false;
    }
    if (jnum(parsed, "master") == 1) {
        std::string best = jstr(parsed, "best_variant");
        if (best.empty()) {
            mdl::log_error("主播放列表未找到可用码率");
            return false;
        }
        HttpResult r2 = http_get(best, UA_HLS, raw, cookie);
        if (r2.code != 200 || r2.body.empty()) {
            mdl::log_error("拉取媒体播放列表失败");
            return false;
        }
        playlist = r2.body;
        base_url = best;
        parsed = take(mediadl_hls_parse(playlist.c_str(), base_url.c_str()));
        if (!parse_ok(parsed, err)) {
            mdl::log_error("m3u8 解析失败: " + err);
            return false;
        }
    }
    const int count = cli::jlen(parsed, "segments");
    if (count <= 0) {
        mdl::log_error("m3u8 中没有分片");
        return false;
    }
    mdl::log_info("分片数: " + std::to_string(count));
    std::string tmp = opt.out_dir + "/" + name + ".ts";
    std::string seg_path = opt.out_dir + "/" + name + ".part";
    FILE* out = std::fopen(tmp.c_str(), "wb");
    if (!out) {
        mdl::log_error("无法写入: " + tmp);
        return false;
    }
    bool all_ok = true;
    for (int i = 0; i < count; ++i) {
        const std::string sp = "segments[" + std::to_string(i) + "]";
        std::string seg_url = jstr(parsed, sp + ".url");
        std::string key_method = jstr(parsed, sp + ".key_method");
        std::string key_uri = jstr(parsed, sp + ".key_uri");
        std::string key_iv_hex = jstr(parsed, sp + ".key_iv");
        int64_t key_seq = jnum(parsed, sp + ".key_seq");
        HttpResult sr = http_get(seg_url, UA_HLS, raw, cookie);
        if (sr.code != 200 || sr.body.empty()) {
            mdl::log_error("分片下载失败 " + std::to_string(i + 1) + "/" + std::to_string(count));
            all_ok = false;
            break;
        }
        std::string data = sr.body;
        if (key_method == "AES-128" && !key_uri.empty()) {
            HttpResult kr = http_get(key_uri, UA_HLS, raw, cookie);
            if (kr.code != 200 || kr.body.size() < 16) {
                mdl::log_error("密钥拉取失败: " + key_uri);
                all_ok = false;
                break;
            }
            uint8_t iv[16] = {0};
            if (key_iv_hex.size() == 32) {
                for (int k = 0; k < 16; ++k) {
                    auto hexval = [](char c) -> int {
                        if (c >= '0' && c <= '9')
                            return c - '0';
                        if (c >= 'a' && c <= 'f')
                            return c - 'a' + 10;
                        if (c >= 'A' && c <= 'F')
                            return c - 'A' + 10;
                        return 0;
                    };
                    iv[k] = static_cast<uint8_t>((hexval(key_iv_hex[k * 2]) << 4) |
                                                 hexval(key_iv_hex[k * 2 + 1]));
                }
            } else {
                mediadl_hls_seq_iv(static_cast<uint64_t>(key_seq), iv);
            }
            std::vector<uint8_t> buf(data.begin(), data.end());
            int n = mediadl_hls_decrypt(buf.data(), static_cast<int>(buf.size()),
                                        reinterpret_cast<const uint8_t*>(kr.body.data()), iv);
            if (n < 0) {
                mdl::log_error("分片解密失败 " + std::to_string(i + 1));
                all_ok = false;
                break;
            }
            data.assign(reinterpret_cast<const char*>(buf.data()), static_cast<size_t>(n));
        }
        std::fwrite(data.data(), 1, data.size(), out);
        if ((i + 1) % 10 == 0 || i + 1 == count)
            mdl::log_info("分片进度: " + std::to_string(i + 1) + "/" + std::to_string(count));
    }
    std::fclose(out);
    (void)seg_path;
    if (!all_ok) {
        std::remove(tmp.c_str());
        return false;
    }
    std::string out_mp4 = opt.out_dir + "/" + name + ".mp4";
    if (cli::ffmpeg_remux(tmp, out_mp4)) {
        std::remove(tmp.c_str());
        mdl::log_info("已保存: " + out_mp4);
    } else {
        std::remove(out_mp4.c_str());
        std::rename(tmp.c_str(), out_mp4.c_str());
        mdl::log_warn("ffmpeg 不可用，保留原始流: " + out_mp4);
    }
    return true;
}

bool run_hls(const Options& opt, const std::string& cookie, const std::string& file) {
    auto lines = read_lines(file);
    if (lines.empty()) {
        mdl::log_warn("输入文件为空: " + file);
        return true;
    }
    int ok = 0;
    for (size_t i = 0; i < lines.size(); ++i) {
        std::string url = take(mediadl_extract_url(lines[i].c_str()));
        if (url.empty())
            url = lines[i];
        if (hls_download_one(url, opt, cookie, static_cast<int>(i)))
            ++ok;
    }
    mdl::log_info("HLS 处理完成: " + std::to_string(ok) + "/" + std::to_string(lines.size()));
    return ok > 0 || lines.empty();
}

// ============================== 交互模式 ==============================

bool parse_args(int argc, char** argv, Options& opt, bool& help, bool& version) {
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        auto need = [&](const char* name) -> std::string {
            if (i + 1 >= argc) {
                std::fprintf(stderr, "缺少参数: %s\n", name);
                return "";
            }
            return argv[++i];
        };
        if (a == "--help" || a == "-h") {
            help = true;
        } else if (a == "--version") {
            version = true;
        } else if (a == "--platform" || a == "-p") {
            opt.platform = need("--platform");
        } else if (a == "--mode" || a == "-m") {
            opt.mode = need("--mode");
        } else if (a == "--file" || a == "-f") {
            opt.file = need("--file");
        } else if (a == "--search") {
            opt.search_kw = need("--search");
        } else if (a == "--threads") {
            opt.threads = std::atoi(need("--threads").c_str());
            if (opt.threads < 1)
                opt.threads = 1;
        } else if (a == "--proxy") {
            cli::g_proxy = need("--proxy");
        } else if (a == "--duration") {
            opt.duration = std::atoi(need("--duration").c_str());
        } else if (a == "--comments") {
            opt.comments = true;
        } else if (a == "--flat") {
            mdl::g_store.flat = true;
        } else if (a == "--no-work-dir") {
            mdl::g_store.no_work_dir = true;
        } else if (a == "--no-avatar") {
            mdl::g_store.no_avatar = true;
        } else if (a == "--no-meta") {
            mdl::g_store.no_meta = true;
        } else {
            std::fprintf(stderr, "未知参数: %s\n", a.c_str());
            return false;
        }
    }
    return true;
}

void interactive(Options& opt) {
    mdl::banner("MediaDownloader 命令行工具", "统一入口（算法复用 native 核心）");
    const char* platforms[] = {"douyin", "bilibili", "xiaohongshu", "weibo", "hongguo", "hls"};
    std::vector<std::string> names = {"抖音", "B站", "小红书", "微博", "短剧", "HLS/直链"};
    int p = mdl::prompt_menu("选择平台", names, 1);
    opt.platform = platforms[p - 1];
    if (opt.platform == "douyin") {
        int m = mdl::prompt_menu("选择模式",
                                 {"作品链接", "作者全部作品", "直播间录制", "关键词搜索"}, 1);
        if (m == 2)
            opt.mode = "author";
        else if (m == 3)
            opt.mode = "live";
        else if (m == 4) {
            opt.mode = "search";
            opt.search_kw = mdl::prompt_str("搜索关键词");
        } else {
            opt.mode = "works";
        }
    } else if (opt.platform == "bilibili") {
        int m = mdl::prompt_menu("选择模式", {"视频链接", "UP 主空间", "收藏夹"}, 1);
        opt.mode = m == 2 ? "author" : (m == 3 ? "favlist" : "view");
    }
    opt.threads = mdl::prompt_int("并发线程数", 4);
    std::string proxy = mdl::prompt_str("HTTP/SOCKS 代理（留空不使用）");
    if (!proxy.empty())
        cli::g_proxy = proxy;
}

} // namespace

int main(int argc, char** argv) {
    Options opt;
    bool help = false;
    bool version = false;
    if (!parse_args(argc, argv, opt, help, version)) {
        usage(argv[0]);
        return 1;
    }
    if (help) {
        usage(argv[0]);
        return 0;
    }
    if (version) {
        std::printf("MediaDownloader CLI %s（核心: %s）\n", VERSION, mediadl_version());
        return 0;
    }
    if (opt.platform.empty())
        interactive(opt);
    if (opt.platform.empty()) {
        usage(argv[0]);
        return 1;
    }
    if (opt.platform == "douyin" && opt.mode.empty())
        opt.mode = opt.search_kw.empty() ? "works" : "search";
    if (opt.platform == "bilibili" && opt.mode.empty())
        opt.mode = "view";
    const std::string dir = platform_data_dir(opt.platform);
    opt.out_dir = dir + "/" + mdl::kOutputDirName;
    mdl::ensure_dir(opt.out_dir);
    if (opt.file.empty())
        opt.file = default_input_file(opt);
    std::string cookie = read_cookie(dir + "/cookie.txt", opt.platform);
    curl_global_init(CURL_GLOBAL_DEFAULT);
    bool ok = false;
    if (opt.platform == "douyin")
        ok = run_douyin(opt, cookie, opt.file);
    else if (opt.platform == "bilibili")
        ok = run_bilibili(opt, cookie, opt.file);
    else if (opt.platform == "xiaohongshu")
        ok = run_xiaohongshu(opt, cookie, opt.file);
    else if (opt.platform == "weibo")
        ok = run_weibo(opt, cookie, opt.file);
    else if (opt.platform == "hongguo")
        ok = run_hongguo(opt, cookie, opt.file);
    else if (opt.platform == "hls")
        ok = run_hls(opt, cookie, opt.file);
    else {
        std::fprintf(stderr, "不支持的平台: %s\n", opt.platform.c_str());
        curl_global_cleanup();
        return 1;
    }
    curl_global_cleanup();
    return ok ? 0 : 1;
}
