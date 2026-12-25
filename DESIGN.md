# MediaDownloader 设计文档

> 面向后续参与开发的开发者，说明应用架构、交互设计规则、数据格式与协作守则。
> 改动 UI 或交互前请先读「交互设计规则」与「协作守则」。

## 1. 项目定位

多平台媒体下载器：Flutter（Linux 桌面 / Android）+ C++ 核心库 `mediadl`。
支持平台：抖音 / B站 / 小红书 / 微博 / 短剧（红果、ReelShort、DramaBox）/ HLS 直链。

- 仓库：<https://github.com/naipingzai/Flutter_MediaDownloader>
- 作者：npznnz

## 2. 目录结构

```
lib/
├── main.dart                 # 入口：bootstrapCore → MaterialApp
├── core/                     # 功能层（无 UI 代码）
│   ├── models.dart           # Work / Author / Media / Comment / HistoryItem / Settings
│   ├── storage.dart          # 文件持久化：settings / cookies / history / items / favorites
│   ├── task_manager.dart     # 任务队列：解析任务 + 下载条目 + 暂停/继续/保活同步
│   ├── engines.dart          # DownloadEngine（直链多线程）/ HlsEngine / FfmpegUtil / unifyImageToPng
│   ├── http_client.dart      # 带 UA / referer / cookie 的 HTTP 封装
│   ├── platforms_douyin_bili.dart / platforms_other.dart   # 各平台解析与下载实现
│   ├── background_service.dart   # Android 前台服务 + 常驻通知（后台保活）
│   ├── app_platform.dart     # 跨平台打开文件管理器
│   └── native/               # mediadl C API 的 Dart FFI 绑定与后台 isolate
├── ui/
│   ├── theme.dart            # 浅色 M3 主题（固定浅色，不跟随系统深色）
│   ├── widgets.dart          # 通用组件（CardBox / AppBarAction / CompactIconButton / CharBadgeButton 等）
│   ├── video_controls.dart   # 视频统一控制条（进度条 + 快退/播放暂停/快进）
│   ├── media_models.dart     # MediaEntry（媒体库条目）+ 跨页通知器
│   ├── platforms.dart        # PlatformUI 平台元数据 + PlatformBadge
│   ├── bootstrap_error.dart  # 核心库加载失败页
│   ├── pages/                # 页面（main / func / downloads / history / media / media_feed / media_detail / settings / tasks）
│   └── popups/               # 弹层（anchored_popup / account_card / platform_select / toast）
android/                      # Android 壳（前台服务 / 通知 / 权限）
native/                       # C++ 核心库 mediadl（与 UI 完全隔离）
tool/                         # build_all.sh（一键编译）、extract_links.py（链接提取）
test/                         # 单元与组件测试
```

## 3. 架构与数据流

```
UI (ui/pages)
   │  TaskManager.instance（单例，changes 流广播刷新）
   ▼
TaskManager ── 解析任务 ──► 平台 run(http, hls, settings, ctx) ──emit(Work)──► 下载条目
   │                                              │
   ▼                                              ▼
Storage   items.json(未完成条目)   history.jsonl(完成记录)   settings.json   cookies.json
```

- 解析任务在后台 isolate 产出 `Work`，`ctx.emit` 自动转为下载条目并开始下载。
- 媒体库扫描在后台 isolate 执行（以文件为准），不阻塞 UI。
- 下载进行中启动 Android 前台服务 + 常驻通知 + WakeLock，防止系统暂停后台下载。

## 4. 交互设计规则

1. **页面框架**：底部 dock 导航（首页 / 下载进度 / 下载记录 / 媒体库），页面用
   IndexedStack 承载，跨宽窄布局状态保留（GlobalKey 重挂父级）。
2. **首页（功能页）**：平台模式切换、链接解析、动态卡片、提取作者链接（仅链接模式）；
   功能切换时清空输入框，提示文字随模式更新。
3. **下载进度**：条目按平台分组；条目卡行内按钮统一 CompactIconButton（32px）；
   「下载配置」由标题行图标触发弹层（同时任务数 / 文件线程 / HLS 分片并发，
   HLS 配置仅对流媒体平台显示）。
4. **下载记录**：显示全部平台记录；封面本地文件优先，网络封面失效不显示灰块；
   卡片点击跳转媒体库对应动态。
