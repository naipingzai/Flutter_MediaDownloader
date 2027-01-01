# MediaDownloader 工程设计

多平台媒体下载器：Flutter 界面 + Dart 业务编排 + C++ 算法核心（mediadl）。
支持平台：抖音 / B站 / 小红书 / 微博 / 短剧（红果、ReelShort、DramaBox）/ HLS 直链。
运行平台：Android / Linux / Windows / iOS（未签名 ipa）。

仓库：<https://github.com/naipingzai/Flutter_MediaDownloader>
作者：npznnz

## 文档导航

| 文档 | 内容 |
|---|---|
| `README.md` | 功能概览、工程组成、构建命令、数据目录、参考项目 |
| `DESIGN.md` | 分层架构、目录结构、页面职责、数据流、持久化、原生通道、开发规范 |
| `UI_DESIGN.md` | 液态玻璃与非玻璃语义接口、令牌、组件、页面清单、交互与验收 |
| `native_cli/README.md` | 命令行工具用法、参数与数据目录 |

## 分层架构

| 层 | 目录 / 技术 | 职责 | 约束 |
|---|---|---|---|
| UI | `lib/ui`（Flutter） | 页面、弹层、组件 | 只依赖 core 暴露的单例与模型；不做同步文件 IO、网络、算法 |
| 业务编排 | `lib/core`（Dart） | 解析流程、下载队列、持久化、HTTP、后台服务、媒体库、导出 | 异步接口与变更通知；耗时操作走 isolate |
| 算法核心 | `native/`（C++17） | 签名、响应解析、容器解析、工具 | 无状态纯计算，无网络、无 UI、无文件 IO |

- UI 与核心的边界是 `lib/core/native/mediadl.dart` 的 FFI 绑定（`native/include/mediadl.h` 为唯一公开头）。
- 所有网络请求在 Dart 侧完成；核心线程安全。

## 目录结构

```
lib/
├── main.dart               # 入口：bootstrapCore → MaterialApp
├── core/
│   ├── models.dart         # Work / Author / Media / Comment / HistoryItem / Settings
│   ├── storage.dart        # 持久化（全局设置/背景/日志 + 按平台隔离的 cookie/items/history/favorites）
│   ├── task_manager.dart   # 任务队列：解析任务 + 下载条目 + 生命周期 + 历史记录
│   ├── engines.dart        # HlsEngine / FfmpegUtil / unifyImageToPng
│   ├── http_client.dart    # HTTP 封装（UA / referer / cookie / 重试 / 风控识别）
│   ├── platform_common.dart      # 平台公共模型与下载流程（TaskContext / TaskOutcome / 目录与 info.json / downloadWork）
│   ├── platform_contract.dart    # 平台适配接口（ParseRequest / DownloadRequest / PlatformRuntime / PlatformAdapter）
│   ├── platform_service.dart     # 平台注册表与统一入口（持有共享 HTTP、构造 HlsEngine 与运行时依赖）
│   ├── media_library.dart        # 媒体库扫描（isolate 文件扫描 + info.json/评论合并 + 按作者分组）
│   ├── platforms/                # 各平台独立实现（解析 + 下载 + 适配器）
│   │   ├── douyin.dart / bilibili.dart / xiaohongshu.dart
│   │   └── weibo.dart / hongguo.dart / hls.dart
│   ├── background_service.dart   # 原生通道封装：后台保活（仅 Android）+ 打开文件夹
│   ├── foreground_keep_alive.dart # 前台保活：全平台阻止自动息屏 + 息屏显示
│   ├── media_export.dart         # 媒体导出：桌面目录选择复制；Android/iOS 走原生 exportFiles 通道
│   ├── video_meta.dart           # mp4 容器解析（tkhd 视频宽高，播放前定比例）
│   └── native/
│       ├── mediadl.dart          # FFI 绑定（按平台选择符号来源）
│       └── mediadl_isolate.dart  # 后台 isolate 调用 native 解析
├── ui/                     # UI 层（详细结构见 UI_DESIGN.md）
│   ├── glass/              # 液态玻璃：glass.dart 接口 + glass_components.dart 组件 + video_controls.dart
│   ├── no_glass/           # 非玻璃语义：no_glass.dart 接口 + no_glass_components.dart 组件
│   ├── media/              # media_models.dart 跨页事件 / media_sort.dart 中文排序
│   ├── popups/             # AnchoredPopup / 账号卡 / 平台选择 / Toast
│   ├── pages/              # 五个主页 + 详情页 / 瀑布流
│   ├── background.dart     # AppBackground / MediaBackdrop
│   ├── blackout.dart       # 息屏显示全屏黑屏覆盖层（点击恢复亮屏）
│   ├── theme.dart          # 主题
│   ├── page_nav.dart       # Dest / glassPageRoute / pageTopNotifier
│   ├── platforms.dart      # PlatformUI 元数据
│   ├── ui_utils.dart       # DockSpace / PageInset / formatBytes
│   └── bootstrap_error.dart# 启动错误页
native/
├── include/mediadl.h       # 唯一公开头（FFI 边界，mediadl_* 命名）
├── src/api.cpp             # C API 实现（header-only 算法的包装层）
├── src/core/               # json / jsonw / crypto / aes / abogus / urlutil（header-only）
├── src/platforms/          # douyin / bilibili / xiaohongshu / weibo / hongguo / hls
└── mediadl.podspec         # iOS CocoaPods 接入（动态框架）
native_cli/                     # C++17 统一命令行工具（复用 native 核心 C API，
                                #   直接编译 api.cpp，不链接 libmediadl.so）
├── src/main.cpp                # 交互 / 参数解析 / 各平台下载流程
├── src/core/                   # CLI 公共基础设施（common.h / log.h / net.h）
├── build.sh                    # 一键静态编译（x64 / arm64）
└── README.md                   # 含数据目录布局：data/<平台>/ 完全隔离
.github/workflows/release.yml   # CI：四平台构建 → Release
build.sh                        # 本地一键编译（linux / android / all）
```

