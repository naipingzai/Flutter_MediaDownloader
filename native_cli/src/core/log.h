// log.h —— 线程安全日志
//
// 提供三级日志（info/warn/error），每行带当前线程 [标签]（t_tag）。
// 所有输出经同一把锁逐行打印，行与行不会交错。
// 用法：
//   #include "log.h"
//   mdl::t_tag = "链接1";
//   mdl::log_info("...");
// 若调用方已持有 g_log_mtx（如进度回调），用 log_line_nolock 避免重复加锁。

#pragma once

#include <cstdio>
#include <mutex>
#include <string>

namespace mdl {

inline std::mutex g_log_mtx;
inline thread_local std::string t_tag; // 当前线程日志标签

// 调用方已持锁时使用：不做加锁，直接打印一行
inline void log_line_nolock(const char* color, const std::string& msg) {
    if (t_tag.empty())
        std::printf("%s%s\033[0m\n", color, msg.c_str());
    else
        std::printf("%s[%s] %s\033[0m\n", color, t_tag.c_str(), msg.c_str());
    std::fflush(stdout);
}

// 线程安全日志：内部加锁，逐行打印
inline void log_line(const char* color, const std::string& msg) {
    std::lock_guard<std::mutex> lk(g_log_mtx);
    log_line_nolock(color, msg);
}

inline void log_info(const std::string& m) {
    log_line("\033[36m", m);
}
inline void log_warn(const std::string& m) {
    log_line("\033[33m", m);
}
inline void log_error(const std::string& m) {
    log_line("\033[31m", m);
}

} // namespace mdl