5. **媒体库**：按平台隔离展示；作者 / 作品两级列表，行内按钮统一紧凑规格；
   作品行支持 重新下载 / 收藏 / 删除；作者页左下角悬浮作者条（头像 + 头衔/ID），
   点击展开居中作者信息弹窗。
6. **动态模式（瀑布流）**：上下滑动翻页；视频按宽高比分流（竖屏铺满 / 横屏完整 +
   黑边边界）；图片模糊铺底 + 居中；图集无限循环滑动；点击视频区域切换控制条显隐，
   2 秒无操作自动隐藏；底部唯一区域 = 头像（跳媒体库作者页）+ 昵称/描述 +
   评论 / 收藏 / 删除 / 详（跳详情）圆钮。
7. **详情页**：固定顺序 描述 → 媒体 → 评论；三区域各带显隐眼睛按钮，按平台独立
   记忆；图片固定多列网格（2~8 列，行列间隙 6px），仅网格模式支持点击全屏；
   AppBar 提供 瀑布流（流）/ 删除 / 作品链接 / 打开目录。
8. **全屏图片查看**：无顶栏无角标，整屏为显示区域，图片严格居中，单击退出，
   双指缩放保留。
9. **弹层统一 AnchoredPopup**：锚定模式（跟随触发点、越界夹紧）与居中模式；
   系统返回优先关闭打开中的弹层，页面保持不变。
10. **设置**：外观（背景预设 / 背景图 / 侧栏模式）、存储（输出目录 / 数据目录 /
    扫描数据）、媒体库（网格列数 / 完整显示 / 动态顺序）、通用（默认平台 / 角标
    开关）、关于（应用描述 / 作者 / GitHub / 免责声明）。命名模板、目录结构、
    落盘开关、代理等配置已移除，行为固定。

## 5. 持久化格式

### settings.json

| 键 | 含义 |
|---|---|
| threads / task_concurrency / hls_segments_concurrency | 下载并发（配置弹窗） |
| platform_concurrency | 平台并发覆盖（键 = 平台 id） |
| output_dir | 输出目录（存储区唯一路径配置） |
| background | 背景色预设（0=默认 同主题表面色，1~8 见预设列表） |
| bg_image_path | 自定义背景图片路径（空 = 未启用） |
| show_pending_badge | dock 下载进度角标开关 |
| rail_text_mode | 底栏模式（保留字段） |
| default_platform | 启动时功能页默认平台 |
| platform_concurrency | 平台并发覆盖（同 platform_concurrency） |
| media_image_columns | 详情页图片网格列数（2~8） |
| media_image_fit_complete | 网格图片完整显示 |
| media_feed_order | 动态模式顺序（default / random） |
| detail_hidden_by_platform | 详情页区域显隐（键 = 平台 id，值 = 隐藏区域列表） |
| save_avatar / save_comments / save_meta | 固定 true（保留字段） |

### history.jsonl

每行一条完成记录：`platform, work_id, title, author, cover, desc, output_dir,
files[], finished_at, note`。

### items.json

未完成下载条目（启动恢复，全部恢复为暂停态）。

### cookies.json / favorites.json

`{平台 id: cookie 字符串}` 与收藏的作品目录列表。

## 6. 构建与运行

```bash
./tool/build_all.sh            # analyze + test → C++ 自测 → Linux + Android 一键编译
flutter run -d linux           # 桌面调试
flutter build apk --release --no-tree-shake-icons   # Android release
```

- release 构建必须带 `--no-tree-shake-icons`，否则图标字体被误删显示方块。
- Android 后台保活：下载进行中自动启动前台服务 + 常驻通知 +
  WakeLock/WifiLock；厂商 ROM 建议将应用设为电池优化白名单。

## 7. 调试环境变量

- `MDL_ROUTE=home|progress|history|media|settings`：初始页面
- `MDL_PLATFORM=douyin|bilibili|xiaohongshu|weibo|hongguo|hls`：初始平台

## 8. 协作守则

- 任何改动后运行 `flutter analyze`（0 issue）与 `flutter test`（全部通过）。
- 注释只写接口说明（是什么 / 参数 / 行为），不写修复记录、步骤描述或冗余描述。
- 不引入迁移 / 兼容 / 旧目录相关代码；数据只从当前数据根加载。
- 新增平台：`PlatformUI.all` 注册元数据，`core/` 增加平台类，`TaskManager`
  分派接入。