## UI 框架

UI 层（`lib/ui/`）的结构与机制；数据来源与业务规则见相关章节。
液态玻璃与非玻璃语义接口、令牌、组件、参数公式与各页面使用位置见 `UI_DESIGN.md`。

### 页面结构（main_page）

- `MainPage` = `AppBackground`（背景图/背景色统一数据源）+ 内容 IndexedStack + 底部悬浮 dock。
- `Dest` 枚举五个页面：首页（解析）/ 下载进度 / 下载记录 / 媒体库 / 设置，
  IndexedStack 承载（切页不丢状态），页面按首次访问懒创建并缓存，激活状态通过 `currentDest` 通知，切页不重建整棵页面树，也不包裹透明度/位移动画。
- 页面路由统一使用 `glassPageRoute`（纯水平滑动，240/200ms，无透明叠加）；
  详情页与瀑布流的播放器创建延迟到路由动画完成后，避免进场动画被初始化阻塞。
- 内容统一通过 `DockSpace` 感知 dock 高度（列表底部避让）；主页面不使用顶部 `SafeArea` 裁切，页面铺满状态栏区域，`PageInset` 向页面提供状态栏高度，列表顶部内边距为 `kToolbarHeight + 状态栏高度`，滚动内容可穿过透明 AppBar 与状态栏区域。
- 首页 / 下载进度 / 下载记录 / 媒体库 / 设置页统一 `extendBodyBehindAppBar: true`，列表顶部内边距预留 `kToolbarHeight`，滚动内容从透明顶栏下方穿过，不再被固定顶栏区域遮挡。
- 底部 dock：悬浮液态玻璃胶囊（首页 / 下载进度 / 下载记录 / 媒体库四个入口），下载进度项可显示待下载数量角标；
  已在当前页时再次点击回到页面顶部。
- 首次进入的初始页面/平台可用环境变量覆盖：`MDL_ROUTE` / `MDL_PLATFORM`。

### 页面职责（lib/ui/pages/）

