# MediaDownloader

多平台媒体下载器：Flutter（Linux 桌面 / Android 壳）+ C++17 核心库 `mediadl`。
支持平台：抖音 / B站 / 小红书 / 微博 / 短剧（红果、ReelShort、DramaBox）/ HLS 直链。

## 仓库关系

- 本仓库（Flutter_MediaDownloader）：Flutter UI + Dart 业务编排 + C++ 算法库
- CLI 仓库：[npznnz/MediaDownloader-CLI](https://github.com/npznnz/MediaDownloader-CLI)（C++17 命令行工具集，GPL-3.0-or-later）

`native/src/platforms/<平台>/` 的算法（签名 / 解析 / 接口知识）移植自 CLI 各子工具，
CLI 又改编自下列 Python 参考项目。

### ⚠️ 同步迭代约定（重要）

平台算法（签名、接口解析）在 **CLI 仓库与本仓库两处同源**。**任何一侧更新了算法 / 接口知识
（如 a_bogus 签名变更、接口字段变化），必须同步更新另一侧**：

- 本仓库改动 `native/src/platforms/**` 或 Dart 平台编排中的接口调用 → 同步改 CLI 对应子工具
- CLI 子工具更新算法 → 同步改本仓库 `native/src/platforms/<平台>/` 并补 `tests/selftest.cpp` 用例

## 参考项目（Python，CLI 改编来源）

| 平台 | 参考项目 | 说明 |
|---|---|---|
| 抖音 | [Evil0ctal/Douyin_TikTok_Download_API](https://github.com/Evil0ctal/Douyin_TikTok_Download_API)（Apache-2.0） | 签名算法 a_bogus / web_sign |
| B站 | [itsVicOC/bilibili-downloader](https://github.com/itsVicOC/bilibili-downloader) | DASH 音视频分离 + ffmpeg 合并 |
| 小红书 | [JoeanAmier/XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader) | 图文/视频笔记下载 |
| 微博 | [nondanee/weiboPicDownloader](https://github.com/nondanee/weiboPicDownloader) | m.weibo.cn getIndex 原图接口 |
| 短剧 | [jackotom/hongguo-drama](https://github.com/jackotom/hongguo-drama)（GPL-3.0） | 红果短剧解析 |
| HLS | —— | 通用 m3u8/直链下载，无专一参考项目 |

> 上游项目更新（接口变更、新签名算法）时：先改 CLI 并验证，再移植到本仓库 native 层。

## 构建与运行

```bash
# 一键编译所有平台：analyze+test → C++ 核心自测 → Linux bundle → Android APK
./tool/build_all.sh
# 常用变体：--skip-tests 跳过检查 / --skip-native 跳过 C++ 自测 /
#          --skip-linux / --skip-android 单平台 / --debug / --dist 归档到 dist/
./tool/build_all.sh --skip-tests

# 桌面（debug 开发）
flutter run -d linux

# 桌面 release（必须带 --no-tree-shake-icons，否则图标字体被误删显示乱码方块）
flutter build linux --release --no-tree-shake-icons
./build/linux/x64/release/bundle/media_downloader

# C++ 核心自测（mediadl，独立于 Flutter）
cd native && cmake -B build -DCMAKE_BUILD_TYPE=Release && cmake --build build && ctest --test-dir build

# Dart 侧检查
flutter analyze && flutter test
```

## 免责声明

仅供个人学习与研究使用，请勿用于商业用途或侵犯他人权益的行为。
