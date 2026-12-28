# 图标审核清单

实图对照表：项目根目录 `icon_preview.png`（由 `test/icon_preview_test.dart` 渲染，
改图标后重跑 `flutter test --update-goldens test/icon_preview_test.dart` 更新）。

替换原则：全部按钮使用 Material 图标，无文字按钮、无单字圆框；
默认 `onSurfaceVariant` 22–24px，可点击主题色，收藏激活态实心+主题色，播放类白色（深色画面上）。

## 拟从文字替换为图标（本次审核重点）

以下 7 个位置的图标已按审核结果选定（候选对照见 `icon_candidates.png`），
其余行按表执行：

| 位置 | 功能 | 候选（实图见对照图） |
|---|---|---|
| 媒体库作者页 AppBar 左 | 返回作者列表 | arrow_back |
| 媒体库作者页 AppBar | 动态瀑布流模式 | view_stream |
| 媒体库详情页 AppBar 左 | 返回 | arrow_back |
| 媒体库详情页 AppBar | 瀑布流显示 | view_stream |
| 媒体库详情页 AppBar | 删除该动态 | delete_outline |
| 媒体库详情页 AppBar | 复制作品链接 | link |
| 媒体库详情页 AppBar | 打开所在目录 | folder_open |
| 瀑布流顶部左 | 返回 | arrow_back |
| 瀑布流底部 | 收藏 | favorite_border / favorite（激活） |
| 瀑布流底部 | 删除当前动态 | delete_outline |
| 媒体库主页 AppBar | 只看收藏 | favorite_border / favorite（激活） |
| 媒体库主页 AppBar | 复制全部作品链接 | link |
| 媒体库主页 AppBar | 删除全部文件 | delete_sweep_outlined |
| 媒体库主页 AppBar | 刷新 | refresh |
| 媒体库作者行 | 删除该作者 | delete_outline |
| 下载进度 AppBar | 下载配置 | miscellaneous_services_outlined |
| 首页 AppBar | 平台切换 | change_circle_outlined |
| 下载记录页 | 清空记录 | playlist_remove |
| 侧栏/入口 | 媒体库 | perm_media_outlined |
| 详情入口 | 进入详情 | info_outline |
| 瀑布流顶部右 | 随机 | shuffle |
| 瀑布流顶部右 | 顺序 | sort |

## 已是图标（保留确认）

| 位置 | 功能 | 图标 |
|---|---|---|
| 首页 AppBar | 平台切换 | swap_horiz + 平台名 |
| 首页 AppBar | 账号 | account_circle_outlined / 头像 |
| 首页 AppBar | 打开下载目录 | folder_open |
| 首页 AppBar | 设置 | settings_outlined |
| 首页模式区 | 直播/搜索等模式 | timelapse / search / person_search / travel_explore |
| 媒体库作者行 | 一键重新下载 | restart_alt |
| 媒体库作者行/作品行 | 删除 | delete_outline |
| 下载进度列表行 | 开始/暂停/删除 | play_circle_outline / pause_circle_outline / delete_sweep_outlined |
| 下载进度列表行 | 重新解析 | my_location |
| 任务数步进器 | 加/减 | add / remove |
| 下载记录页 | 清空记录 | clear_all |
| 播放器 | 快进/快退/播放/暂停/停止 | fast_forward / fast_rewind / play_arrow / pause / stop_circle_outlined |
| 音频行 | 音频/均衡器 | music_note / graphic_eq |
| 区域隐藏 | 显示/隐藏 | visibility / visibility_off |
| 详情页评论 | 点赞确认等 | check / check_circle_rounded / close |
| 空状态/占位 | 无记录/占位图/错误 | history_outlined / theaters / error_outline |
| 侧栏 | 首页/下载/媒体库/历史 | home_outlined / download_outlined / collections / history |
| 顶栏 | 下拉箭头 | arrow_drop_down |
