# MediaDownloader

多平台媒体下载器：Flutter 界面（Android / Linux / Windows / iOS）+ Dart 业务编排 + C++17 算法核心 `mediadl`。

支持平台：抖音、B站、小红书、微博、短剧（红果 / ReelShort / DramaBox）、HLS 直链。

## 功能概览

- **链接解析**：单链接 / 批量链接解析，作者主页批量解析（自适应限速 + 风控退避），关键词搜索（抖音），直播间录制（抖音），实况图附带视频片段下载（抖音 / 小红书）。
- **下载队列**：任务/条目进度、暂停/继续/失败重试/删除、定位当前下载、按平台独立并发配置、链接过期自动重新解析重试。
- **下载记录 / 媒体库**：按平台隔离的下载记录与媒体库（作者 → 作品 → 详情三层）；支持单列/多列（2~5 列）、排序、收藏、删除、重新下载、提取作品链接。
- **媒体详情与全屏查看**：三张液态玻璃信息卡（信息 / 媒体 / 评论）；视频自动加载首帧、底部统一控制条；图片网格；全屏图片查看器（模糊背景、底部预览条、缩放）。
- **瀑布流**：全屏上下滑动浏览、视频控制条、底部统一玻璃条（头像 / 作者描述 / 收藏 / 删除 / 详情）。
- **导出与保活**：详情页可将原始媒体文件导出到系统目录（Android / iOS 系统目录选择器，桌面目录选择框）；全平台支持前台保活（阻止自动息屏）与息屏显示（首页右上角按钮进入纯黑屏，点击恢复亮屏）；Android 额外支持设置页开启后台保活，iOS 无后台保活机制、仅前台下载。
- **界面**：统一液态玻璃（Liquid Glass）设计，支持背景色预设 / 背景图、深色背景主题适配与可选玻璃取色（默认黑白，开启后跟随玻璃后方内容取色），详见 [`UI_DESIGN.md`](UI_DESIGN.md)；架构与工程细节见 [`DESIGN.md`](DESIGN.md)。

## 工程组成

- `lib/ui/`：Flutter 页面、弹层与公共组件（只依赖 core 单例与模型，不写网络/算法/FFI，不做同步文件 IO）
- `lib/core/`：业务编排（平台适配器、下载队列、异步持久化与 isolate 解析/扫描、HTTP、后台通道、媒体库、导出）
- `native/`：C++17 算法核心 `mediadl`（签名 / 解析 / 工具，无网络、无 UI、无文件 IO，通过 FFI 调用）
- `native_cli/`：独立命令行工具（直接编译 `native/src/api.cpp`，不链接 `libmediadl.so`）
- `android/` `ios/` `linux/` `windows/`：各平台工程与原生宿主代码

算法及接口更新时修改 `native/` 并补充 `native/tests/selftest.cpp` 用例。

## 文档

| 文档 | 内容 |
|---|---|
| [`DESIGN.md`](DESIGN.md) | 分层架构、目录结构、页面职责、数据流、持久化路径、原生通道、开发规范、构建 CI |
| [`UI_DESIGN.md`](UI_DESIGN.md) | 统一 UI 设计规范：液态玻璃与非玻璃语义接口、目录结构、令牌、组件、页面应用清单与验收 |
| [`native_cli/README.md`](native_cli/README.md) | 命令行工具用法、参数与数据目录 |

## 构建与运行

环境：Flutter 3.47.8 / Dart 3.13.7；Linux 桌面需 CMake 与 GTK 开发依赖；Android 需 NDK 29；C++ 核心可独立构建。

```bash
# 获取 Dart 依赖
flutter pub get

# 本地一键编译（Linux / Android，产物输出 dist/）
./build.sh              # linux + android
./build.sh linux
./build.sh android

# 桌面 debug
flutter run -d linux

# 桌面 release（必须带 --no-tree-shake-icons，否则图标字体被删显示方块）
flutter build linux --release --no-tree-shake-icons
./build/linux/x64/release/bundle/media_downloader

# Dart 检查（必须 0 issue）
flutter analyze

# C++ 核心自测（独立于 Flutter）
cd native && cmake -B build -DCMAKE_BUILD_TYPE=Release \
  && cmake --build build && ctest --test-dir build

# 命令行工具（首次编译会下载静态工具链与依赖）
cd native_cli && ./build.sh x64
```

Windows / iOS 构建由 `.github/workflows/release.yml` 完成（push master 触发）。

## 数据目录

各平台数据完全隔离，数据根位于系统规范的应用目录（Android/iOS 应用私有目录、Linux `~/.local/share/mediadownloader`、Windows `%LOCALAPPDATA%\MediaDownloader`、macOS `~/Library/Application Support/MediaDownloader`）：

```
<数据根>/
├── settings.json
├── background                 # 应用背景图
├── logs/app.log
├── downloads/<平台名>/<作者>/<动态>/  # 下载输出：info.json / 封面 / comments.jsonl
│   └── media/                 # 实际媒体文件（图片 / 视频 / 音频）
└── platforms/<平台id>/         # cookie.txt / history.jsonl / items.json / favorites.json
```

## 参考项目

| 平台 | 参考项目 | 说明 |
|---|---|---|
| 抖音 | [Evil0ctal/Douyin_TikTok_Download_API](https://github.com/Evil0ctal/Douyin_TikTok_Download_API)（Apache-2.0） | 签名算法 a_bogus / web_sign；实况图附带视频片段解析 |
| B站 | [itsVicOC/bilibili-downloader](https://github.com/itsVicOC/bilibili-downloader) | DASH 音视频分离 + ffmpeg 合并 |
| 小红书 | [JoeanAmier/XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader) | 图文 / 视频笔记下载；实况图附带视频片段解析 |
| 微博 | [nondanee/weiboPicDownloader](https://github.com/nondanee/weiboPicDownloader) | m.weibo.cn getIndex 原图接口 |
| 短剧 | [jackotom/hongguo-drama](https://github.com/jackotom/hongguo-drama)（GPL-3.0） | 红果短剧解析 |
| HLS | —— | 通用 m3u8 / 直链下载，无专一参考项目 |

> 上游项目更新（接口变更、新签名算法）时：同步更新 `native/` 对应实现并验证。

## 免责声明

仅供个人学习与研究使用，请勿用于商业用途或侵犯他人权益的行为。