| 页面 | 职责 |
|---|---|
| func_page | 链接解析：平台切换（点击左上标题平台胶囊打开锚定弹层）、模式切换、批量解析（自适应限速+风控退避）、解析结果卡片、批量下载全部（非首模式压缩到解析按钮右侧）；右上角含前台保活（息屏显示）按钮 |
| downloads_page | 下载进度：无左上文字标题；条目卡（开始/暂停/删除/重试）、顶部全部开始/暂停/删除/失败重试/定位当前下载与下载配置弹层；失败条目完整展示错误信息；不显示网速；非当前页时暂停进度刷新 |
| history_page | 下载记录（当前平台）：无左上文字标题；完成记录卡，封面本地优先，点击跳转媒体库对应动态；按历史变更戳防抖异步刷新 |
| media_page | 媒体库三层（当前平台）：作者列表 → 作者作品列表 → 作品详情（层间切换用横向 PageView 同步滑动：进入整体左移、退出整体右移；详情路由使用玻璃页过渡）；单列/多列切换（多列仅显示作者头像 / 动态封面，列数 2~5 在设置调整）；名称/时间排序；各级删除；重新下载与提取作品链接；首次激活页面时才扫描，列表懒加载与排序/筛选缓存 |
| media_feed | 瀑布流（全屏沉浸）：黑色高斯模糊背景（与前景共享解码缓存）、上下跟手翻页（相邻页预构建与数据预热）、图片区无限循环 PageView 横滑、视频下边缘统一液态玻璃控制条（进度条+按钮+全屏）、底部统一玻璃条（头像 + 作者/描述 + 收藏/删除/详情）、顶部玻璃返回 + 动态页码 + 当前动态媒体文件计数 1/N |
| media_detail | 作品详情：信息卡（作者/标题/描述/链接）、媒体卡（视频/图片/音频，圆角与玻璃控制条）、评论卡（均液态玻璃），不显示媒体数量；顶部支持将原始媒体导出到系统目录（Android/iOS 原生目录选择器，桌面目录选择框）；各区域显隐按平台记忆；全屏图片查看器与瀑布流统一使用无限循环 PageView 横滑 + 固定高斯模糊背景 + 玻璃返回/页码 |
| settings_page | 设置分组列表（外观 / 媒体库 / 通用 / 保活 / 存储 / 关于）：玻璃胶囊分组标题 + 玻璃卡片 + 轻玻璃设置行 + GlassSwitch；外观含统一「背景」（预设色块 + 自定义图片）、玻璃取色开关与液态玻璃强度滑块（0~100，默认 20）；存储仅展示输出目录路径 |
| tasks_page | 下载进度条目卡与下载配置面板组件（懒加载列表、300ms 进度节流、TaskListController 定位当前下载） |

### 跨页机制（media/media_models.dart）

| 机制 | 作用 |
|---|---|
| `mediaRescanRequest` | 请求媒体库重扫 |
| `mediaAuthorJumpRequest` | 媒体库跳转指定作者 |
| `mediaExitAuthorRequest` | 退出作者作品视图 |
| `mediaJumpRequest` | 跳转指定动态 |
| `FeedReturnSnapshot` | 瀑布流返回快照（保留列表与页序） |
| `allowDetail` / `allowFeed` | 瀑布流⇄详情互跳最多一层，防止套娃 |

### 弹层系统（popups/）

| 组件 | 说明 |
|---|---|
| `AnchoredPopup` | 锚定触发按钮（越界自动夹紧）或居中；系统返回键优先关闭弹层 |
| `PlatformSelectPanel` | 平台切换锚定弹层 |
| `AccountPopupCard` | 账号与 Cookie 编辑卡片 |
| `showToast` | 底部浮现、2400ms 自动消失 |
| `showGlassDialog` | 统一弹窗路由：透明遮罩、不整页变暗、面板自身 `GlassSurface` 模糊 |
| `showConfirmDialog` / `showInfoDialog` | 统一确认 / 提示弹窗 |

- 浮层统一使用 `Material(transparency)` + `GlassSurface` 面板，并由外层吸收点击防止空白区域穿透关闭。

### 统一视频显示框（详情页 / 瀑布流）

| 项 | 规则 |
|---|---|
| 比例来源 | 仅取视频真实解码数据：`VideoParams` 的 `dw/dh` 并应用 `rotate`（其次 `aspect`、`w/h`） |
| 比例来源 | 优先由 `VideoMeta.aspectOf` 解析 mp4/mov 容器宽高，播放器 `videoParams` 到达后补全；不回退 16:9 / 屏幕比例 |
| 加载阶段 | 视频容器宽高解析在后台 isolate 执行（`VideoMeta.aspectOf` → `Isolate.run`），完成前显示居中 `GlassLoadingBox` 转圈框，不创建视频框 |
| 渲染阶段 | 锁定比例后渲染视频框，比例不再变化；详情页从视频文件截取封面帧（`player.screenshot`），逐帧检测是否全黑，全黑则跳转候选时间点重新截取；封面与视频同比例且在视频开始播放前显示，开始播放后隐藏，不使用动态封面垫底 |
| 控制条 | `glass/video_controls.dart` 默认常显，点击画面切换显隐 |

### 统一背景与主题（background.dart / theme.dart）

