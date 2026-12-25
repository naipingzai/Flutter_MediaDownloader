# native/ —— 独立 C++ 核心库 mediadl（与 Flutter UI 完全隔离）
#
# 本库只提供"算法服务"（签名 / 摘要 / URL 与文件名处理 / JSON 工具），
# 不含任何网络传输与业务流程 —— 业务编排由 Flutter 侧 Dart core 层完成。
#
# 目录结构（平台代码解耦，均源自各 CLI 参考项目的独立移植）：
#   include/mediadl.h             唯一公开头文件（FFI 边界，mediadl_* 命名）
#   src/api.cpp                   C API 实现（把各平台实现包装为稳定纯 C 接口）
#   src/core/                     公共算法（JSON / URL / AES / crypto / abogus）
#   src/platforms/<platform>/     各平台独立目录（douyin/bilibili/xiaohongshu/weibo/hongguo/hls）
#   tests/selftest.cpp            桌面端自测
#
# 独立构建（本机自测）:
#   cmake -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build && ctest --test-dir build
#
# Android 构建:
#   由 android 工程的 Gradle externalNativeBuild 调用本文件，
#   自动使用 NDK 工具链（通过 ANDROID_NDK 环境自动注入）。

cmake_minimum_required(VERSION 3.16)
project(mediadl LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_POSITION_INDEPENDENT_CODE ON)

# 自测默认开启；被 flutter linux/android 工程以子目录引入时可设 MEDIADL_BUILD_TESTS=OFF
option(MEDIADL_BUILD_TESTS "构建 mediadl 自测" ON)

# ── 头文件目录：include/（公开 FFI 头） + src/（内部实现头） ──
include_directories(${CMAKE_CURRENT_SOURCE_DIR}/include)
include_directories(${CMAKE_CURRENT_SOURCE_DIR}/src)

# ── 核心源码（算法头文件均 header-only，这里只放转译单元） ──
add_library(mediadl SHARED
    src/api.cpp          # C API 实现（FFI 边界）
    src/abogus.cpp       # 签名扩展：sign_full_query
)

# ── 自测（桌面端） ──
if(MEDIADL_BUILD_TESTS)
    enable_testing()
    add_executable(mediadl_selftest tests/selftest.cpp)
    target_link_libraries(mediadl_selftest PRIVATE mediadl)
    add_test(NAME mediadl_selftest COMMAND mediadl_selftest)
endif()
