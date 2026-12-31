# native_cli —— MediaDownloader 统一命令行工具

C++17 命令行工具，把抖音 / B站 / 小红书 / 微博 / 短剧 / HLS 六个平台整合到一个可执行文件里。
所有平台算法（签名 / 解析 / 提取 / HLS 解密）直接调用 `native/` 核心库（`mediadl.h` C API），
CLI 只负责交互、参数解析、网络请求、下载与存储，不再维护平台算法代码。

> 与 `libmediadl.so` 的关系：CLI **不链接** Flutter App 使用的 `libmediadl.so` 动态库，
> 而是在 `build.sh` 里把 `native/src/api.cpp` 直接编译进 CLI 二进制
> （同源码、同 `mediadl.h` 接口），产物是完全静态的单文件，无需部署 .so。

## 目录结构

```
native_cli/
├── README.md
├── build.sh                  # 一键静态编译（x64 / arm64）
└── src/
    ├── main.cpp              # 交互 / 参数解析 / 各平台下载流程
    └── core/
        ├── common.h          # 日志进度 / 并发 / 文件名模板 / 存储组织
        ├── log.h             # 线程安全日志
        └── net.h             # curl / 下载 / ffmpeg / native API JSON 转换
```

## 编译

```bash
cd native_cli
./build.sh                 # 编译 x64 + arm64
./build.sh x64
./build.sh arm64           # arm64 静态单文件，可在 Android 运行
./build.sh --clean
```

产物位于 `bin/`：`media-downloader-cli-<arch>` 与 `ffmpeg-<arch>`。
首次编译会自动下载工具链（zig）与静态依赖（OpenSSL、c-ares、curl）及静态 ffmpeg。

## 使用

```bash
./bin/media-downloader-cli-x64 --platform douyin           # 默认读 data/douyin/works.txt
./bin/media-downloader-cli-x64 --platform bilibili
./bin/media-downloader-cli-x64 --platform xiaohongshu
./bin/media-downloader-cli-x64 --platform weibo
./bin/media-downloader-cli-x64 --platform hongguo
./bin/media-downloader-cli-x64 --platform hls
```

不带 `--platform` 启动进入交互模式，按菜单选择平台与模式。

### 常用参数

| 参数 | 说明 |
|---|---|
| `--platform, -p` | 平台：douyin / bilibili / xiaohongshu / weibo / hongguo / hls |
| `--mode, -m` | 模式：douyin（works/author/live/search）、bilibili（view/author/favlist），其余平台自动识别 |
| `--file, -f` | 输入文件，默认 `data/<平台>/` 下对应文件 |
| `--search` | 抖音关键词搜索 |
| `--threads` | 并发线程数（默认 4） |
| `--proxy` | HTTP/SOCKS 代理 |
| `--duration` | 直播录制时长（秒，0=手动停止） |
| `--comments` | 额外抓取作品评论（抖音 / B站） |
| `--flat` / `--no-work-dir` / `--no-avatar` / `--no-meta` | 存储选项 |
| `--help` / `--version` | 帮助 / 版本 |

### 数据目录

数据按内容平台完全隔离，输入与输出统一放在程序同级的 `data/<平台>/` 下，运行时自动创建：

```
data/
├── douyin/        # cookie.txt / works.txt / authors.txt / live.txt / downloads/
├── bilibili/      # cookie.txt / videos.txt / downloads/
├── xiaohongshu/   # cookie.txt / notes.txt / downloads/
├── weibo/         # cookie.txt / users.txt / downloads/
├── hongguo/       # cookie.txt / series.txt / downloads/
└── hls/           # cookie.txt / links.txt / downloads/
```

每个平台的 `cookie.txt`、输入文件、`downloads/` 只属于该平台，互不混用。
输入文件每行一条链接，`#` 开头为注释；cookie.txt 粘贴浏览器复制的 Cookie（整行）。
输出按作者 / 作品建目录，支持 `--flat`、`--no-work-dir`、`--no-avatar`、`--no-meta` 调整。

## 参考项目

各平台算法/接口知识参考下列开源项目（代码按本工程规范重写）：

| 平台 | 参考项目 |
|---|---|
| 抖音 | [Evil0ctal/Douyin_TikTok_Download_API](https://github.com/Evil0ctal/Douyin_TikTok_Download_API)（Apache-2.0） |
| B站 | [itsVicOC/bilibili-downloader](https://github.com/itsVicOC/bilibili-downloader) |
| 小红书 | [JoeanAmier/XHS-Downloader](https://github.com/JoeanAmier/XHS-Downloader) |
| 微博 | [nondanee/weiboPicDownloader](https://github.com/nondanee/weiboPicDownloader) |
| 短剧 | [jackotom/hongguo-drama](https://github.com/jackotom/hongguo-drama)（GPL-3.0） |
| HLS | 通用 HLS/直链下载，无专一参考项目 |

## 免责声明

仅供个人学习与研究使用。请勿用于商业用途或侵犯他人权益的行为。

## 许可证

GPL-3.0-or-later