| 项 | 说明 |
|---|---|
| `AppBackgroundStore` | 应用背景唯一数据源：共享解码后的背景图/背景色与明暗判断，启动时初始化一次，所有路由复用 |
| `AppBackground` | 背景渲染层：有图时只渲染背景图，无图时渲染背景色；背景图与背景色共用同一层，不再先闪背景色 |
| 背景刷新 | 背景图读写走 `Storage` / `TaskManager` 异步接口；`AppBackgroundStore` 监听 `backgroundChanges` 重载并通知全部页面 |
| `MediaBackdrop.bgColor` | 读取当前背景色预设 |
| 背景明暗 | 有背景图时按 64px 缩略图平均亮度判定，无图时按背景色预设亮度判定（阈值 0.45） |
| `AppTheme.build(dark:)` | 浅色主题 / 深色主题切换：surface、卡片、文字、描边、错误色随背景明暗切换，不跟随系统深色 |
| `NoGlass.darkBackdrop` | 全屏媒体背景（黑色底 + 当前媒体图的高斯模糊暗化），用于瀑布流与图片查看器 |
| 玻璃取色 | `Settings.glassColorPick` 控制中性玻璃底色模式，默认黑白；开启后使用背景图固定取色（缩略图主色，无图时用背景色预设）作为玻璃 tint 渲染，不做其他滤镜调整 |
| 玻璃强度 | `Settings.glassEffect` 控制磨砂模糊与边缘描边强度（0~100，默认 20，`blurSigma = glassEffect/100*12`，`borderAlpha` 随强度从 0.13 增至最高 0.26）；透明度与填充保持固定（`kGlassTransparency = 80`），强度越高不会变白或不透明；拖动时设置页与底栏实时同步，松手保存 |

### 详情页区域系统

- 四个区域：动态描述 / 媒体 / 评论 / 链接（作者链接 + 作品链接，纯展示），
  每个区域头带显隐按钮，显隐状态按平台独立记忆
  （Settings.detailHiddenByPlatform，持久化于 settings.json）。
- 描述仅显示真实动态描述；无描述则整个区域不渲染。

### 通用组件（glass/glass_components.dart、no_glass/no_glass_components.dart）

| 组件 | 用途 |
|---|---|
| CardBox | 统一玻璃卡片容器（panel 圆角 / 统一透明度 / 内边距） |
| GlassSurface / GlassTap | 液态玻璃底层（`BackdropFilter.grouped` 模糊 + 纯色/背景固定取色填充 + 描边）与按压缩放回弹交互 |
| CompactIconButton | 液态玻璃圆形图标按钮（默认 36×36 点击区，默认灰，禁用淡灰） |
| GlassButton / GlassChip | 液态玻璃按钮与胶囊标签（图标 + 文字 / 选中态） |
| GlassToolbar / GlassBackButton | 顶部操作区统一玻璃工具栏（右侧操作区 / 左侧单按钮返回，同高同圆角） |
| GlassTitle | 顶部标题玻璃胶囊（各页标题文字统一包裹） |
| GlassDialogFrame / showGlassDialog | 液态玻璃弹窗容器与统一弹窗路由（面板自身模糊，透明遮罩） |
| GlassSwitch | 液态玻璃开关（无涟漪，滑块动画） |
| GlassPreviewStrip | 全屏图片底部正方形缩略图预览条 |
| SettingTile / SettingRow | 设置页轻玻璃内容框与设置行 |
| NoGlass | 非玻璃语义接口：surface / decoration / placeholder / badge / countBadge / colorSwatch / mediaTile / tapArea / bottomScrim / darkBackdrop / circle |
| StatusChip / CountBadge / PlatformBadge | 非玻璃语义徽标 |
| AppScrollbar | 统一滚动条（no_glass_components.dart） |
| VideoSeekControls | 视频统一控制条（进度条 + 快退/播放暂停/快进） |
| DockSpace / PageInset | 底部 dock 避让与顶部状态栏高度 InheritedWidget（ui_utils.dart） |
| showConfirmDialog / showInfoDialog | 统一样式确认 / 提示弹窗 |

### 主题（theme.dart）

- Material 3，品牌色 `brandPink`；主题亮度由背景明暗决定（有背景图时取图片平均亮度，无图时取背景色预设亮度；< 0.45 使用深色主题），不跟随系统深色。
- 浅色 / 深色主题分别定义 surface、卡片、文字、描边与错误色；深色背景同时切换前景文字色。
- 圆角令牌：`kRadiusButton` 12（非玻璃控件）/ `kRadiusCard` 14 / `kRadiusMedia` 8 / `kRadiusBadge` 6。
- 玻璃组件统一通过 `GlassSurface(shape: GlassShape.panel/pill/thumb/inner)` 配置圆角与透明度，不在页面传自定义圆角或强度。
- 背景支持预设色与自定义图片，二者统一为同一个「背景」配置：选择色块清除图片，选择图片覆盖底色；`background.dart` 提供共享背景存储与渲染。

### 图标体系

- 操作按钮以 Material 图标为主，关键操作使用 `GlassButton` 图文按钮，模式/分集使用 `GlassChip`；
  按钮、图标与底部 dock 统一液态玻璃外观（模糊 + 中性填充或取色 + 描边，无渐变/高光），点击采用无涟漪的缩放回弹反馈。
- 图标按钮点击区域 36、玻璃圆约 28（78%）、图标 20；顶部操作区统一收进
  `GlassToolbar`（内边距 3、圆角 21），内部按钮不再各自带玻璃底。
