# UI 设计规范（液态玻璃 + 非玻璃语义）

本文档统一描述工程中液态玻璃（Liquid Glass）与非玻璃语义 UI 的接口、令牌、组件、交互与使用位置。

| 接口文件 | 内容 |
|---|---|
| `lib/ui/glass/glass.dart` | 令牌、`GlassSpec`、`GlassShape`、`GlassSurface`、`GlassTap` |
| `lib/ui/glass/glass_components.dart` | 统一导出玻璃组件，并导出 `glass_loading.dart` 的 `GlassLoadingBox` / `runWithGlassLoading` |
| `lib/ui/glass/glass_loading.dart` | 居中玻璃加载框 `GlassLoadingBox` 与阻塞等待封装 `runWithGlassLoading` |
| `lib/ui/no_glass/no_glass.dart` | `NoGlass` 非玻璃语义统一接口 |
| `lib/ui/no_glass/no_glass_components.dart` | `StatusChip`、`CountBadge`、`PlatformBadge`、`AppScrollbar` |

所有 UI 必须通过这两套接口构建。页面不得自行手写 `BoxDecoration`、透明底色、`InkWell`、`CircleAvatar` 或自定义玻璃参数。

## 目录

- [0. UI 目录结构](#0-ui-目录结构)
- [1. 设计原则](#1-设计原则)
- [2. 参数系统（GlassSpec）](#2-参数系统glassspec)
- [3. 令牌](#3-令牌libuiglassglassdart)
- [4. 公共组件](#4-公共组件libuiglassglass_componentsdart)
- [5. 页面与场景应用清单](#5-页面与场景应用清单)
- [6. 交互与动效](#6-交互与动效)
- [7. 使用约束](#7-使用约束)
- [8. 验收清单](#8-验收清单)

## 0. UI 目录结构

```
lib/ui/
├── glass/                       # 液态玻璃
│   ├── glass.dart               # 令牌 / GlassSpec / GlassShape / GlassSurface / GlassTap
│   ├── glass_components.dart    # 玻璃组件与弹窗路由（导出 glass_loading）
│   ├── glass_loading.dart       # 居中玻璃加载框与异步等待封装
│   └── video_controls.dart      # 视频控制条
├── no_glass/                    # 非玻璃语义
│   ├── no_glass.dart            # NoGlass 接口
│   └── no_glass_components.dart # StatusChip / CountBadge / PlatformBadge / AppScrollbar
├── media/                       # 媒体 UI 辅助
│   ├── media_models.dart        # 跨页事件 Notifier 与 MediaEntry 导出
│   └── media_sort.dart          # 中文拼音排序
├── popups/                      # 弹层：anchored_popup / account_card / platform_select / toast
├── pages/                       # 五个主页 + 详情页 / 瀑布流
├── background.dart              # AppBackground / MediaBackdrop
├── blackout.dart                # 息屏显示全屏黑屏覆盖层
├── theme.dart                   # 主题令牌
├── page_nav.dart                # Dest / glassPageRoute / pageTopNotifier
├── platforms.dart               # PlatformUI 元数据
├── ui_utils.dart                # DockSpace / PageInset / formatBytes
└── bootstrap_error.dart         # 启动错误页
```

## 1. 设计原则

| 原则 | 规则 |
|---|---|
| 中性玻璃 | 玻璃层只使用中性 `BackdropFilter.grouped` 模糊 + 低透明度填充 + 1px 描边，不使用渐变或顶部高光；滚动列表内包一层 `BackdropGroup` 让多个玻璃共享同一次背景模糊 |
| 中性底色模式 | 由设置页「外观 → 玻璃取色」控制，默认关闭；关闭时按背景明暗使用白/黑 tint，开启时从当前背景图取一个固定颜色（缩略图主色，无图时用背景色预设）作为玻璃底色，不做其他调色/滤镜处理 |
| 彩色强调 | 仅来自下方内容或主色/危险色（按钮 tint、文字、选中态）；显式 `tintColor` 在两种模式下保持不变 |
| 玻璃强度可调 | 透明度保持固定 `kGlassTransparency = 80`（`op = 0.2`，`fillAlpha = 0.16`）；设置页「外观 → 液态玻璃强度」控制 `Settings.glassEffect`（0~100，默认 20），缩放磨砂模糊 `blurSigma = glassEffect / 100 * 12`（默认 2.4，最高 12）与边缘描边 `borderAlpha`（默认 0.13，最高 0.26）。强度越高磨砂与边缘折射感越强，但玻璃始终通透，不会变白或不透明；拖动时底栏等常驻玻璃实时同步 |
| 无外阴影 | 透明玻璃外层不允许 `BoxShadow`；仅底部 dock 选中指示框允许外阴影 |
| 参数统一 | 所有正常玻璃表面共用同一组填充 alpha、模糊 sigma 与描边 alpha；仅禁用态按 `kGlassDisabledStrength` 降低 |
| 形态统一 | `GlassSurface` 只通过 `GlassShape` 配置形状：`panel` / `pill` / `thumb` / `inner`，页面不得直接传圆角或透明度 |
| 深色背景 | 背景图平均亮度（无图时取背景色预设亮度）< 0.45 时切换深色主题（surface / 卡片 / 文字 / 描边 / 错误色），中性玻璃同步使用黑色 tint |
| 媒体画面 | 图片、视频画面保持不透明或纯黑底；深色媒体场景显式传黑色 tint，不受背景预设影响 |
| 液态玻璃红线 | 液态玻璃是项目核心视觉效果，任何性能优化不得移除或降级 `BackdropFilter` 模糊、取色滤镜、填充与描边；只能通过 `BackdropGroup` 共享模糊、嵌套玻璃跳过内层模糊、减少无谓重建与层数等方式优化 |
| 页面边距统一 | 首页 / 下载进度 / 下载记录 / 媒体库 / 设置 / 详情页统一左右页面边距 `kPageMargin = 12`；`_PaddedView` 不再额外叠加水平 padding，卡片内边距同步收紧（设置分组 10/8、设置行 8/7、详情信息卡 12、媒体/评论卡 8~10） |

## 2. 参数系统（GlassSpec）

实现：`lib/ui/glass/glass.dart`。所有组件通过 `GlassSpec.of(context)` 获取以下字段。

固定输入：`kGlassTransparency = 80` → `opacity = 1 - 80 / 100 = 0.2`；`Settings.glassEffect`（默认 20，范围 0~100）→ `effect = 0.2`。

| 字段 | 公式 / 来源（`op = 0.2`，`effect = 0.2`） | 值 | 说明 |
|---|---|---|---|
| `opacity` | `1 - kGlassTransparency / 100` | `0.2` | 固定的不透明度系数（不随强度变化） |
| `blurSigma` | `Settings.glassEffect / 100 * 12` | `2.4` | `BackdropFilter` 高斯模糊 sigma；强度越高磨砂越强（最高 12），不影响填充透明度 |
| `fillAlpha` | `clamp(op * 0.80, 0, 1)` | `0.16` | 玻璃纯色填充 alpha（固定，不随强度变白） |
| `borderAlpha` | `clamp(op * 0.65 * (0.75 + 1.25 * effect), 0, 1)` | `0.13` | 1px 描边 alpha（默认 0.13，随强度最高增至 0.26） |
| `borderColor` | `Color.lerp(白, outlineVariant, 0.55) + borderAlpha` | — | 浅底/深底均可辨识的描边色 |
| `darkBg` | `Theme.of(context).brightness == Brightness.dark` | — | 是否深色背景（背景图平均亮度或背景色预设亮度 < 0.45） |
| `colorPick` | `TaskManager.instance.settings.glassColorPick` | `false` | 玻璃取色模式，默认关闭 |
| `neutralTint` | `darkBg ? 黑 : 白` | — | 非取色模式下中性玻璃底色 |

约定：

- 正常玻璃组件（按钮 / 图标 / 工具栏 / 标题 / 卡片 / 弹层 / 弹窗 / Toast / 底部 dock / 预览条 / 控制条）使用相同 `fillAlpha`、`blurSigma`、`borderAlpha`。
- 禁用态 `GlassSurface(enabled: false)` 按 `kGlassDisabledStrength = 0.45` 同比降低填充与描边，图标 38% alpha。
- 取色模式关闭时：浅色背景用白色 tint，深色背景用黑色 tint。
- 取色模式开启时：中性玻璃的 tint 替换为背景图主色（`AppBackgroundStore.glassPickColor`，无图时为背景色预设）；填充 alpha、模糊、描边逻辑与普通玻璃完全一致，不做其他取色滤镜/着色器调整。

## 3. 令牌（lib/ui/glass/glass.dart）

### 3.1 玻璃令牌

| 令牌 | 值 | 用途 |
|---|---|---|
| `kGlassTransparency` | 80 | 默认透明度（对应当 `glassEffect = 20`） |
| `kGlassRadius` | 20 | `GlassShape.panel` 圆角 |
| `kGlassInnerRadius` | 14 | `GlassShape.inner` 圆角（面板内选中项 / 输入框） |
| `kGlassPillRadius` | 999 | `GlassShape.pill` 胶囊圆角 |
| `kGlassThumbRadius` | 10 | `GlassShape.thumb` 圆角（预览条缩略图玻璃层） |
| `kGlassIconButtonSize` | 36 | 图标按钮点击区域 |
| `kGlassIconButtonIconSize` | 20 | 图标按钮图标尺寸 |
| `kGlassIconButtonInsetRatio` | 0.11 | 玻璃圆内缩比例（36 → 约 28） |
| `kGlassToolbarPadding` | 3 | 工具栏内边距（36 + 6 = 42） |
| `kGlassButtonHeight` | 40 | 标准按钮高度 |
| `kGlassButtonCompactHeight` | 34 | 紧凑按钮高度 |
| `kGlassButtonPadding` | 16 | 标准按钮水平内边距 |
| `kGlassButtonCompactPadding` | 10 | 紧凑按钮水平内边距 |
| `kGlassChipHeight` | 32 | 胶囊标签高度 |
| `kGlassChipPadding` | 12 | 胶囊标签 / 设置分组标题水平内边距 |
| `kGlassMediaControlSize` | 44 | 视频快进/快退按钮尺寸 |
| `kGlassMediaPrimarySize` | 52 | 视频播放/暂停按钮尺寸 |
| `kGlassSwitchWidth` | 46 | 玻璃开关宽度 |
| `kGlassSwitchHeight` | 26 | 玻璃开关高度（滑块 18） |
| `kGlassPreviewThumbSize` | 46 | 预览条正方形缩略图边长 |
| `kGlassDockHeight` | 58 | 底部 dock 高度 |
| `kGlassDisabledStrength` | 0.45 | 禁用态强度 |
| `kGlassPressScale` | 1.10 | 按压放大倍数 |
| `kGlassPressInDuration` | 110ms | 按下动画时长 |
| `kGlassPressOutDuration` | 230ms | 松手回弹动画时长 |
| `kGlassPressInCurve` | `easeOutCubic` | 按下曲线 |
| `kGlassPressOutCurve` | `easeOutBack` | 松手回弹曲线 |

### 3.2 通用圆角与交互令牌

| 令牌 | 值 | 用途 |
|---|---|---|
| `kRadiusButton` | 12 | 输入框 / 非玻璃小控件 |
| `kRadiusCard` | 14 | 卡片 / 弹层面板 / 弹窗 |
| `kRadiusMedia` | 8 | 封面 / 缩略图 / 视频框 |
| `kRadiusBadge` | 6 | 状态徽标 / 错误详情框 |
| `kTapAlpha` | 0.15 | 选中 / 按压态的 primary 不透明度 |

## 4. 公共组件（lib/ui/glass/glass_components.dart）

### 4.0 组件索引

| 组件 | 用途 | 关键规格 |
|---|---|---|
| `GlassSurface` | 玻璃底层 | `panel` / `pill` / `thumb` / `inner` |
| `GlassTap` | 无涟漪按压交互 | 缩放 1.10，110ms 按下 / 230ms 回弹 |
| `CompactIconButton` | 玻璃圆图标按钮 | 点击区 36×36，玻璃圆约 28，图标 20 |
| `GlassButton` | 图文按钮 | 高 40 / 紧凑 34，`accent` 可选 |
| `GlassChip` | 胶囊标签 | 高 32，选中 primary |
| `GlassToolbar` | 顶部操作区胶囊 | 内边距 3，高约 42 |
| `GlassTitle` | 顶部标题胶囊 | 内边距 10/5 |
| `GlassBackButton` | 返回按钮 | 42×42 |
| `GlassSwitch` | 玻璃开关 | 46×26，滑块 18 |
| `CardBox` | 内容卡片 | 内边距默认 16 |
| `SettingTile` / `SettingRow` | 设置页轻玻璃框 / 设置行 | `blur: false` |
| `GlassPreviewStrip` | 全屏图片底部预览条 | 缩略图 46×46 |
| `GlassDialogFrame` | 弹窗面板 | 最大宽 360 |
| `showGlassDialog` / `showConfirmDialog` / `showInfoDialog` | 弹窗路由与通用弹窗 | 透明遮罩，120ms 淡入 |

### 4.1 GlassSurface（玻璃底层）

| 项 | 说明 |
|---|---|
| 结构 | `ClipRRect(borderRadius)` → `BackdropFilter.grouped` → `Container`（纯色半透明填充 + 1px `GlassSpec.borderColor` 描边） |
| 禁止 | 不使用 `LinearGradient` 填充或高光线；外层禁止 `BoxShadow`；禁止手写玻璃 alpha / 模糊值 |
| 紧约束 | 如 `Expanded` 槽位，玻璃底铺满整个可用区域，缩放动画以玻璃区域中心为原点 |
| 取色开启 | `tintColor == null` 时用当前背景固定取色作为玻璃填充 tint（`AppBackgroundStore.glassPickColor`），其余模糊/填充/描边与普通玻璃一致；显式 `tintColor` 保持指定颜色；背景变化时玻璃随 `AppBackgroundScope` 自动刷新 |

参数：

| 参数 | 默认值 | 说明 |
|---|---|---|
| `shape` | `GlassShape.panel` | `panel` / `pill` / `thumb` / `inner` |
| `tintColor` | `null` | 为空走中性玻璃；主色/危险色/深色媒体画面传对应颜色 |
| `enabled` | `true` | 关闭时按 `kGlassDisabledStrength` 降低填充与描边 |
| `padding` | `null` | 内边距 |
| `border` | `true` | 1px 描边 |
| `blur` | `true` | 是否应用背景模糊；嵌套在已启用模糊的 `GlassSurface` 内时自动跳过模糊，只保留填充与描边 |

### 4.2 GlassTap（按压交互）

- 不使用 Material 水波纹与点击底色；由 `Listener`（按下 / 抬起 / 取消）+ `GestureDetector(onTap)` + `AnimatedScale` 组成。
- 按下立即响应，110ms `easeOutCubic` 放大到 1.10，以控件中心为原点四边同时放大。
- 松手 230ms `easeOutBack` 回到 1.0；指针移动超过 `kTouchSlop` 或取消时同样回弹。
- `onTap == null` 时不响应、不缩放；桌面鼠标悬停显示点击光标。
- 全工程按钮/可点击项统一使用 `kGlassPress*` 令牌，不允许页面自定义缩放参数。

### 4.3 CompactIconButton（图标按钮）

| 项 | 说明 |
|---|---|
| 尺寸 | 点击区 36×36；`glass: true` 时内部玻璃圆直径约 28；图标 20 |
| 布局 | `Tooltip` + `Align(center, widthFactor: 1, heightFactor: 1)`，可放入 `AppBar.leading` 等紧约束槽位 |
| 禁用态 | 不缩放，图标 `onSurface` alpha 0.38，玻璃强度 0.45 |
| `glass: false` | 只保留 36×36 点击区与图标，用于 `GlassToolbar` / 视频控制条 / 统一玻璃容器内部 |
| 自定义 | `size` / `iconSize`（视频控制 44/26、52/34）；`child` 可替代图标（如头像 22×22） |

### 4.4 GlassButton（图文按钮）

- 默认高 40、水平内边距 16、`GlassShape.panel`、字号 14；内容为可选图标 18 + 6px 间距 + 文字 w600。
- 紧凑用法：`minimumSize: Size(0, 34)`、`padding: horizontal 10`、`fontSize: 12~13`。
- `accent` 同时作为 `tintColor` 与前景色；未传时使用中性玻璃底与 `onSurface` 前景色。
- `foregroundColor` 可单独指定前景色（如停止按钮红色）。
- 禁用态：文字/图标 `onSurface` alpha 0.38，玻璃强度 0.45。
- `framed: false` 用于 `GlassToolbar` 内部；交互由 `GlassTap` 提供。

### 4.5 GlassChip（胶囊标签）

- 高 32、圆角 20、水平内边距 12、字号 13；`Center(widthFactor: 1)` 按内容自适应宽度。
- 选中：`tintColor: primary`，文字 primary、w600。
- 未选中：中性玻璃底（取色关闭时浅色白 / 深色黑；取色开启时使用背景图固定取色），文字 `onSurface`（高对比）w500。
- 使用：功能页平台模式切换、详情页视频分集切换。

### 4.6 GlassToolbar（顶部 / 统一操作胶囊）

- 单个 `GlassSurface`：圆角 21、内边距 3（内部按钮高 36 → 总高约 42），按钮间距 1px。
- 内部统一使用 `CompactIconButton(glass: false)` 或 `GlassButton(framed: false)`。
- 页面 `AppBar.actions` 统一 `Padding(right: 8, child: GlassToolbar(...))`。

### 4.7 GlassTitle（顶部标题胶囊）

- `GlassSurface`：圆角 18、内边距 10/5，默认强度 1.0。
- 包裹各页 AppBar 标题文字 / 平台标识；标题字号 16、w600；首页标题胶囊由 `GlassTap` 包裹。

### 4.8 GlassBackButton（返回按钮）

- 结构：`Align(widthFactor: 1, heightFactor: 1)` → `GlassToolbar`（单按钮）→ `CompactIconButton(glass: false)`。
- 整体 42×42，与顶部右侧工具栏同高同圆角；默认图标 `Icons.arrow_back`、tooltip「返回」。
- 使用：媒体库作者页、作品详情页、全屏图片查看器、瀑布流、设置页窄屏返回键。

### 4.9 GlassSwitch（玻璃开关）

- 结构：`GlassTap` → `GlassSurface(shape: pill, enabled)` → `SizedBox(46-6×26-6)` → `AnimatedAlign` 滑块。
- 尺寸 46×26（内边距 3），滑块直径 18 白色圆形（启用 0.95 / 禁用 0.55）。
- 开启 tintColor `primary`，关闭 `onSurfaceVariant`；切换动画 180ms `easeOutCubic`。
- 使用：设置页全部开关。

### 4.10 CardBox（内容卡片）

- `GlassSurface(shape: GlassShape.panel)` + 内层 `Container`。
- `padding` 默认 16；可指定 `height` / `minHeight`（设置时内容垂直居中偏左）。
- 使用：功能页解析输入卡与动态结果卡、下载记录卡、下载进度任务/条目卡、媒体库作者/作品行、详情页信息/媒体/评论卡、设置分组卡。

### 4.11 SettingTile / SettingRow（设置页轻玻璃框）

| 组件 | 说明 |
|---|---|
| `SettingTile` | 外层上下 4px 间距；内部 `GlassSurface(shape: panel, padding: 10/8, blur: false)` |
| `SettingRow` | `SettingTile` + Row（标题 14、可选副标题 `bodySmall`、12px 间距、trailing） |

设置页内所有内容（含自定义内容块）都使用 `SettingTile` / `SettingRow`，保证内边距与对齐一致。

### 4.12 弹窗

- `showGlassDialog`：统一 `showGeneralDialog`（`barrierColor: Colors.transparent`、`barrierDismissible: true`、120ms 淡入）。
  - `Stack` 底层为全屏透明点击层（点击面板外空白处关闭）。
  - 上层 `SafeArea → Center → Padding(水平 32 / 垂直 24)`。
  - 面板外层用 `HitTestBehavior.opaque` 吸收点击。
- `GlassDialogFrame`：`Material(transparency)` → `ConstrainedBox(maxWidth: 360)` → `GlassSurface(panel, padding: 20/20/20/16)`。
  - 标题 16 w600 + 12px + 内容 13/1.45 + 16px + 按钮行（`Expanded` 等分，间距 10）。
- `showConfirmDialog`：`GlassDialogFrame` + `GlassButton(fontSize: 13)`；确认按钮 accent 为 primary（危险操作 error）。
- `showInfoDialog`：先取消焦点，`dismissOnTapInside: true`，点击任意位置关闭。
- 约束：遮罩必须透明，禁止整页变暗；禁止全屏 `BackdropFilter` 普通模糊；面板自身吸收点击。

### 4.13 GlassPreviewStrip（全屏图片底部预览条）

- 入口：详情页全屏图片查看器；设置项 `Settings.mediaPreviewStrip`（默认开启）；图片数 > 1 时显示。
- 外观：`Material(transparency)` → `GlassSurface(panel, tintColor: black, padding: 6)`，最多展示 5 张缩略图。
- 缩略图同心圆角：外层 `panel` 20 → 缩略图框 `inner` 14（内缩 6）→ 内容 `thumb` 10（内缩 4）。
  - 尺寸：每项 46×46，每项水平间距 2；内容 `BoxFit.cover` + `cacheWidth: 160`。
  - 缩略图框：`GlassSurface(shape: inner, padding: 4)`，保留模糊 + 填充 + 描边；
    当前项 `tintColor: white`，其余 `tintColor: black`。
  - 内容层：`ClipRRect(radius: kGlassThumbRadius = 10)` 包裹缩略图；占位图同样使用圆角 10。
  - 可选图标（如播放角标）位于缩略图框上方右下角，14px 白色带阴影。
- 交互：每项 `GlassTap` 点击切换；总项数 ≤ 1 时返回 `SizedBox.shrink()`。
- 位置：图片查看器底部 `left/right: 12`、`bottom: safeBottom + 12`，`Center` 包裹。

### 4.14 VideoSeekControls（视频控制条）

| 项 | 说明 |
|---|---|
| 外层 | `Material(transparency)` → `GlassSurface(panel, tintColor: darkGlass ? black : null, padding: 8/2/8/6)` |
| 进度条 | 轨道高 3、滑块半径 7、overlay 14；active fg，inactive fg alpha 0.25；拖动中显示本地值，松手提交 `seek` |
| 按钮行 | 快退 44/26、播放暂停 52/34、快进 44/26，间距 14，全部 `CompactIconButton(glass: false)` |
| 使用 | 详情页媒体卡（中性玻璃、前景 `scheme.primary`）；瀑布流（`darkGlass: true`、前景白色） |
| 显隐 | 默认常显，点击视频画面切换显隐；详情页与瀑布流均位于视频区域下边缘，单个玻璃框包含进度条 + 按钮行（暂停居中，快退/快进在两侧，全屏在同行最右侧）；全屏不修改屏幕方向，铺满全屏并隐藏系统栏，系统返回键退出全屏回到当前页 |

### 4.15 GlassLoadingBox / runWithGlassLoading（居中等待提示）

实现：`lib/ui/glass/glass_loading.dart`（由 `glass_components.dart` 统一导出）。

| 接口 | 说明 |
|---|---|
| `GlassLoadingBox({label, onCancel, cancelLabel})` | `Material(transparency)` → `GlassSurface(panel, padding 22/18)` → 24×24 `CircularProgressIndicator(strokeWidth 2.5)` + 可选 13px 文案 + 可选 `GlassTap` 胶囊按钮（取消 / 停止） |
| `GlassLoadingPage({label})` | 页面级居中加载：`SizedBox.expand` + `Center(GlassLoadingBox)`，供下载记录 / 媒体库等页面统一使用，不受页面 body padding 影响 |
| `runWithGlassLoading(context, task, {label, cancelLabel, onCancel})` | 在根 Overlay 插入全屏点击拦截层 + 居中 `GlassLoadingBox`，`await task()` 后无论成功或异常都在 `finally` 中移除 |

使用规则：

- UI 不直接等待核心服务：所有耗时操作经 `TaskManager` 异步接口调用。
- 已有页面内联状态的操作（解析按钮转圈/停止、提取作者链接按钮转圈、导出按钮转圈）直接使用内联状态，不再叠加 `runWithGlassLoading` 等待弹窗。
- 没有内联状态的阻塞操作（识别直播间、保存 Cookie、删除、清空记录、重新下载、背景图、后台保活）需要用户等待时用 `runWithGlassLoading` 居中提示。
- 页面内联加载（初始扫描 / 历史加载 / 视频比例解析 / 账号解析）同样使用 `GlassLoadingBox`，禁止页面自行写裸 `CircularProgressIndicator` 或纯文字占位。
- 可中断流程（识别）可通过 `onCancel` + `cancelLabel: '停止'` 提供取消。

### 4.16 AnchoredPopup（按钮锚定弹层与位置计算）

实现：`lib/ui/popups/anchored_popup.dart`（位置计算函数 `clampPanelPosition`、测量组件 `MeasureSize`、弹层控制器 `AnchoredPopup`）。

**位置计算（`clampPanelPosition`）**

输入：触发按钮 `RenderBox`（`triggerBox`）、面板尺寸 `panelSize`、屏幕尺寸 `screenSize`。

参数：
- `gap = 8`：面板与触发按钮之间的间距；
- `margin = 8`：面板距屏幕四边的最小安全边距。

触发框全局原点 `(ox, oy) = triggerBox.localToGlobal(Offset.zero)`，触发框宽高 `(tw, th)`，面板宽高 `(pw, ph)`，屏幕宽高 `(sw, sh)`。

水平方向 `dx`：
1. 默认放在触发按钮右侧：`dx = ox + tw + 8`；
2. 触发按钮中心在屏幕右半区（`ox + tw/2 > sw/2`）时翻转到左侧：`dx = ox - 8 - pw`；
3. 右边界夹紧：若 `dx + pw > sw - 8`，`dx = sw - 8 - pw`；
4. 左边界夹紧：若 `dx < 8`，`dx = 8`。

垂直方向 `dy`：
1. 默认放在触发按钮下方：`dy = oy + th + 8`；
2. 触发按钮中心在屏幕下半区（`oy + th/2 > sh/2`）时翻转到上方：`dy = oy - 8 - ph`；
3. 下边界夹紧：若 `dy + ph > sh - 8`，`dy = sh - 8 - ph`；
4. 上边界夹紧：若 `dy < 8`，`dy = 8`。

说明：翻转依据是触发按钮中心相对屏幕中线的位置，翻转后仍再执行边界夹紧，保证面板始终落在 `[8, screen - 8]` 范围内；当面板尺寸大于 `screen - 16` 时夹紧会退化为贴边并可能超出对侧，面板自身必须约束宽度/高度（固定宽或内部滚动），定位算法只负责定位。

**渲染与定位流程**

| 步骤 | 行为 |
|---|---|
| 定位方式 | 触发按钮用 `CompositedTransformTarget(link: popup.link)`；弹层由 `Overlay.of(context, rootOverlay: true)` 插入 `OverlayEntry`，内容用 `CompositedTransformFollower(targetAnchor: topLeft, followerAnchor: topLeft)` 跟随触发按钮，`offset = 屏幕绝对坐标 - 触发按钮全局原点` |
| 首帧尺寸 | 打开时先以调用方传入的 `estimatedSize` 计算一次 `offset` 并渲染，避免首帧跳动；`didChangeDependencies` 只预置一次 |
| 实际尺寸 | 面板外包裹 `MeasureSize`，布局变化时以真实尺寸回调（与上次尺寸差 ≥ 0.5px 才触发），`setState` 重新按真实尺寸计算 `offset` |
| 触发框获取 | `toggle` 时通过 `anchorContext?.findRenderObject()` 取 `RenderBox`；未挂载或为空时 `offset` 退化为 `Offset.zero`（覆盖层左上角） |
| 层级结构 | `Stack`：第 1 层 `Positioned.fill` 全屏透明 `GestureDetector(opaque)` 点击外部关闭；第 2 层 `Positioned → _AnchoredFollower → Listener(opaque) 吸收点击 → Builder(panelBuilder)` |
| 开关 | `toggle` 重复调用时已打开则关闭；`close` 移除 `OverlayEntry` 并回调 `onDismiss`；`dispose` 只移除不回调 |
| 返回键 | 静态打开栈 `_openStack` 记录打开顺序，`closeAnyOpen()` 关闭最后一个（栈顶）；`MainPage` 的 `PopScope` 在页面返回前优先调用 |

**使用要求**

- `AnchoredPopup` 作为页面 State 字段持久复用（如 `_sortPopup`），在 `dispose()` 中调用 `popup.dispose()` 并释放相关 `GlobalKey`/弹层控制器。
- 触发按钮必须外层包 `CompositedTransformTarget(link: popup.link)`；需要精确定位时把按钮 `GlobalKey` 或按钮 `context` 作为 `anchorContext` 传入，`toggle` 的 `context` 用于查找根 Overlay。
- 必须传入接近最终尺寸的 `estimatedSize`（宽高按面板实际内容估算），减少首帧位置偏移。
- 面板内容统一为 `Material(type: MaterialType.transparency)` → 液态玻璃面板（`GlassSurface`），`panelBuilder` 返回的面板由外层 `Listener(HitTestBehavior.opaque)` 吸收点击，禁止点击穿透到关闭层。
- 面板外空白点击关闭、面板内点击不关闭；`onDismiss` 只做关闭后的数据刷新/清理（如账号头像解析）。
- 同一时刻允许多个 `AnchoredPopup` 实例存在，但只有栈顶响应系统返回键；打开新弹层前可先关闭其他弹层。

**页面使用与估算尺寸**

| 页面 | 弹层 | `estimatedSize` |
|---|---|---|
| 功能页（`func_page.dart`） | 平台选择 `PlatformSelectPanel` / 账号卡 `AccountPopupCard` | 180×220 / 250×520 |
| 媒体库（`media_page.dart`） | 排序面板 `_MediaSortPanel` | 140×92 |
| 下载进度（`downloads_page.dart`） | 下载配置面板 `_DownloadConfigPanel` | 340×190（HLS）/ 340×150 |
| 设置（`settings_page.dart`） | 默认平台面板 | 220×240 |

### 4.17 NoGlass（非玻璃语义接口）

实现：`lib/ui/no_glass/no_glass.dart`。用于不应模糊的语义元素。

| 接口 | 用途 |
|---|---|
| `NoGlass.decoration` / `NoGlass.surface` | 无模糊纯色 / 描边 / 阴影容器 |
| `NoGlass.placeholder` | 封面 / 头像加载失败占位 |
| `NoGlass.badge` / `NoGlass.countBadge` | 状态徽标与数量角标 |
| `NoGlass.colorSwatch` | 背景色预设色块 |
| `NoGlass.mediaTile` / `NoGlass.tapArea` | 媒体缩略图瓦片与透明点击区域；统一走 `GlassTap` 液态按压缩放回弹（卡片缩放 1.03，无水波纹 `InkWell`） |
| `NoGlass.bottomScrim` / `NoGlass.darkBackdrop` / `NoGlass.mediaBackground` | 瀑布流底部遮罩、统一黑色液态模糊背景（黑色底 + 低清图预生成高斯模糊缓存 + 黑色遮罩，全屏查看器/瀑布流/视频全屏/详情图集共用，切页不再逐帧 `ImageFiltered`）、全屏媒体底色 |
| `NoGlass.circle` | 圆形非玻璃底色（如作者头像底） |

使用规则：文字状态、数量角标、平台品牌色、背景色预设、图片/视频画面、封面与头像占位、媒体瓦片、可读性遮罩统一走 `NoGlass`；玻璃横幅 / 选中项 / 输入框统一走 `GlassSurface`。

## 5. 页面与场景应用清单

### 5.0 页面索引

| 页面 | 文件 | 顶部 | 主体 |
|---|---|---|---|
| 主页面 | `pages/main_page.dart` | — | `AppBackground` + 五页 `IndexedStack` + 底部悬浮 dock |
| 首页 | `pages/func_page.dart` | 平台标题胶囊 + 操作工具栏 | 模式标签 + 解析输入卡 + 结果卡 |
| 下载进度 | `pages/downloads_page.dart` / `tasks_page.dart` | 操作工具栏 | 失败提示条 + 任务列表 + 下载配置弹层 |
| 下载记录 | `pages/history_page.dart` | 操作工具栏 | 历史记录卡片列表 |
| 媒体库 | `pages/media_page.dart` | 返回 + 操作工具栏 | 作者列表 / 作品列表 / 作品详情三层 |
| 设置 | `pages/settings_page.dart` | 返回 + 标题 | 分组设置卡片列表 |
| 作品详情 | `pages/media_detail.dart` | 返回 + 操作工具栏 | 信息 / 媒体 / 评论三张卡片 |
| 瀑布流 | `pages/media_feed.dart` | 返回 + 页码 | 全屏媒体 + 底部统一玻璃条 |
| 全屏图片查看器 | `pages/media_detail.dart` | 返回 + 页码 | 无限循环 PageView 横滑 + 底部预览条 |

### 5.1 主页面（main_page.dart）

- 背景：`AppBackground` 由 `AppBackgroundStore` 统一管理，背景图与背景色共用同一渲染层；所有路由共享同一份解码结果，进入详情页不先闪背景色。
- 内容：`IndexedStack` 五页 + 底部悬浮 dock；页面切换直接切换 `IndexedStack`，不使用透明度/位移包裹整页。
- 底部避让：`DockSpace` 向页面提供 dock 高度（含底部安全区），各列表底部留白；滚动内容可穿过底部悬浮 dock 下方。
- 顶部延伸：主页面不使用顶部 `SafeArea` 裁切，页面铺满状态栏区域；AppBar 自行处理状态栏高度，列表顶部内边距为 `kToolbarHeight + PageInset.topOf(context)`（状态栏高度），滚动内容可穿过透明 AppBar 与状态栏区域显示，顶部没有闲置空白条。
- 底部 `_LiquidDock`：
  - 容器：`GlassSurface(shape: pill, padding: h6/v5)`，高度 58，圆角胶囊，底色使用 `GlassSpec.neutralTint` 或取色模式。
  - 入口：首页 / 下载进度 / 下载记录 / 媒体库；图标 20 + 文字 11；选中主题色 `primary` w600（不加深），未选中浅色背景 `onSurface` 0.88 / 深色背景白色 0.92；下载进度项带 `CountBadge`。
  - 选中/按压指示框：圆角胶囊纯色（浅色：白 `0.16+op×0.30`；深色：白 `0.10+op×0.16`），描边白（浅色 0.72 / 深色 0.28），带黑色外阴影（浅色按压 0.16 / 常态 0.10，深色 0.26）。
  - 按住时指示框宽 ×1.15、高 ×1.12 跟随指针（90ms `easeOutCubic`），松手 320ms `easeOutBack` 归位；透明度动画 120ms、形状 220ms。
  - 按钮按压/悬停与 `GlassTap` 共用 `kGlassPress*` 令牌。
  - 再次点击当前页：回到页面顶部；`PopScope` 优先关闭打开的 `AnchoredPopup`。
- `_PaddedView`（下载记录 / 设置外层）：`GlassBackButton`（返回）、`GlassTitle` 标题、`GlassToolbar` 操作区。

### 5.2 首页（func_page.dart）

- 左上标题：`CompositedTransformTarget` + `GlassTap` + `GlassTitle` 胶囊（`PlatformBadge` 22 + 平台名 16 w600 + 展开/关闭图标 18），点击打开平台切换弹层。
- 右侧 `GlassToolbar`：前台保活（息屏显示）`CompactIconButton(glass: false, Icons.bedtime_outlined，开启时主色)`、账号 `CompactIconButton(glass: false, 头像 22 或图标)`、设置。
- 输入卡 `CardBox(padding 12)`：
  - `TextField`：清空按钮 `CompactIconButton` 默认玻璃圆。
  - 解析按钮：`GlassButton`（40 高、主色 accent）/ 停止按钮（error 前景）。
  - mode 0 附加 `GlassButton`「提取作者链接」。
  - 非首模式多结果时在解析按钮右侧放紧凑 `GlassButton`「全部 N」。
  - 直播 / 微博模式配置使用 `NumberStepper`；解析中显示已解析数量。
- 模式切换：`GlassChip`（Wrap 多枚）。
- 解析结果 `_DynamicCard`：`CardBox(height 64, padding 8)`，封面 52×38（圆角 `kRadiusMedia`），标题 13 + 元信息 `bodySmall`，右侧下载 `CompactIconButton`。
- mode 0 多结果提示条：`GlassSurface(inner, tintColor: primary)` + 紧凑 `GlassButton` 下载全部。
- 弹层：平台选择、账号卡、提示/错误弹窗、作者链接弹窗、成功 Toast。

### 5.3 下载进度（downloads_page.dart / tasks_page.dart）

- 左上角不显示文字标题。
- 右侧 `GlassToolbar`：全部开始 / 全部暂停 / 全部删除 / 定位当前下载 / 重试失败 / 下载配置，全部 `CompactIconButton(glass: false)`。
- 失败提示条：`GlassSurface(inner, tintColor: scheme.error)`，显示失败数量。
- 任务列表 `TaskListView`：`ListView.builder`，300ms 进度节流。
  - 解析任务卡：`CardBox(height 64, padding 8)`（有错误时高度自适应）+ 错误详情（`GlassSurface(inner, tintColor: error, blur: false)` 包裹 `SelectableText`）。
  - 下载条目卡：`CardBox(height 68, padding 8)`，封面 52×38 圆角 8，进度条、`StatusChip`、状态/字节信息，右侧暂停/继续/重试 + 删除 `CompactIconButton`。
  - 顶部「清除已结束」：紧凑 `GlassButton`。
- `_DownloadConfigPanel`：`GlassSurface(panel, padding 12/8)`，宽 340；标题 14 w600；「同时任务数 / 文件线程 / HLS 分片并发」三行步进器（高 40，`CompactIconButton` + 居中数值）。

### 5.4 下载记录（history_page.dart / _PaddedView）

- 外层 `_PaddedView`：不显示文字标题，右侧 `GlassToolbar`（清空记录）；无返回按钮。
- 列表：`CardBox(height 64, padding 8)`，封面本地优先（52×38 圆角 8），标题 13，`StatusChip`（文件数）+ 日期 `bodySmall`；卡片间距 6；点击跳转媒体库。
- 加载中：居中 `GlassLoadingBox(label: '正在加载下载记录')`；空态：直接空白。

### 5.5 媒体库（media_page.dart）

- 顶部：作者列表页不显示文字标题；进入作者作品页后左侧显示 `GlassBackButton`。
- 右侧 `GlassToolbar`：列表/网格切换、排序（锚定 `_MediaSortPanel`）、动态模式、只看收藏、复制链接 / 删除、刷新。
- 加载中：首次扫描显示居中 `GlassLoadingBox(label: '正在扫描媒体库…')`。
- 层级切换：横向 `PageView`（`NeverScrollableScrollPhysics`、`allowImplicitScrolling: false`、`Clip.hardEdge`）。
  - 进入：`animateToPage(1)`，两页整体左移，260ms `easeOutCubic`。
  - 退出：`animateToPage(0)`，两页整体右移，220ms `easeOutCubic`。
- 列表视图：作者行 / 作品行使用 `CardBox(height 64, padding 8)`，头像/封面 52×38，标题 13；作者行含重下载/删除，作品行含下载/收藏/删除。
- 多列网格视图：`GridView.builder`，列数 `Settings.mediaLibraryColumns`（2~5），间距 6，`aspectRatio: 1`；单元格使用 `NoGlass.mediaTile`。
- 作者悬浮信息条：`GlassSurface(radius 22, padding 12/8)`，内容为头像 28 + 作者名 13 w600；点击复制作者主页链接。
- 排序面板 `_MediaSortPanel`：`GlassSurface(radius kRadiusCard, padding 6)`，宽 140；选中项主色 alpha `kTapAlpha` 底 + 主色文字 + check。
- 确认 / 提示 / 成功反馈统一走 `showConfirmDialog` / `showInfoDialog` / `showToast`。

### 5.6 设置（settings_page.dart / _PaddedView）

- 顶部：`GlassBackButton(narrowBack)` + `GlassTitle(「设置」16 w600)`。
- 分组 `_section`：玻璃胶囊标题（`GlassSurface(pill, padding 12/6)` + 图标 16 primary + 标题 14 w700）+ `CardBox(padding 14/10)`；分组间距 14px。
- 配置分组顺序与内容：

| 顺序 | 分组 | 配置项 |
|---|---|---|
| 1 | 外观 | 背景（预设色块 + 选择/更换/清除图片合并为一个设置块：选择色块会清除图片，选择图片会覆盖底色并取消色块选中）、玻璃取色（`GlassSwitch`，关闭=黑白玻璃底，开启=使用背景图固定主色渲染）、液态玻璃强度（`Slider` 0~100，默认 20，控制磨砂模糊与边缘描边强弱、不改变透明度和填充白度，拖动时设置页与底栏实时预览、松手保存） |
| 2 | 媒体库 | 多列显示列数（2~5）、网格列数（2~8）、网格图片完整显示、全屏图片预览条 |
| 3 | 通用 | 默认打开平台（弹层选择）、下载进度按钮显示待下载数量 |
| 4 | 保活 | 前台保活（全平台，`GlassSwitch` + 状态信息）、后台保活（仅 Android `GlassSwitch` + 状态信息；不支持平台显示不支持原因） |
| 5 | 存储 | 输出目录（`SettingTile` 内 `SelectableText`，仅显示路径） |
| 6 | 关于 | 作者、GitHub、免责声明 |

- 默认平台弹层：`GlassSurface(radius kRadiusCard, padding 6)`，宽 220；选项行 `GlassTap` 选中主色浅底 + 主色文字 + check。
- 顶部滚动内容从透明 AppBar 与状态栏下方穿过（列表顶部内边距 `kToolbarHeight + 状态栏高度 + 16`）。

### 5.7 作品详情（media_detail.dart）

- 路由：`glassPageRoute`（纯水平滑动 240/200ms）；页面背景 `AppBackground`。
- AppBar：leading `GlassBackButton`；actions `GlassToolbar`：瀑布流、删除、导出媒体、复制链接；导出中按钮显示 16px 进度圈。
- 主体 `ListView`：三张 `CardBox(padding 14)`。

| 卡片 | 内容 |
|---|---|
| 信息卡 | 作者头像 44 圆 + 昵称/时间、标题、描述、作者/作品链接；显隐按钮 `CompactIconButton`；链接行内 `CompactIconButton` |
| 媒体卡 | 视频框（`ClipRRect(kRadiusMedia)` + 黑底）：比例在后台 isolate 由 `VideoMeta` / `videoParams` 从视频文件解析，完成前显示居中 `GlassLoadingBox`；播放器打开后在后台截取视频封面帧（全黑帧自动跳过并换时间点），封面与视频同比例，视频与封面统一 `BoxFit.cover` 直接填满媒体框不再留左右黑边，开始播放后隐藏封面显示 `mkv.Video`，不使用动态封面；视频下边缘内嵌单个 `VideoSeekControls` 液态玻璃框（进度条 + 快退/播放暂停/快进/全屏）、分集 `GlassChip`、音频行（`GlassSurface(panel, tintColor: active ? primary : null, padding 12/6)`）、图片网格（`kRadiusMedia`，完整显示时背景为 `DarkBlurBackdrop`） |
| 评论卡 | 评论列表与头像圆 |

- 全屏图片查看器（`ImageViewerPage`，`glassPageRoute`）：
  - 与瀑布流统一：固定在下层的当前图暗化背景 + `PageView.builder(itemCount: images.length * 1000)` 无限循环横滑，初始页 `len * 500 + initial`，`onPageChanged` 取模更新页码与背景。
  - 图片无圆角、无内边距框，`SizedBox.expand` + `Image.file(fit: BoxFit.contain)`；实况图页可叠加视频播放。
  - 单击画面切换纯净显示：背景置黑、隐藏顶部返回/页码、底部预览条以及系统状态栏/导航栏，仅保留居中媒体文件；再次单击恢复。`PageView` 使用固定 key 且背景组件类型保持不变，切换纯净显示时保持当前图片不跳回首张；系统返回键与顶部返回键退出页面（退出时恢复系统栏）。
  - 顶部 SafeArea：左 `GlassBackButton`（42×42），右页码 `GlassSurface(pill, padding 12/6)` 白色 13 w600。
  - 底部 `GlassPreviewStrip`；点击缩略图按最短路径 `animateToPage` 切换；底部位置上移按平台预留：Android `safeBottom + 30`、iOS `safeBottom + 26`、macOS `safeBottom + 24`、Windows/Linux `safeBottom + 22`、Fuchsia `safeBottom + 16`。
  - 性能：进入页面/切换时预缓存前后页图片（前景 1600 宽、模糊背景 640 宽），避免切换时黑屏；玻璃控件共享同一 `BackdropGroup` 减少重复模糊。

### 5.8 瀑布流（media_feed.dart）

- 黑色背景；外层 `PageView.builder` 纵向翻页（`PageScrollPhysics` 跟手拖动吸附 + 滚轮切换），`allowImplicitScrolling: true` 预先构建相邻页，`_precacheAround` 预热当前页及前后两页的封面/模糊背景/宽高与相邻内容图。
- 每项结构：

| 区域 | 内容 |
|---|---|
| 背景 | `NoGlass.darkBackdrop(image: 当前图, cacheWidth: 640)`（统一黑色液态模糊：黑色底 + 预渲染低清模糊图 + 黑色遮罩；`_FeedMediaGate` 等背景字节、`MemoryImage` 解码与前景 1600 宽图都完成后才一起显示媒体与背景，无先后顺序） |
| 前景媒体 | 不做边框和额外留白，直接铺满屏幕边缘：视频按比例 `BoxFit.contain` 最大化（竖屏铺满高度）；图片全屏横向 PageView；切换视频时先显示封面直到新视频打开完成，避免错位与闪烁 |
| 视频控制条 | `VideoSeekControls(darkGlass: true, foreground: white)` 统一进度条+按钮+全屏按钮（暂停居中、快退/快进两侧、全屏同一行最右），定位在视频区域下边缘（竖屏铺满高度时自动避让底部信息玻璃条），`AnimatedOpacity` 180ms + `IgnorePointer`；全屏为同页面全屏覆盖层，不修改屏幕方向、铺满全屏并隐藏系统栏，系统返回键退出全屏返回当前页 |
| 底部玻璃条 | `GlassSurface(pill, tintColor: black, padding: 8/4)`；仅保留右侧收藏/删除/详情 `CompactIconButton(glass: false, 白色)`，不再显示作者名与描述 |
| 顶部 | 同一行：左 `GlassBackButton`（42 高）；紧邻右侧单独作者玻璃胶囊（头像 32 + 作者名 13 w600，点击跳转作者，不显示描述）；最右侧两个 42 高玻璃胶囊（动态页码 `x/y` + 当前动态媒体文件计数 `1/N`）并排，整体与返回按钮等高对齐 |

- 无底部媒体预览条（预览条仅属于详情页全屏图片查看器）。

### 5.9 弹层、弹窗、Toast

| 弹层 | 规格 |
|---|---|
| `AnchoredPopup` | `OverlayEntry` 含全屏透明点击关闭层 + `CompositedTransformFollower` 锚定/越界夹紧（位置算法与要求见 §4.16）；面板外包 `Material(transparency)`，由外层 `Listener(HitTestBehavior.opaque)` 吸收点击 |
| `PlatformSelectPanel` | `GlassSurface(kRadiusCard, padding 6)`，宽 180；选项行 `GlassTap` + 内边距 10/8 + 选中主色 `kTapAlpha` 底 + check |
| `AccountPopupCard` | `GlassSurface(kRadiusCard, padding 14)`，宽 250；关闭 `CompactIconButton`；操作按钮紧凑 `GlassButton`；TextField 用于 Cookie 编辑；解析账号数据时内联 `GlassLoadingBox`，保存 Cookie 走 `runWithGlassLoading` |
| `_MediaSortPanel` | 宽 140、padding 6，选项行见 §5.5 |
| `_DownloadConfigPanel` | 宽 340、padding 12/8，步进器见 §5.3 |
| 默认平台面板 | 宽 220、padding 6，选项行 `GlassTap` + 选中主色浅底 + check |
| `showToast` | 根 Overlay `Positioned.fill` + `IgnorePointer`；距底部 `96 + safeBottom`，水平 24；`GlassSurface(kRadiusCard, padding 16/10)` + `ConstrainedBox(maxWidth: 560)` + 居中文字 13；显示 2400ms |

## 6. 交互与动效

动效统一由 `lib/ui/motion.dart` 的 `AppMotion` 管理（页面切换 240/200ms、媒体库层级 260/220ms、弹窗 120ms、控件显隐 180ms、按压缩放 110/230ms，统一 `easeOutCubic`/`easeOutBack` 曲线）。

| 交互 | 规则 |
|---|---|
| 按钮 / 图标 / 选项点击 | 无 Material 水波纹与按压底色；指针按下立即响应，四边居中放大到 1.10（110ms `easeOutCubic`） |
| 松手回弹 | 单段 230ms `easeOutBack` 回到 1.0；移动超过 `kTouchSlop` 或指针取消同样回弹 |
| 底部 dock | 按住跟随指针放大指示框（1.15×1.12，90ms）；松手 320ms `easeOutBack` 归位；按钮与 `GlassTap` 共用按压动画 |
| 弹窗 | 统一 `showGeneralDialog` 120ms 淡入，透明遮罩无整页变暗，面板自身液态玻璃模糊，点击面板空白处不穿透 |
| 页面路由 | `glassPageRoute` 纯水平滑动：进入 240ms、退出 200ms `easeOutCubic`，无淡入透明叠加 |
| 全局返回按钮 | 全平台显示（设置页「通用 → 全局返回按钮」开关控制），默认位于右下角（`right 12 / bottom 84 + safeBottom`），42×42 液态玻璃按钮，支持长按拖动自定义位置并归一化持久化（设置页可重置默认位置）；优先 `Navigator.maybePop` 返回上一路由，根路由无路由可退时转发主页面执行媒体库作者层返回/回到首页/退出；全屏播放与图片纯净模式隐藏 |
| 媒体库层级切换 | 横向 PageView 同步滑动：进入整体左移 260ms，退出整体右移 220ms，`Clip.hardEdge` |
| 全屏媒体切换 | 横向拖动跟手滑动（当前页与相邻页同步位移，首尾边缘阻尼），松手按阈值/速度切换或 240ms `easeOutCubic` 回弹；点击预览条滑动切换；外层 `ClipRect` 裁切避免边缘亮边 |
| 媒体库层级切换 | 作者↔作品层使用 `PageView` 横向同步滑动，动画期间用 `SnapshotWidget` 快照层（含 `AppBackground` 背景）滑动，结束恢复实时页面；进入前预热作品封面，耗时超阈值显示加载框 |
| 视频控制条 | 默认常显，点击画面切换显隐（`AnimatedOpacity` 180ms + `IgnorePointer`）；详情页与瀑布流统一为视频下边缘的单个液态玻璃框，含进度条、快退/播放暂停/快进、全屏按钮；全屏不改变屏幕方向，铺满全屏并隐藏系统状态栏/导航栏 |
| 禁用态 | 不缩放、无点击响应；图标 38% alpha，玻璃强度 0.45 |
| 提示 | 图标按钮保留 `Tooltip` |
| 息屏显示 | 首页右上角按钮开启前台保活并进入纯黑全屏覆盖层（`BlackoutOverlay`）；黑屏期间点击任意位置退出并恢复亮屏，应用与下载服务继续运行；Android/iOS 隐藏系统栏，iOS 同时隐藏底部小横条 |

## 7. 使用约束

1. **AppBar.leading / 紧约束槽位**：`CompactIconButton` / `GlassBackButton` 必须保留 `Align(widthFactor: 1, heightFactor: 1)`，避免被槽位撑大。
2. **TextField 清空按钮**：`InputDecoration.suffixIcon` 直接放固定尺寸 `CompactIconButton`，不要再包 `Center`。
3. **弹窗**：统一走 `showGlassDialog`（`showConfirmDialog` / `showInfoDialog`）；必须保持 `barrierColor: Colors.transparent`，不使用整页变暗遮罩，禁止全屏 `BackdropFilter` 普通模糊；面板使用 `GlassSurface(shape: panel)` 并由外层 `HitTestBehavior.opaque` 吸收点击。
4. **透明度**：统一使用 `GlassSpec` 固定值，不新增透明度设置项，不在页面手写 alpha。
5. **取色模式**：只有设置开启且 `GlassSurface.tintColor == null` 时生效；使用背景图固定取色作为填充 tint；显式 tint（主色 / 危险色 / 深色媒体）保持不变。
6. **嵌套玻璃**：卡片内可嵌套玻璃按钮/图标；`GlassSurface` 检测到嵌套时自动跳过内层模糊（保留填充与描边），避免重复叠加，同时减少 GPU 开销。
7. **无外阴影**：除 dock 选中指示框外，玻璃组件不得叠加 `BoxShadow`。
8. **图片 / 视频**：媒体内容保持不透明或纯黑底，不套玻璃模糊；玻璃只包裹控件与信息卡片。

## 8. 验收清单

- `flutter analyze`：0 issue。
- `flutter build linux --release --no-tree-shake-icons`：通过。
- 桌面运行冒烟：无 Flutter 运行时异常。
- 手工检查：
  - 页面顶部标题为 `GlassTitle` 胶囊，右侧操作区为单个 `GlassToolbar`。
  - 返回按钮统一为 `GlassBackButton`（42×42）。
  - 各页列表顶部留出状态栏 + AppBar 高度，滚动内容可穿过透明 AppBar 与状态栏区域显示，顶部无闲置空白条。
  - 详情页全屏图片查看器与瀑布流统一使用无限循环 `PageView` 横滑，背景固定随当前页切换。
  - 进入详情页时背景图直接显示，不先闪背景色；设置页「背景」块统一管理预设色与自定义图片。
  - 弹窗居中、透明遮罩、无整页变暗，面板自身为液态玻璃模糊 + 填充 + 描边，点击面板空白处不误关闭。
  - 设置页分组顺序为：外观 → 媒体库 → 通用 → 保活 → 存储 → 关于。
  - 设置页「保活」显示前台保活与后台保活的状态信息；前台保活支持 Android / iOS / Windows / Linux，后台保活仅 Android（iOS 无后台保活机制，不添加实现）。
  - 设置页「存储」只显示输出目录路径，无多余描述文字。
  - 玻璃取色关闭时按背景明暗显示白/黑玻璃底；开启时玻璃使用背景图固定主色渲染，保持通透且不过度鲜艳。
  - 媒体库作者页/作品页切换为横向同步滑动且无重叠。
  - 详情页视频自动显示首帧、底部控制条完整可用、全屏图片无框占满显示；全屏查看单击切换纯净显示（隐藏背景与控制层），再次单击恢复。
  - 首页右上角前台保活按钮可进入纯黑息屏状态，点击屏幕恢复；设置页「保活」分组正确显示前台/后台保活状态。
  - 全屏图片底部预览条缩略图使用同心圆角（外层 20 / 缩略图框 14 / 内容 10）并带液态玻璃模糊，当前项白色玻璃高亮。
  - 瀑布流底部头像与操作按钮在同一玻璃条内。