- 提取链接：`python3 tool/extract_links.py [数据根]`，输出到 `mdl_links/`。
EOF

### 2026-12-25 第四十九批（2 项）

| # | 反馈 | 方案与位置 |
|---|---|---|
| 1 | 媒体库首页（作者列表）的「流」按钮丢失 | 根因：按钮被 `if (g != null)` 门控，只在作者作品页显示；去掉门控，作者列表/作品两页均显示（media_page.dart） |
| 2 | 防 UI 套娃：瀑布流⇄详情互相跳转限一层 | `MediaFeedPage` 增加 `allowDetail`、`PostDetailPage` 增加 `allowFeed`：从瀑布流进入的详情页隐藏「流」按钮；从详情页进入的瀑布流隐藏「详」按钮。链路最长为 媒体库 → 瀑布流 → 详情，不会再往下嵌套 |
| 3 | 添加下载前检测本地是否已有该动态的文件，已有则不重复下载 | `_addItem`（emit 与手动添加的统一入口）增加已下载检测：作品目录存在且媒体文件数 ≥ 预期 → 条目直接标记完成（含文件列表/字节数），补写下载记录（按输出目录去重），不再发起网络下载；下载中的断点续传逻辑保持不变（task_manager.dart） |

### 2026-12-25 第五十批（3 项）

| # | 反馈 | 方案与位置 |
|---|---|---|
| 1 | 详情页描述区域缺少隐藏按钮 | 补齐：desc 区域头（动态描述 + 眼睛按钮）与其他两区一致，显隐按平台记忆（media_detail.dart `_sectionHeader`） |
| 2 | 评论区"评论"两字重复（区域头 + 正文各一个） | `_commentsSection` 正文去掉内部标题，只保留评论行；标题由区域头统一渲染（media_detail.dart） |
| 3 | 媒体库作者条样式调整 | 背景改为主题表面色（与页面背景一致）、胶囊圆角与底栏一致（22px/44px 高 + outlineVariant 描边）、内容只保留头像与昵称（移除 ID 行），点击仍弹居中作者信息弹窗；测试改用 Key 定位（media_page.dart `author_bar`） |

### 2026-12-25 第五十一批（1 项）

| # | 反馈 | 方案与位置 |
|---|---|---|
| 1 | 粘贴 500+ 链接批量解析，一段时间后报"响应不是有效 json"，后续全部失败 | 根因：多链接批量解析无请求间隔，连续高频调用详情接口触发抖音风控（返回验证码/拦截页，非 JSON）。修复为 **app 自适应限速，无需用户分批**：条间 1.5~3s 随机延时；`fetchDetail` 识别风控（HTTP 403/418/432、非 JSON 响应）→ **指数退避（3s→6s→12s）自动重试同一条**（最多 3 次，等待期间响应取消）；重试耗尽跳过该条并把基础延时翻倍（上限 60s）后继续后续链接，成功后延时逐步回落；非风控错误（链接无效）记录后跳过（platforms_douyin_bili.dart） |

### 2026-12-25 第五十二批（1 项）

| # | 反馈 | 方案与位置 |
|---|---|---|
| 1 | 灰色页面、加载中不结束、数据不显示（手机端，粘贴 500 链接解析后出现） | 根因：扫描/加载数据链路对异常数据无保护——单条记录构造异常会让整次扫描失败并卡在加载中，发布版渲染为整页灰色。加固：`_scan` 全程异常保护（出错保留已有分组、写日志、退出加载态）；`_doScan` 单条数据构造异常跳过；`loadHistory` 文件读取异常兜底；`_localCover` 目录不可读兜底（此前已加）。数据放对位置 + 扫描后即正常显示（media_page.dart / storage.dart） |

### 2026-12-25 第五十三批（1 项）

| # | 反馈 | 方案与位置 |
|---|---|---|
| 1 | 动态模式顶栏顺序/随机按钮改单字圆框（随/顺） | 顶栏顺序切换 IconButton（shuffle/format_list_numbered 图标）改为 `CharBadgeButton`（半透明圆框 + 单字：随=随机 / 顺=默认），与返回按钮同规格悬浮于顶栏（media_feed.dart） |