- 收藏激活态用实心爱心区分；播放类图标在深色画面上使用白色。
- 液态玻璃与非玻璃语义接口、令牌、参数公式、组件、弹层/详情页/瀑布流/图片查看器与交互规范详见 `UI_DESIGN.md`（实现：`ui/glass/`、`ui/no_glass/`）。

### 响应性与线程边界

- UI 与功能代码解耦：`lib/ui` 只依赖 `TaskManager` 单例与 core 模型，不直接调用
  `Storage` / `PlatformService` / `BackgroundService` / `MediaLibrary` / `MediaExporter` / `VideoMeta`；
  解析、提取、账号、Cookie、历史、媒体库扫描、导出、删除、清空、重新下载、后台保活、背景图读写等
  全部经 `TaskManager` 异步接口转发。页面 / 弹层 / 构建回调中不做同步文件 IO、目录扫描、
  JSON 大文件解析或重计算。
- 等待反馈：已有页面内联等待状态的操作（解析、提取作者链接、导出媒体）只使用页面内按钮/状态区内联提示，
  不再叠加全屏等待弹窗；没有内联状态的阻塞操作（识别直播间、保存 Cookie、删除、清空记录、
  重新下载、保存 / 清除背景图、后台保活）使用 `runWithGlassLoading` 在根 Overlay 居中弹出
  `GlassLoadingBox`（液态玻璃面板 + 转圈 + 文案）；页面内联等待（下载记录 / 媒体库首次加载、
  视频比例解析、账号数据解析）同样使用 `GlassLoadingBox`。
- 文件 IO 在 core 内异步执行：历史记录解析、本地封面目录扫描、媒体库扫描通过 `Isolate.run`
  或异步 `File` API 完成；页面只消费结果与展示数据。
- 前台页面不响应无关的功能广播：
  - 下载进度广播只驱动当前可见的下载进度 / 任务列表（300ms 节流，非 active 页面不重建）；
  - 主页面不再因待下载数量变化整页重建：待下载角标通过 `ValueNotifier` 只更新 dock；
  - 下载进度页仅在失败数 / 待下载数 / 活跃数变化时重建头部，进度刷新由任务列表单独节流重建；
  - 下载记录页仅在 `TaskManager.historyStamp` 变化时防抖异步刷新；
  - 媒体库页首次激活时才启动扫描，后续仅在 `completedStamp` 变化时防抖重扫；
  - 背景图 / 背景色变化经 `TaskManager.backgroundChanges` 统一由 `AppBackgroundStore` 重载并通知。
- 任务与 UI 解耦：
  - 输出路径计算（`workDirFor` / `namedDir` / `outputDirFor`）为纯路径计算，不在 UI 线程做同步建目录；实际目录在下载任务内异步创建；
  - `TaskManager` 条目状态持久化 120ms 防抖合并，JSON 编码在后台 isolate 执行，写盘串行异步；
  - 平台解析中的重型原生解析 / 评论 / 空间列表 / 短剧链接解析统一走 `mediadlParse` 后台 isolate；媒体库扫描、历史读取、本地封面扫描同样在 isolate 执行；
  - `GlassSurface` 使用 `BackdropFilter.grouped`，滚动列表外层包 `BackdropGroup` 让同屏多个玻璃共享一次背景模糊；嵌套玻璃自动跳过内层模糊，避免列表里每张卡片各做一次 saveLayer；滚动页面使用懒创建 + 缓存页面实例，隐藏页通过 TickerMode 停掉动画且不重建。液态玻璃（模糊 + 填充/取色 + 描边）是项目核心效果，不得为性能降级或移除。
  - 预渲染机制：主页首帧后空闲逐页预构建其余标签页；`NoGlass.darkBackdrop` 将低清图高斯模糊一次性预渲染为 PNG 缓存并预热 `ImageCache`，滑动/切页时直接绘制；进入详情页/瀑布流/全屏查看器前预热当前与相邻媒体图及模糊背景缓存。
  - 动画快照：`glassPageRoute` 路由切入/退出与媒体库作者↔作品层切换在动画期间使用 `SnapshotWidget` 快照平移/滑动（动画结束恢复实时页面），避免玻璃 `BackdropFilter` 随页面位移每帧重算；媒体库进入作者作品与进入详情前预加载封面/缩略图，耗时超过 `showDelay` 阈值时显示加载框。
- 列表统一懒加载（`ListView.builder` / `GridView.builder`），媒体库排序与筛选结果按状态失效缓存；
  切换页面只做轻量状态切换，不触发同步磁盘访问或全量重建。
