import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../theme.dart';
import '../../core/models.dart';
import '../../core/task_manager.dart';
import '../page_nav.dart';
import '../platforms.dart';
import '../glass/glass_components.dart';
import '../ui_utils.dart';
import '../no_glass/no_glass_components.dart';
import '../popups/anchored_popup.dart';

class SettingsView extends StatefulWidget {
  const SettingsView({super.key});

  @override
  State<SettingsView> createState() => _SettingsViewState();
}

class _SettingsViewState extends State<SettingsView> with WidgetsBindingObserver {
  late Settings _s;
  final _scrollCtrl = ScrollController();
  final _defaultPlatPopup = AnchoredPopup();
  final _defaultPlatButtonKey = GlobalKey();
  bool _keepAliveBusy = false;
  bool _bgSet = false;
  BackgroundKeepAliveInfo? _bgInfo;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _s = TaskManager.instance.settings;
    pageTopNotifier.addListener(_onTopRequest);
    _refreshKeepAlive(notify: false);
    _loadBackgroundState();
  }

  Future<void> _loadBackgroundState() async {
    final exists = await TaskManager.instance.backgroundExists();
    if (mounted) setState(() => _bgSet = exists);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从系统设置页返回后重新校准（电池优化白名单等只在系统设置里改）
    if (state == AppLifecycleState.resumed) {
      _refreshKeepAlive(notify: true);
    }
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.settings) {
      scrollControllerToTop(_scrollCtrl);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pageTopNotifier.removeListener(_onTopRequest);
    _scrollCtrl.dispose();
    _defaultPlatPopup.dispose();
    super.dispose();
  }

  /// 校准后台保活状态：查询原生权限/服务，开关为开但权限缺失时回退并可选提示
  Future<void> _refreshKeepAlive({required bool notify}) async {
    if (!TaskManager.instance.keepAliveSupported || _keepAliveBusy) {
      return;
    }
    final st = await TaskManager.instance.queryBackgroundKeepAlive();
    if (!mounted) return;
    setState(() => _bgInfo = st);
    if (!_s.backgroundKeepAlive || st.ok) return;
    _s.backgroundKeepAlive = false;
    await TaskManager.instance.updateSettings(_s);
    if (!mounted) return;
    setState(() {});
    if (notify) {
      await showInfoDialog(
        context,
        content: '${st.failureReason}。开关已自动关闭，可重新开启并按提示授权。',
      );
    }
  }

  /// 开关切换：开启时走原生权限申请流程（Android 弹系统弹窗），失败则回退并弹窗说明
  Future<void> _toggleKeepAlive(bool v) async {
    if (_keepAliveBusy) return;
    setState(() => _keepAliveBusy = true);
    var enabled = false;
    var reason = '';
    BackgroundKeepAliveInfo? info;
    await runWithGlassLoading(
      context,
      () async {
        if (v) {
          final st = await TaskManager.instance.requestBackgroundKeepAlive();
          info = st;
          enabled = st.ok;
          reason = st.failureReason;
        } else {
          await TaskManager.instance.disableBackgroundKeepAlive();
          info = await TaskManager.instance.queryBackgroundKeepAlive();
        }
        if (_s.backgroundKeepAlive != enabled) {
          _s.backgroundKeepAlive = enabled;
          await TaskManager.instance.updateSettings(_s);
        }
      },
      label: '正在更新后台保活',
      // 系统权限弹窗自带反馈且时长不可控：不弹进度框，避免闪一下/与系统弹窗叠加
      showDelay: null,
      timeout: null,
    );
    if (!mounted) return;
    setState(() {
      _keepAliveBusy = false;
      if (info != null) _bgInfo = info;
    });
    if (v && !enabled) {
      await showInfoDialog(
        context,
        content: '$reason。开关已保持关闭；到系统设置手动授权后可重新开启。',
      );
    }
  }

  Future<void> _toggleForegroundKeepAlive(bool v) async {
    await runWithGlassLoading(
      context,
      () => TaskManager.instance.setForegroundKeepAlive(v),
      label: v ? '正在开启前台保活' : '正在关闭前台保活',
    );
    if (!mounted) return;
    if (v && !TaskManager.instance.foregroundKeepAliveActive) {
      await showInfoDialog(context, content: '当前平台不支持前台保活');
    }
  }

  String get _foregroundStatus {
    if (!TaskManager.instance.foregroundKeepAliveSupported) {
      return '当前平台不支持前台保活';
    }
    if (TaskManager.instance.blackoutActive) {
      return '状态：已开启（息屏显示中，点击屏幕恢复亮屏）';
    }
    if (TaskManager.instance.foregroundKeepAliveActive) {
      return '状态：已开启（屏幕常亮，阻止自动息屏）';
    }
    return '状态：未开启';
  }

  String get _backgroundStatus {
    if (!TaskManager.instance.keepAliveSupported) {
      return Platform.isIOS
          ? '当前平台不支持后台保活（iOS 无后台保活机制）'
          : '当前平台不支持后台保活';
    }
    final st = _bgInfo;
    if (st == null) return '状态：查询中…';
    if (_s.backgroundKeepAlive && st.ok) {
      return '状态：已生效（前台服务运行中）';
    }
    if (st.ok) return '状态：未开启（权限已授权）';
    return '状态：未生效（${st.failureReason}）';
  }

  Future<void> _save() async {
    await TaskManager.instance.updateSettings(_s);
  }

  Future<void> _pickBgImage() async {
    const group = XTypeGroup(
      label: '图片',
      extensions: ['jpg', 'jpeg', 'png', 'webp', 'bmp', 'gif'],
      uniformTypeIdentifiers: ['public.image'],
    );
    try {
      final file = await openFile(acceptedTypeGroups: [group]);
      if (file == null) return;
      await runWithGlassLoading(
        context,
        () async {
          final bytes = await file.readAsBytes();
          await TaskManager.instance.saveBackgroundBytes(bytes);
          await _save();
        },
        label: '正在保存背景图',
      );
      if (mounted) setState(() => _bgSet = true);
    } catch (e) {
      if (mounted) {
        await showInfoDialog(context, content: '设置背景图失败：$e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bgIndex = _s.background.clamp(0, BackgroundPreset.colors.length - 1);
    return BackdropGroup(
      child: ListView(
      controller: _scrollCtrl,
      padding: EdgeInsets.fromLTRB(
          kPageMargin,
          kToolbarHeight + PageInset.topOf(context) + 16,
          kPageMargin,
          16 + DockSpace.of(context)),
      children: [
        _section(context, '外观', Icons.palette_outlined, [
          SettingTile(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Text('背景', style: TextStyle(fontSize: 14)),
                    const Spacer(),
                    Text(
                        _bgSet
                            ? '自定义图片'
                            : BackgroundPreset.labels[bgIndex],
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    for (var i = 0;
                        i < BackgroundPreset.colors.length;
                        i++)
                      Expanded(
                        child: GlassTap(
                          onTap: () async {
                            final hadImage = _bgSet;
                            setState(() {
                              _s.background = i;
                              _bgSet = false;
                            });
                            await _save();
                            if (hadImage) {
                              await TaskManager.instance.clearBackground();
                            }
                          },
                          child: NoGlass.colorSwatch(
                            color: BackgroundPreset.colors[i],
                            selected: !_bgSet && _s.background == i,
                            selectedBorder: scheme.primary,
                            unselectedBorder: scheme.outlineVariant,
                            margin: EdgeInsets.only(
                                right: i == BackgroundPreset.colors.length - 1
                                    ? 0
                                    : 6),
                            child: !_bgSet && _s.background == i
                                ? Icon(Icons.check,
                                    size: 16, color: scheme.onPrimary)
                                : null,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    GlassButton(
                      onPressed: _pickBgImage,
                      icon: Icons.image_outlined,
                      label: _bgSet ? '更换图片' : '选择图片',
                      fontSize: 13,
                    ),
                    if (_bgSet)
                      GlassButton(
                        onPressed: () async {
                          try {
                            await runWithGlassLoading(
                              context,
                              () => TaskManager.instance.clearBackground(),
                              label: '正在清除背景图',
                            );
                          } catch (_) {
                            // 清除失败也恢复 UI，不卡加载框
                          }
                          // 无论清除结果如何都立即刷新背景（含清除竞态兜底）
                          TaskManager.instance.notifyBackgroundChanged();
                          if (mounted) setState(() => _bgSet = false);
                        },
                        label: '清除图片',
                        fontSize: 13,
                      ),
                  ],
                ),
              ],
            ),
          ),
          SettingRow(
            title: '玻璃取色',
            subtitle: '关闭：黑白玻璃底色；开启：使用背景图固定主色渲染',
            trailing: GlassSwitch(
              value: _s.glassColorPick,
              onChanged: (v) {
                setState(() => _s.glassColorPick = v);
                _save();
              },
            ),
          ),
          SettingTile(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Text('液态玻璃强度', style: TextStyle(fontSize: 14)),
                    const Spacer(),
                    Text('${_s.glassEffect}',
                        style: Theme.of(context).textTheme.bodySmall),
                  ],
                ),
                const SizedBox(height: 2),
                Text('控制磨砂模糊强度（0~100，默认 20），不改变玻璃透明度',
                    style: Theme.of(context).textTheme.bodySmall),
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 7),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                    activeTrackColor: scheme.primary,
                    inactiveTrackColor:
                        scheme.onSurface.withValues(alpha: .18),
                    thumbColor: scheme.primary,
                    overlayColor: scheme.primary.withValues(alpha: .15),
                  ),
                  child: Slider(
                    value: _s.glassEffect.clamp(0, 100).toDouble(),
                    min: 0,
                    max: 100,
                    divisions: 20,
                    label: '${_s.glassEffect}',
                    onChanged: (v) {
                      final value = v.round();
                      setState(() => _s.glassEffect = value);
                      glassEffectPreview.value = value;
                    },
                    onChangeEnd: (v) {
                      final value = v.round();
                      setState(() => _s.glassEffect = value);
                      glassEffectPreview.value = value;
                      _save();
                    },
                  ),
                ),
              ],
            ),
          ),
        ]),
        _section(context, '媒体库', Icons.photo_library_outlined, [
          SettingRow(
            title: '多列显示列数',
            subtitle: '2~5 列',
            trailing: NumberStepper(
              value: _s.mediaLibraryColumns.clamp(2, 5),
              min: 2,
              max: 5,
              onChanged: (v) {
                setState(() => _s.mediaLibraryColumns = v);
                _save();
              },
            ),
          ),
          SettingRow(
            title: '网格列数',
            subtitle: '2~8 列',
            trailing: NumberStepper(
              value: _s.mediaImageColumns,
              min: 2,
              max: 8,
              onChanged: (v) {
                setState(() => _s.mediaImageColumns = v);
                _save();
              },
            ),
          ),
          SettingRow(
            title: '网格图片完整显示',
            subtitle: '开启=完整显示，关闭=裁切填满',
            trailing: GlassSwitch(
              value: _s.mediaImageFitComplete,
              onChanged: (v) {
                setState(() => _s.mediaImageFitComplete = v);
                _save();
              },
            ),
          ),
          SettingRow(
            title: '全屏图片预览条',
            subtitle: '全屏查看时显示底部缩略图',
            trailing: GlassSwitch(
              value: _s.mediaPreviewStrip,
              onChanged: (v) {
                setState(() => _s.mediaPreviewStrip = v);
                _save();
              },
            ),
          ),
        ]),
        _section(context, '通用', Icons.tune_outlined, [
          SettingRow(
            title: '默认打开平台',
            trailing: CompositedTransformTarget(
              link: _defaultPlatPopup.link,
              child: GlassButton(
                key: _defaultPlatButtonKey,
                onPressed: _toggleDefaultPlatPopup,
                minimumSize: const Size(0, kGlassButtonCompactHeight),
                padding: const EdgeInsets.symmetric(
                    horizontal: kGlassButtonCompactPadding),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PlatformBadge(
                        plat: PlatformUI.byId(_s.defaultPlatform), size: 16),
                    const SizedBox(width: 6),
                    Text(PlatformUI.byId(_s.defaultPlatform).label,
                        style: const TextStyle(fontSize: 13)),
                    Icon(
                        _defaultPlatPopup.isOpen
                            ? Icons.close
                            : Icons.arrow_drop_down,
                        size: 18),
                  ],
                ),
              ),
            ),
          ),
          SettingRow(
            title: '下载进度按钮显示待下载数量',
            trailing: GlassSwitch(
              value: _s.showPendingBadge,
              onChanged: (v) {
                setState(() => _s.showPendingBadge = v);
                _save();
              },
            ),
          ),
          SettingRow(
            title: '全局返回按钮',
            subtitle: '所有平台显示悬浮返回按钮，可长按拖动调整位置',
            trailing: GlassSwitch(
              value: _s.globalBackButton,
              onChanged: (v) {
                setState(() => _s.globalBackButton = v);
                _save();
              },
            ),
          ),
          if (_s.globalBackX >= 0 || _s.globalBackY >= 0)
            SettingRow(
              title: '返回按钮位置',
              subtitle: '已自定义位置',
              trailing: GlassButton(
                onPressed: () {
                  setState(() {
                    _s.globalBackX = -1;
                    _s.globalBackY = -1;
                  });
                  _save();
                },
                label: '重置',
                fontSize: 13,
                minimumSize: const Size(0, kGlassButtonCompactHeight),
                padding: const EdgeInsets.symmetric(
                    horizontal: kGlassButtonCompactPadding),
              ),
            ),
        ]),
        _section(context, '保活', Icons.power_settings_new_outlined, [
          ValueListenableBuilder<bool>(
            valueListenable: TaskManager.instance.foregroundKeepAlive,
            builder: (context, fgOn, _) => ValueListenableBuilder<bool>(
              valueListenable: TaskManager.instance.blackout,
              builder: (context, blackout, _) {
                final supported =
                    TaskManager.instance.foregroundKeepAliveSupported;
                return SettingRow(
                  title: '前台保活',
                  subtitle: '保持应用前台活跃，阻止系统自动息屏\n$_foregroundStatus',
                  trailing: supported
                      ? GlassSwitch(
                          value: fgOn,
                          onChanged: _toggleForegroundKeepAlive,
                        )
                      : const SizedBox.shrink(),
                );
              },
            ),
          ),
          SettingRow(
            title: '后台保活',
            subtitle: 'Android 通过前台服务与电池优化白名单持续运行\n$_backgroundStatus',
            trailing: TaskManager.instance.keepAliveSupported
                ? GlassSwitch(
                    value: _s.backgroundKeepAlive,
                    onChanged: _keepAliveBusy ? null : _toggleKeepAlive,
                  )
                : const SizedBox.shrink(),
          ),
        ]),
        _section(context, '存储', Icons.folder_outlined, [
          SettingTile(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('输出目录', style: TextStyle(fontSize: 14)),
                const SizedBox(height: 6),
                SelectableText(
                  TaskManager.instance.outputRoot,
                  style: const TextStyle(fontSize: 13),
                ),
              ],
            ),
          ),
        ]),
        _section(context, '关于', Icons.info_outline, [
          SettingRow(
            title: '作者',
            subtitle: 'npznnz',
            trailing: const SizedBox.shrink(),
          ),
          SettingRow(
            title: 'GitHub',
            subtitle: 'github.com/naipingzai/Flutter_MediaDownloader',
            trailing: const SizedBox.shrink(),
          ),
          SettingRow(
            title: '免责声明',
            subtitle: '仅供个人学习与研究使用，请勿用于商业用途'
                '或侵犯他人权益的行为。下载内容版权归原作者所有。',
            trailing: const SizedBox.shrink(),
          ),
        ]),
      ],
      ),
    );
  }

  Widget _section(BuildContext context, String title, IconData icon,
      List<Widget> children) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: GlassSurface(
              shape: GlassShape.pill,
              padding: const EdgeInsets.symmetric(
                  horizontal: kGlassChipPadding, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: scheme.primary),
                  const SizedBox(width: 6),
                  Text(title,
                      style: const TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
        CardBox(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          ),
        ),
      ],
    ));
  }


  void _toggleDefaultPlatPopup() {
    final scheme = Theme.of(context).colorScheme;
    _defaultPlatPopup.toggle(
      context,
      anchorContext: _defaultPlatButtonKey.currentContext,
      estimatedSize: const Size(220, 240),
      panelBuilder: (context) => Material(
        type: MaterialType.transparency,
        child: GlassSurface(
          shape: GlassShape.panel,
          padding: const EdgeInsets.all(6),
          child: SizedBox(
            width: 220,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final p in PlatformUI.all)
                  GlassTap(
                    onTap: () {
                      setState(() => _s.defaultPlatform = p.id);
                      _save();
                      _defaultPlatPopup.close();
                    },
                    child: Builder(
                      builder: (_) {
                        final selected = _s.defaultPlatform == p.id;
                        final row = Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          child: Row(
                            children: [
                              PlatformBadge(plat: p, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(p.label,
                                    style: const TextStyle(fontSize: 14)),
                              ),
                              if (selected)
                                Icon(Icons.check,
                                    size: 16, color: scheme.primary),
                            ],
                          ),
                        );
                        if (!selected) return row;
                        return GlassSurface(
                          shape: GlassShape.inner,
                          tintColor: scheme.primary,
                          blur: false,
                          child: row,
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

}

