// common.h —— CLI 通用基础设施
//
// 包含：日志（见 log.h）、下载进度、parallel_for 并发、URL/路径/文件工具。

#pragma once

#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <mutex>
#include <set>
#include <string>
#include <thread>
#include <vector>

#include "log.h"

namespace mdl {

// 输出目录统一名称（data/<平台>/<输出目录>）
inline constexpr const char* kOutputDirName = "downloads";

// ============================== 文本 / 单位 ==============================
// 截断过长的 UTF-8 文本到最多 max_chars 个字符（不切断多字节）
inline std::string clip_label(const std::string& s, size_t max_chars) {
    size_t chars = 0, i = 0;
    while (i < s.size() && chars < max_chars) {
        unsigned char c = static_cast<unsigned char>(s[i]);
        size_t len = c < 0x80 ? 1 : (c >> 5) == 0x6 ? 2 : (c >> 4) == 0xE ? 3 : 4;
        i += len;
        ++chars;
    }
    if (i >= s.size())
        return s;
    return s.substr(0, i) + "…";
}

inline std::string fmt_mb(double mb) {
    char buf[32];
    if (mb >= 1024.0)
        std::snprintf(buf, sizeof(buf), "%.2fGB", mb / 1024.0);
    else
        std::snprintf(buf, sizeof(buf), "%.1fMB", mb);
    return buf;
}

// ============================== 进度 ==============================
// 注意：调用方（进度回调）已持有 g_log_mtx，本函数内部不再加锁。
//  - 单线程：单行 \r 动态刷新。
//  - 多线程：不画动态条（会互相覆盖/与日志交叠），只在整十百分比处打一行里程碑日志。
inline std::atomic<int> g_ui_threads{1};

inline std::string make_bar(int pct, int width) {
    if (pct < 0)
        pct = 0;
    if (pct > 100)
        pct = 100;
    int filled = pct * width / 100;
    std::string bar;
    bar.reserve(width * 3);
    for (int i = 0; i < width; ++i)
        bar += (i < filled) ? "━" : (i == filled ? "╸" : "─");
    return bar;
}

inline void render_progress(const char* label, int pct, double now_mb, double total_mb) {
    if (pct < 0)
        pct = 0;
    if (pct > 100)
        pct = 100;
    std::string name = clip_label(label ? label : "", 22);

    if (g_ui_threads.load() > 1) {
        // 多线程：只在整十百分比或完成时打一行（调用方已持锁，用 nolock 版）
        static thread_local int last_bucket = -1;
        int bucket = pct / 10;
        bool done = pct >= 100;
        if (bucket == last_bucket && !done)
            return;
        last_bucket = bucket;
        log_line_nolock("\033[90m", "↓ " + name + "  " + std::to_string(pct) + "%  " +
                                        fmt_mb(now_mb) + "/" + fmt_mb(total_mb));
        return;
    }

    // 单线程：单行动态刷新
    std::printf("\r\033[K    %s  %s  %.1fMB / %.1fMB", name.c_str(), make_bar(pct, 24).c_str(),
                now_mb, total_mb);
    std::fflush(stdout);
    if (pct >= 100)
        std::printf("\n");
}

// ============================== 并发 ==============================
template <typename Fn>
void parallel_for(size_t total, int threads, Fn fn) {
    size_t n = std::min<size_t>(threads < 1 ? 1 : static_cast<size_t>(threads), total);
    if (n <= 1) {
        g_ui_threads.store(1);
        for (size_t i = 0; i < total; ++i)
            fn(i);
        return;
    }
    g_ui_threads.store((int)n);
    std::atomic<size_t> next{0};
    auto worker = [&]() {
        for (size_t i; (i = next.fetch_add(1)) < total;)
            fn(i);
    };
    std::vector<std::thread> pool;
    pool.reserve(n);
    for (size_t k = 0; k < n; ++k)
        pool.emplace_back(worker);
    for (auto& t : pool)
        t.join();
    g_ui_threads.store(1);
}

// ============================== 文件 / 路径工具 ==============================
inline std::string exe_dir() {
    char buf[4096] = {0};
    ssize_t n = readlink("/proc/self/exe", buf, sizeof(buf) - 1);
    if (n <= 0)
        return ".";
    std::string p(buf);
    size_t slash = p.find_last_of('/');
    return slash == std::string::npos ? "." : p.substr(0, slash);
}


inline std::string sanitize_filename(std::string name) {
    static const char* illegal = "/\\:*?\"<>|\r\n\t";
    for (char& c : name)
        if (std::strchr(illegal, c))
            c = '_';
    size_t b = name.find_first_not_of(" .");
    size_t e = name.find_last_not_of(" .");
    if (b == std::string::npos)
        return "untitled";
    name = name.substr(b, e - b + 1);
    if (name.size() > 80)
        name = name.substr(0, 80);
    return name.empty() ? "untitled" : name;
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

// ============================== 文件名模板 ==============================
// 模板占位符：{author} {title} {work_id} {date} {platform}
inline std::string format_filename(const std::string& tmpl, const std::string& author,
                                   const std::string& title, const std::string& work_id,
                                   const std::string& date, const std::string& platform) {
    std::string t = tmpl.empty() ? "{author}_{title}" : tmpl;
    auto replace = [&t](const std::string& key, const std::string& val) {
        size_t p;
        while ((p = t.find(key)) != std::string::npos)
            t.replace(p, key.size(), val);
    };
    replace("{author}", sanitize_filename(author.empty() ? "unknown" : author));
    replace("{title}", sanitize_filename(title.empty() ? "untitled" : title));
    replace("{work_id}", sanitize_filename(work_id));
    replace("{date}", sanitize_filename(date.empty() ? "" : date));
    replace("{platform}", sanitize_filename(platform));
    // 清理模板引入的非法字符与多余空白
    std::string out;
    for (char c : t) {
        if (c == '/' || c == '\\' || c == ':' || c == '*' || c == '?' || c == '"' || c == '<' ||
            c == '>' || c == '|')
            c = '_';
        out.push_back(c);
    }
    // 去除首尾空白与点
    size_t b = out.find_first_not_of(" .");
    size_t e = out.find_last_not_of(" .");
    if (b == std::string::npos)
        return "untitled";
    out = out.substr(b, e - b + 1);
    if (out.size() > 120)
        out = out.substr(0, 120);
    return out.empty() ? "untitled" : out;
}

// 保证目录存在（逐级 mkdir）
inline void ensure_dir(const std::string& path) {
    if (path.empty())
        return;
    std::string cur;
    size_t i = 0;
    if (path[0] == '/') {
        cur = "/";
        i = 1;
    }
    while (i <= path.size()) {
        size_t slash = path.find('/', i);
        std::string part =
            path.substr(i, slash == std::string::npos ? std::string::npos : slash - i);
        if (!part.empty()) {
            if (!cur.empty() && cur.back() != '/')
                cur.push_back('/');
            cur += part;
            ::mkdir(cur.c_str(), 0755);
        }
        if (slash == std::string::npos)
            break;
        i = slash + 1;
    }
}

// ============================== 交互模式辅助 ==============================
// 无参数启动 → 进入交互模式逐项询问；带参数 → 按参数直接执行。
inline bool read_line(std::string& out) {
    out.clear();
    int c;
    bool got = false;
    while ((c = std::getchar()) != EOF && c != '\n') {
        out.push_back(static_cast<char>(c));
        got = true;
    }
    while (!out.empty() && (out.back() == '\r' || out.back() == ' ' || out.back() == '\t'))
        out.pop_back();
    size_t b = out.find_first_not_of(" \t\r");
    out = (b == std::string::npos) ? "" : out.substr(b);
    return c != EOF || got;
}

// 询问一行文本，空输入取默认值
inline std::string prompt_str(const std::string& label, const std::string& def = "") {
    std::printf("%s%s: ", label.c_str(), def.empty() ? "" : (" [" + def + "]").c_str());
    std::fflush(stdout);
    std::string s;
    read_line(s);
    return s.empty() ? def : s;
}

// 询问整数，空输入取默认值
inline int prompt_int(const std::string& label, int def) {
    std::string s = prompt_str(label, std::to_string(def));
    if (s.empty())
        return def;
    return std::atoi(s.c_str());
}

// 编号菜单，返回选中项序号（1-based）；0 表示无效
inline int prompt_menu(const std::string& title, const std::vector<std::string>& items,
                       int def = 1) {
    std::printf("\n\033[1m%s\033[0m\n", title.c_str());
    for (size_t i = 0; i < items.size(); ++i)
        std::printf("  %zu) %s\n", i + 1, items[i].c_str());
    std::printf("请选择 [%d]: ", def);
    std::fflush(stdout);
    std::string s;
    read_line(s);
    if (s.empty())
        return def;
    int v = std::atoi(s.c_str());
    return (v < 1 || v > static_cast<int>(items.size())) ? 0 : v;
}

// 交互模式标题横幅
inline void banner(const std::string& tool, const std::string& desc) {
    std::printf("\n\033[36m==================================================\033[0m\n");
    std::printf("\033[1m  %s\033[0m  -  %s\n", tool.c_str(), desc.c_str());
    std::printf("\033[36m==================================================\033[0m\n");
    std::printf("（回车 = 采用方括号内默认值）\n\n");
}

// ============================== JSON 输出 ==============================
// 最小 JSON 写工具，用于把作者/作品信息落成 JSON。
inline std::string json_escape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '"':
                out += "\\\"";
                break;
            case '\\':
                out += "\\\\";
                break;
            case '\n':
                out += "\\n";
                break;
            case '\r':
                out += "\\r";
                break;
            case '\t':
                out += "\\t";
                break;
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

inline std::string json_quote(const std::string& s) {
    return "\"" + json_escape(s) + "\"";
}

// ============================== 作者 / 作品信息（统一字段） ==============================
// 供各平台详情解析填充、日志展示、JSON 落盘。
struct AuthorInfo {
    std::string author_id;   // 平台内数字/主键 id（uid / mid / userId）
    std::string sec_user_id; // 抖音 sec_uid 等主页标识（可空）
    std::string nickname;
    std::string signature;
    std::string avatar;    // 头像直链
    std::string share_url; // 主页链接
    int64_t follower_count = 0;
    int64_t following_count = 0;
    int64_t total_favorited = 0;
    int64_t aweme_count = 0;
};

struct WorkStat {
    int64_t digg = 0;    // 点赞
    int64_t comment = 0; // 评论
    int64_t view = 0;    // 播放 / 浏览
    int64_t share = 0;   // 分享
};

struct WorkInfo {
    std::string platform;
    std::string work_id;
    std::string title;
    std::string cover_url;   // 封面
    std::string share_url;   // 作品分享链接
    std::string media_type;  // video / images / note
    std::string create_time; // 发布时间（epoch 秒字符串或平台原始）
    std::string location;    // 定位/地点（平台提供时）
    int64_t duration = 0;    // 秒
    WorkStat stat;
    AuthorInfo author;
};

// AuthorInfo → 单行摘要（写日志用）
inline std::string author_summary(const AuthorInfo& a) {
    std::string s = a.nickname.empty() ? "?" : a.nickname;
    if (!a.author_id.empty())
        s += " (id:" + a.author_id + ")";
    if (!a.avatar.empty())
        s += " 头像:" + (a.avatar.size() > 48 ? a.avatar.substr(0, 48) + "…" : a.avatar);
    if (!a.signature.empty())
        s += " 签名:" + clip_label(a.signature, 40);
    if (a.follower_count > 0)
        s += " 粉丝:" + std::to_string(a.follower_count);
    return s;
}

// AuthorInfo → JSON 对象文本（不含外层花括号外的引号）
inline std::string author_to_json(const AuthorInfo& a) {
    std::string o = "{";
    o += "\"author_id\":" + json_quote(a.author_id);
    o += ",\"sec_user_id\":" + json_quote(a.sec_user_id);
    o += ",\"nickname\":" + json_quote(a.nickname);
    o += ",\"signature\":" + json_quote(a.signature);
    o += ",\"avatar\":" + json_quote(a.avatar);
    o += ",\"share_url\":" + json_quote(a.share_url);
    o += ",\"follower_count\":" + std::to_string(a.follower_count);
    o += ",\"following_count\":" + std::to_string(a.following_count);
    o += ",\"total_favorited\":" + std::to_string(a.total_favorited);
    o += ",\"aweme_count\":" + std::to_string(a.aweme_count);
    o += "}";
    return o;
}

// WorkInfo → JSON 对象文本
inline std::string work_to_json(const WorkInfo& w) {
    std::string o = "{";
    o += "\"platform\":" + json_quote(w.platform);
    o += ",\"work_id\":" + json_quote(w.work_id);
    o += ",\"title\":" + json_quote(w.title);
    o += ",\"cover_url\":" + json_quote(w.cover_url);
    o += ",\"share_url\":" + json_quote(w.share_url);
    o += ",\"media_type\":" + json_quote(w.media_type);
    o += ",\"create_time\":" + json_quote(w.create_time);
    o += ",\"duration\":" + std::to_string(w.duration);
    o += ",\"stat\":{\"digg\":" + std::to_string(w.stat.digg) +
         ",\"comment\":" + std::to_string(w.stat.comment) +
         ",\"view\":" + std::to_string(w.stat.view) + ",\"share\":" + std::to_string(w.stat.share) +
         "}";
    o += ",\"author\":" + author_to_json(w.author);
    o += "}";
    return o;
}


// ============================== 存储选项（全局，参数可调） ==============================
// 默认：按作者建目录 + 作品目录 + 保存头像 + 保存元数据（全存）
//   --flat        平铺：媒体直接存下载输出目录，不建子目录
//   --no-work-dir 按作者目录但作品不分子目录
//   --no-avatar   不保存作者头像
//   --no-meta     不保存 author.json / info.json / 作品 json
struct StoreOptions {
    bool flat = false;
    bool no_work_dir = false;
    bool no_avatar = false;
    bool no_meta = false;
};
inline StoreOptions g_store;

// ============================== 作者目录组织 ==============================
// 输出结构：<out>/<作者名>/（媒体与作品 json）、<out>/<作者名>/作者信息/（author.json + avatar）
// 返回作者根目录，并写入 author.json
inline std::string ensure_author_dir(const std::string& out_dir, const AuthorInfo& a) {
    if (g_store.flat)
        return out_dir; // 平铺：直接用输出根目录
    std::string base =
        out_dir + "/" + sanitize_filename(a.nickname.empty() ? "unknown" : a.nickname);
    ensure_dir(base);
    if (!g_store.no_meta) {
        std::string info = base + "/作者信息";
        ensure_dir(info);
        std::ofstream of(info + "/author.json");
        of << author_to_json(a) << "\n";
    }
    return base;
}

// epoch 秒 → "YYYY-MM-DD HH:MM:SS"
inline std::string format_time(int64_t epoch) {
    if (epoch <= 0)
        return "";
    time_t t = static_cast<time_t>(epoch);
    struct tm tmv{};
    localtime_r(&t, &tmv);
    char buf[32];
    std::strftime(buf, sizeof(buf), "%Y-%m-%d %H:%M:%S", &tmv);
    return buf;
}

// create_time 字段：数字则格式化为日期，否则原样返回
inline std::string fmt_create(const std::string& create_time) {
    if (create_time.empty())
        return "";
    bool digits = true;
    for (char c : create_time)
        if (c < '0' || c > '9')
            digits = false;
    return digits ? format_time(std::atoll(create_time.c_str())) : create_time;
}

// UTF-8 安全截断（不加省略号，用于目录名）
inline std::string clip_utf8(const std::string& s, size_t max_chars) {
    size_t chars = 0, i = 0;
    while (i < s.size() && chars < max_chars) {
        unsigned char c = static_cast<unsigned char>(s[i]);
        size_t len = c < 0x80 ? 1 : (c >> 5) == 0x6 ? 2 : (c >> 4) == 0xE ? 3 : 4;
        i += len;
        ++chars;
    }
    return s.substr(0, i);
}

// 作品目录：<作者目录>/<标题前缀(≤30字)>_<work_id>/，写入 info.json（全量元数据）
inline std::string ensure_work_dir(const std::string& author_dir, const WorkInfo& w) {
    if (g_store.flat || g_store.no_work_dir)
        return author_dir; // 不建作品子目录
    std::string title = w.title.empty() ? w.work_id : w.title;
    std::string name = sanitize_filename(clip_utf8(title, 30));
    if (name.empty())
        name = "untitled";
    std::string dir = author_dir + "/" + name + "_" + sanitize_filename(w.work_id);
    ensure_dir(dir);
    if (!g_store.no_meta) {
        std::ofstream of(dir + "/info.json");
        of << "{";
        of << "\"platform\":" << json_quote(w.platform);
        of << ",\"work_id\":" << json_quote(w.work_id);
        of << ",\"title\":" << json_quote(w.title);
        of << ",\"media_type\":" << json_quote(w.media_type);
        of << ",\"create_time\":" << json_quote(w.create_time);
        of << ",\"create_date\":" << json_quote(fmt_create(w.create_time));
        of << ",\"location\":" << json_quote(w.location);
        of << ",\"duration\":" << std::to_string(w.duration);
        of << ",\"share_url\":" << json_quote(w.share_url);
        of << ",\"cover_url\":" << json_quote(w.cover_url);
        of << ",\"stat\":{\"digg\":" << std::to_string(w.stat.digg)
           << ",\"comment\":" << std::to_string(w.stat.comment)
           << ",\"view\":" << std::to_string(w.stat.view)
           << ",\"share\":" << std::to_string(w.stat.share) << "}";
        of << ",\"author\":" << author_to_json(w.author);
        of << "}\n";
    }
    return dir;
}

// 作品元数据落盘：<作者目录>/<标题_workid>.json
inline void save_work_json(const std::string& author_dir, const WorkInfo& w) {
    if (g_store.no_meta)
        return;
    std::string name =
        format_filename("", w.author.nickname, w.title, w.work_id, w.create_time, w.platform);
    std::ofstream of(author_dir + "/" + name + ".json");
    of << work_to_json(w) << "\n";
}

} // namespace mdl