- 内存缓存：`TaskManager` 按平台缓存媒体库扫描结果（随 `completedStamp` 与删除/重下失效）、
  历史记录与本地封面（随 `historyStamp` 失效）、收藏集合（随收藏变更失效）与在途请求去重；
  图片解码走 Flutter `ImageCache`（提高容量并统一 `cacheWidth`），视频宽高与封面帧缓存于
  `VideoMeta`（aspect/封面按路径复用，封面 LRU 上限 48 条），避免滑动/重进页面重复读盘。

## 核心数据流

```
解析页输入链接
   ▼
TaskManager / 功能页 → PlatformService → 平台适配器（批量链接自适应限速 + 风控指数退避）
   │  ctx.emit(Work) → 下载条目（同作品去重 → 已下载检测 → 入队）
   ▼
平台 adapter 下载（直链 / HlsEngine）→ 统一转 PNG → ffmpeg 合并（音视频）
   ▼
Storage：platforms/<平台>/history.jsonl（完成记录）/ items.json（未完成恢复）
   ▼
Core MediaLibrary（独立 isolate 扫描，以文件为准）→ MediaEntry → 三层视图
```

- 解析在后台 isolate 执行；媒体库扫描在独立 isolate 执行（不阻塞 UI）。
- 批量下载全部走 `TaskManager.addItemsManually`：内存入队后单次持久化与通知，
  持久化改写串行异步落盘；同作品旧数据清理（历史匹配/旧目录检查）在下载开始前异步完成，
  UI 线程不执行批量磁盘扫描/写文件；进度事件 UI 侧 300ms 节流。
- 重复链接 / 同作品再次下载：移除旧条目并清空旧输出目录与下载记录后重新下载；本地缺少下载记录时从 info.json / 目录名恢复作品信息用于重新下载。
- 抖音 / 小红书实况图：抖音 `images[].video`、小红书 `imageList[].stream`（或 `video.media.stream`）
  随图下载对应 mp4 动态片段；图片与对应视频使用同一基名（如 `base_1.png` + `base_1.mp4`）。
- 动态目录物理分离：`downloads/<平台>/<作者>/<动态>/` 存放 `info.json`、封面、`comments.jsonl` 等下载信息，
  实际媒体文件统一存放在该目录下的 `media/` 子目录；媒体库扫描只从 `media/` 读取媒体文件，
  封面/信息/评论从动态目录根部读取，不解析其他文件。
- 图文动态（含实况图）在详情页按多列图片网格展示，不把随图视频单独作为视频播放器；点击图片进入全屏查看器，
  存在配对实况视频时播放该视频；图片与实况视频按同一基名配对。
- 导出媒体只导出 `media/` 目录下的媒体文件（`MediaEntry.mediaFiles`），不导出封面、`info.json` 与评论；
  实况图图片与视频保持同名导出。
- 下载进行中自动启动 Android 前台服务（常驻通知 + WakeLock/WifiLock）；
  iOS 暂无后台保活机制，退后台 / 锁屏会被系统挂起，回前台恢复。
  原生能力由 `media_downloader/background` MethodChannel 承载
  （Android：MainActivity；iOS：AppDelegate）。

## 前台保活与息屏显示（全平台）

- 机制：应用保持前台活跃并阻止系统自动息屏；各平台使用官方能力：
  - Android：`WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON`（无需额外权限）；
  - iOS：`UIApplication.shared.isIdleTimerDisabled = true`；
  - Windows：`SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED)`；
  - Linux：D-Bus `org.freedesktop.ScreenSaver.Inhibit`（回退 GNOME `SessionManager.Inhibit`）。
- 原生通道：`media_downloader/foreground_keep_alive`（`setKeepScreenOn` / `setBlackout` / `query`），
  Dart 封装在 `core/foreground_keep_alive.dart`，由 `TaskManager` 统一对外提供状态与操作。
- 入口：
  - 首页右上角 `GlassToolbar` 内「前台保活（息屏显示）」按钮（`Icons.bedtime_outlined`，开启时主色高亮）；
  - 设置页「保活 → 前台保活」开关与状态信息；开关状态持久化到 `settings.json`（`foreground_keep_alive`）。
- 息屏显示：点击首页按钮开启前台保活并进入黑屏状态 — 根级 `BlackoutOverlay` 铺满纯黑覆盖层，
  Android/iOS 调用系统 UI 沉浸模式（隐藏状态栏 / 导航栏），iOS 额外通过
  `AppFlutterViewController.prefersHomeIndicatorAutoHidden` 隐藏底部小横条；
  黑屏期间应用与下载服务继续运行，点击屏幕任意位置退出黑屏恢复亮屏，前台保活保持开启。
- 黑屏期间 Android 返回键不切换页面 / 不退出；首页右上角按钮再次点击可重新进入黑屏。

## 后台保活（设置页开关，仅 Android）

- 入口在设置页「保活 → 后台保活」，默认关闭；不在首次启动时申请任何权限。
- 打开开关 → 原生申请：通知权限（Android 13+ 运行时弹窗）→ 电池优化白名单
  （`ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` 弹窗，失败退回系统列表页）
  → 全部通过后启动前台服务（Android 14+ 使用 `specialUse` 类型规避 15+ dataSync
  6 小时上限，Android 10~13 使用 `dataSync`），配合 PARTIAL WakeLock + WifiLock，
  锁屏 / 后台不断网。
- 申请失败 → 弹窗提示缺失项（通知权限 / 电池优化白名单），开关自动回退为关。
- 开关状态与原生实际状态双向同步：设置页打开 / 从后台恢复时查询
  `checkKeepAlive`，权限被系统回收则自动关掉开关并提示。
- 应用启动时若开关为开：`resumeKeepAlive` 静默拉起（不弹窗）；
  权限已失效则回退开关。下载任务结束后，保活开启时前台服务保留
  （通知文案切「后台保活中」），关闭则随之停止。
- iOS：无后台保活机制，不添加后台保活实现；设置页「后台保活」仅显示状态「当前平台不支持后台保活（iOS 无后台保活机制）」，不显示开关；下载仅前台进行，退后台 / 锁屏会被系统挂起，回前台恢复。

## 原生核心各平台接入

| 平台 | 构建方式 | FFI 符号来源 |
|---|---|---|
| Android | Gradle externalNativeBuild（NDK 29） | DynamicLibrary.open('libmediadl.so') |
| Linux | CMake（bundle/lib/libmediadl.so） | 同上 |
| Windows | CMake 子目录构建，mediadl.dll 安装到 exe 同目录 | DynamicLibrary.open('mediadl.dll') |
| iOS | CocoaPods 动态框架（mediadl.framework） | DynamicLibrary.open('.../Frameworks/mediadl.framework/mediadl') |

Linux 桌面 runner 关闭 Impeller（`fl_dart_project_set_enable_impeller(FALSE)`）走 Skia 渲染，
规避 Impeller 在部分 GL 驱动下的字形图集校验报错（`Frame bounds are not present in the atlas`）。

## 持久化

数据根（各平台规范的应用私有目录）/ MediaDownloader：
- Android：应用私有目录 `filesDir/MediaDownloader`（getApplicationSupportDirectory）
- iOS：沙盒 `Library/Application Support/MediaDownloader`（getApplicationSupportDirectory，不对外暴露）
- Linux：`$XDG_DATA_HOME/mediadownloader`（默认 `~/.local/share/mediadownloader`）
- Windows：`%LOCALAPPDATA%\MediaDownloader`
- macOS：`~/Library/Application Support/MediaDownloader`

固定布局：
```
<数据根>/
├── settings.json              # 全局应用设置
├── background                 # 背景图
├── logs/app.log               # 运行日志
├── downloads/<平台名>/<作者>/<动态>/ # 下载输出：info.json / 封面 / comments.jsonl
│   └── media/                 # 实际媒体文件（图片 / 视频 / 音频）
└── platforms/<平台 id>/        # 各平台完全隔离的数据
    ├── cookie.txt
    ├── history.jsonl
    ├── items.json
    └── favorites.json
```
输出目录与背景图路径不在设置中保存绝对路径，统一由数据根推导。

| 文件 | 内容 |
|---|---|
| settings.json | 全局与按平台并发 / HLS 分片并发 / 保存头像·评论·元数据 / 直播录制时长 / 微博最大翻页 / 背景色预设 / 玻璃取色开关（`glass_color_pick`，默认 false）/ 液态玻璃强度（`glass_effect`，0~100 默认 20）/ 待下载角标开关 / 默认平台 / 前台保活开关（`foreground_keep_alive`）/ 后台保活开关 / 详情页图片网格列数与显示方式 / 详情页区域显隐（按平台）/ 媒体库多列列数（2~5）/ 全屏图片预览条开关 |
| platforms/<平台>/cookie.txt | 该平台 Cookie |
| platforms/<平台>/history.jsonl | 该平台完成记录（work_id / title / author / cover / desc / output_dir / files / finished_at / note） |
| platforms/<平台>/items.json | 该平台未完成下载条目（启动恢复为暂停态） |
| platforms/<平台>/favorites.json | 该平台收藏的作品目录列表 |
| logs/app.log | 运行日志（全局异常也落盘） |

## 构建与 CI

```bash
./build.sh [linux|android|all]   # 本地编译，产物输出 dist/
```

CI（`.github/workflows/release.yml`）：push master 触发四个构建 job ——
Linux x64 / Windows x64 / Android arm64 / iOS（未签名 ipa，macOS runner）→ 汇总发布到 Release
（tag 取 pubspec 版本，同版本重复推送只更新产物文件）。

## 开发规范

### 分层与解耦

- 严格分层：`lib/ui` 只依赖 `lib/core` 单例与模型，不写网络、算法或直接 FFI，也不在页面内直接
  做同步文件读写 / 目录扫描；`lib/core` 负责业务编排、异步存储与 isolate 任务；
  `native/` 只做无状态纯算法（无网络、无 UI、无文件 IO）。
- 响应性约束：功能侧耗时操作不得阻塞 UI 线程或拖慢页面切换；core 对外提供异步接口与变更通知
  （`changes` / `historyStamp` / `completedStamp` / `backgroundChanges`），UI 按需订阅、隐藏页面不重建。
- FFI 唯一边界：`native/include/mediadl.h`（`mediadl_*` C API）↔ `lib/core/native/mediadl.dart`；
  修改任一侧必须同步另一侧及 `native/tests/selftest.cpp` 用例。
- 各内容平台代码、数据、Cookie 完全隔离：
  - Dart：`core/platforms/<platform>.dart` 适配器，UI 只经 `core/platform_service.dart` 分派；
  - 持久化：`platforms/<平台 id>/` 下 cookie / history / items / favorites 各自独立；
  - 输出：`downloads/<平台名>/`（Dart 侧统一由 `Storage.outputDir` 提供）；CLI：`data/<平台>/downloads/` 各自独立。
- 与原生宿主交互统一走 MethodChannel，Dart 封装在 `core/background_service.dart`、
  `core/foreground_keep_alive.dart` 与 `core/media_export.dart`。方法与返回 map 键两侧必须一致：
  - `media_downloader/background`（Android `MainActivity.kt`、iOS `AppDelegate.swift`）：
    `start` / `update` / `stop`（前台服务），`checkKeepAlive` / `requestKeepAlive` /
    `resumeKeepAlive` / `disableKeepAlive`（后台保活，返回 `supported / notification / battery / active`）；
    `exportFiles`（导出媒体，返回 `ok / cancelled / count / dir / error`）；
  - `media_downloader/foreground_keep_alive`（Android `MainActivity.kt`、iOS `AppDelegate.swift`、
    Windows `flutter_window.cpp`、Linux `my_application.cc`）：`setKeepScreenOn` / `setBlackout` / `query`
    （返回 bool 或 `supported / enabled`）。
- 后台保活仅 Android：权限申请只发生在设置页打开「后台保活」开关时；应用启动仅静默恢复；
  失败弹窗列出缺失权限并回退开关；开关状态以 `checkKeepAlive` 校准。

### 代码风格

- Dart：`flutter analyze` 必须 0 issue；无 Dart 单元测试目录，以 analyze 与实际构建为准；
  注释只写接口说明（是什么 / 参数 / 行为），不写修复记录与过程描述，删除重复或自明的行内注释；
  不引入迁移 / 兼容 / 旧目录代码；桌面 release 构建必须带 `--no-tree-shake-icons`。
- 界面：统一使用 `lib/ui/glass/glass.dart`（玻璃接口）与 `lib/ui/no_glass/no_glass.dart`（非玻璃语义接口）；
  页面不得手写 `BoxDecoration` / `InkWell` / 玻璃透明度或按钮尺寸，完整组件与使用位置见 `UI_DESIGN.md`。
- C++：与 `native/` 现有风格一致（2 空格缩进、header-only 模式）；
  新平台算法只加在 `native/src/platforms/`，CLI 复用不复制。

### 扩展流程

- 新增下载平台：`PlatformUI.all` 注册元数据 → `core/platforms/` 增加适配器（net / usesHls 等）→
  `PlatformService` 注册 → `native/src/platforms/` 补充解析 → `native_cli/src/main.cpp`
  增加对应流程与 `data/<平台>/` 默认输入文件，并补充自测用例。
- 新增玻璃组件：在 `lib/ui/glass/glass_components.dart` 用 `GlassSurface` / `GlassTap` 封装，不硬编码参数；
  新增非玻璃语义组件：在 `lib/ui/no_glass/no_glass_components.dart` 用 `NoGlass` 实现；
  页面只使用这两套接口，并同步更新 `UI_DESIGN.md`。
- 文档同步：行为、结构、路径、通道或界面规范变更后，同步更新 `README.md`、`DESIGN.md`、
  `UI_DESIGN.md`、`native_cli/README.md` 中受影响的部分，保持文档与代码一致。
