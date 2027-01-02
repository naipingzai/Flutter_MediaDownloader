import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../core/task_manager.dart';
import '../page_nav.dart';
import '../popups/account_card.dart';
import '../platforms.dart';
import '../glass/glass_components.dart';
import '../ui_utils.dart';
import '../no_glass/no_glass_components.dart';
import '../popups/anchored_popup.dart';
import '../popups/platform_select.dart';
import '../popups/toast.dart';

class FuncView extends StatefulWidget {
  const FuncView({
    super.key,
    required this.plat,
    this.onPlatformChanged,
    this.onOpenSettings,
  });

  final PlatformUI plat;

  final ValueChanged<String>? onPlatformChanged;

  final VoidCallback? onOpenSettings;

  @override
  State<FuncView> createState() => _FuncViewState();
}

class _FuncViewState extends State<FuncView> {
  final _input = TextEditingController();
  final _scrollCtrl = ScrollController();
  bool _extracting = false;
  final _platformPopup = AnchoredPopup();

  late final _accountPopup = AnchoredPopup(onDismiss: _resolveAccountAvatar);
  final _platformBtnKey = GlobalKey();
  final _accountBtnKey = GlobalKey();
  String _accountAvatar = '';
  int _mode = 0;
  final Map<int, List<Work>> _resultsByMode = {};
  final Set<int> _parsingModes = {};
  final Set<int> _cancelModes = {};
  final Map<int, int> _parsedCountByMode = {};
  int _lastParseTick = 0;
  bool get _parsing => _parsingModes.contains(_mode);

  PlatformUI get _plat => widget.plat;
  Settings get _settings => TaskManager.instance.settings;
  List<Work> get _feed => _resultsByMode[_mode] ?? const [];

  @override
  void initState() {
    super.initState();
    _input.addListener(() {
      if (mounted) setState(() {});
    });
    pageTopNotifier.addListener(_onTopRequest);
    _resolveAccountAvatar();
  }

  void _onTopRequest() {
    if (pageTopNotifier.page == Dest.home) {
      scrollControllerToTop(_scrollCtrl);
    }
  }

  Future<void> _resolveAccountAvatar() async {
    final platformId = _plat.id;
    final cookie = await TaskManager.instance.cookieForAsync(platformId);
    if (!mounted || platformId != _plat.id) return;
    if (cookie.isEmpty) {
      setState(() => _accountAvatar = '');
      return;
    }
    final avatar = await TaskManager.instance.accountAvatar(platformId, cookie);
    if (mounted && platformId == _plat.id) {
      setState(() => _accountAvatar = avatar);
    }
  }

  @override
  void didUpdateWidget(covariant FuncView old) {
    super.didUpdateWidget(old);
    if (old.plat.id != _plat.id) {
      _input.clear();
      _mode = 0;
      _resultsByMode.clear();
      _parsingModes.clear();
      _cancelModes.clear();
      _accountAvatar = '';
      _resolveAccountAvatar();
    }
  }

  @override
  void dispose() {
    pageTopNotifier.removeListener(_onTopRequest);
    _scrollCtrl.dispose();
    _input.dispose();
    _platformPopup.dispose();
    _accountPopup.dispose();
    super.dispose();
  }

  Future<void> _enterBlackout() async {
    final ok = await TaskManager.instance.enterBlackout();
    if (!ok && mounted) {
      showToast(context, '当前平台不支持前台保活');
    }
  }

  void _togglePlatformPopup() {
    _accountPopup.close();
    _platformPopup.toggle(
      context,
      anchorContext: _platformBtnKey.currentContext,
      estimatedSize: const Size(180, 220),
      panelBuilder: (context) => PlatformSelectPanel(
        currentId: _plat.id,
        onSelected: (id) {
          widget.onPlatformChanged?.call(id);
          _platformPopup.close();
        },
      ),
    );
  }

  void _toggleAccountPopup() {
    _platformPopup.close();
    _accountPopup.toggle(
      context,
      anchorContext: _accountBtnKey.currentContext,
      estimatedSize: const Size(250, 520),
      panelBuilder: (context) => AccountPopupCard(
        plat: _plat,
        onDismiss: () => _accountPopup.close(),
        maxHeight: MediaQuery.sizeOf(context).height - 16,
      ),
    );
  }

  Future<void> _saveSettings() =>
      TaskManager.instance.updateSettings(_settings);

  Widget? _modeConfigRow() {
    final scheme = Theme.of(context).colorScheme;
    if (_plat.liveMode == _mode) {
      return Row(
        children: [
          Icon(Icons.timelapse, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('录制时长（0 = 手动停止）', style: TextStyle(fontSize: 13)),
          ),
          NumberStepper(
            value: _settings.douyinLiveDuration,
            max: 7200,
            step: 60,
            onChanged: (v) {
              setState(() => _settings.douyinLiveDuration = v);
              _saveSettings();
            },
          ),
        ],
      );
    }
    if (_plat.pageLimit) {
      return Row(
        children: [
          Icon(Icons.menu_book, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 6),
          const Expanded(
            child: Text('最大翻页（0 = 不限，上限 50）', style: TextStyle(fontSize: 13)),
          ),
          NumberStepper(
            value: _settings.weiboMaxPages,
            max: 50,
            onChanged: (v) {
              setState(() => _settings.weiboMaxPages = v);
              _saveSettings();
            },
          ),
        ],
      );
    }
    return null;
  }

  Future<void> _extractAuthorLink() async {
    if (_extracting) return;
    final text = _input.text.trim();
    if (text.isEmpty) {
      await showInfoDialog(context,
          content: '请先粘贴作品链接');
      return;
    }
    setState(() => _extracting = true);
    try {
      final cookie = await TaskManager.instance.cookieForAsync(_plat.id);
      final link = await TaskManager.instance.extractAuthorLink(
        platform: _plat.id,
        input: text,
        cookie: cookie,
      );
      if (!mounted) return;
      _showAuthorLinkResult(link);
    } catch (err) {
      if (!mounted) return;
      await showInfoDialog(context,
          content: err.toString());
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  void _showAuthorLinkResult(String link) {
    showGlassDialog<void>(
      context,
      builder: (context) {
        return GlassDialogFrame(
          title: '作者链接',
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText(
                link,
                style: const TextStyle(
                    fontSize: 13, height: 1.45, fontFamily: 'monospace'),
              ),
            ],
          ),
          actions: [
            GlassButton(
              onPressed: () => Navigator.pop(context),
              label: '关闭',
              fontSize: 13,
            ),
            GlassButton(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: link));
                showToast(context, '已复制到剪贴板');
              },
              icon: Icons.copy,
              label: '复制',
              fontSize: 13,
              accent: Theme.of(context).colorScheme.primary,
            ),
          ],
        );
      },
    );
  }

  bool _downloadAllBusy = false;

  Future<void> _downloadAll() async {
    if (_downloadAllBusy) return; // 防重复点击重复入队
    final works = List<Work>.from(_feed);
    if (works.isEmpty) return;
    _downloadAllBusy = true;
    try {
      await runWithGlassLoading(
        context,
        () => TaskManager.instance.addItemsManually(_plat.id, works),
        label: '正在加入下载队列',
      );
      if (!mounted) return;
      setState(() => _resultsByMode.remove(_mode));
      showToast(context, '已将 ${works.length} 条动态全部送入下载进度（底部「下载进度」查看）');
    } catch (e) {
      if (mounted) {
        await showInfoDialog(context, content: '加入下载队列失败：$e');
      }
    } finally {
      _downloadAllBusy = false;
    }
  }

  Future<void> _parseInput() async {
    final platformId = _plat.id;
    final modeAtStart = _mode;
    final text = _input.text.trim();
    final cookie = await TaskManager.instance.cookieForAsync(platformId);
    if (!mounted) return;

    if (TaskManager.instance.isLiveMode(platformId, modeAtStart)) {
      if (text.isEmpty) {
        await showInfoDialog(context, content: '请先粘贴链接');
        return;
      }
      final webRid = await runWithGlassLoading(
        context,
        () => TaskManager.instance.resolveLiveId(
          platform: platformId,
          text: text,
          cookie: cookie,
        ),
        label: '正在识别直播间',
      );
      if (!mounted) return;
      if (webRid.isEmpty) {
        await showInfoDialog(context,
            content: '该链接不是直播间链接，请到「作品链接」模式下解析下载');
        return;
      }
      TaskManager.instance.submitLive(platformId, text);
      _input.clear();
      showToast(context, '直播录制已开始');
      return;
    }
    if (TaskManager.instance.looksLikeLive(platformId, text)) {
      await showInfoDialog(context,
          content: '识别到直播间链接，请切换到「直播间」模式录制');
      return;
    }

    _cancelModes.remove(modeAtStart);
    _parsingModes.add(modeAtStart);
    _parsedCountByMode[modeAtStart] = 0;
    if (mounted) {
      setState(() {});
    }
    final result = await TaskManager.instance.parsePreview(
      platform: platformId,
      mode: modeAtStart,
      rawInput: text,
      outputRoot: TaskManager.instance.outputRoot,
      cookie: cookie,
      settings: TaskManager.instance.settings,
      isCancelled: () => _cancelModes.contains(modeAtStart),
      onEmit: () {
        _parsedCountByMode[modeAtStart] =
            (_parsedCountByMode[modeAtStart] ?? 0) + 1;
        if (!mounted) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastParseTick < 120) return;
        _lastParseTick = now;
        setState(() {});
      },
    );
    _parsingModes.remove(modeAtStart);
    if (!mounted) return;
    setState(() {});
    if (_plat.id != platformId) {
      setState(() {});
      return;
    }
    final err = result.error;
    if (err == null) {
      setState(() => _resultsByMode[modeAtStart] = result.works);
      if (result.works.isEmpty && mounted) {
        await showInfoDialog(
          context,
          content: '未解析到动态内容',
          autoClose: const Duration(seconds: 3),
        );
      }
      return;
    }
    if (result.works.isNotEmpty) {
      setState(() => _resultsByMode[modeAtStart] = result.works);
    }
    final cancelled = err is MediaDlException && err.message == '已取消';
    if (!mounted) return;
    await showInfoDialog(
      context,
      content: cancelled
          ? (result.works.isEmpty ? '已停止' : '已停止（保留已解析内容）')
          : err.toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final configRow = _modeConfigRow();
    return Scaffold(
      backgroundColor: Colors.transparent,
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        title: CompositedTransformTarget(
          link: _platformPopup.link,
          child: Tooltip(
            message: '切换平台',
            child: GlassTap(
              key: _platformBtnKey,
              onTap: _togglePlatformPopup,
              child: GlassTitle(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    PlatformBadge(plat: _plat, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      _plat.label,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _platformPopup.isOpen
                          ? Icons.close
                          : Icons.arrow_drop_down,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: GlassToolbar(
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: TaskManager.instance.foregroundKeepAlive,
                  builder: (context, active, _) => CompactIconButton(
                    icon: Icons.bedtime_outlined,
                    tooltip: '前台保活（息屏显示）',
                    glass: false,
                    color: active ? scheme.primary : null,
                    onPressed: _enterBlackout,
                  ),
                ),
                CompositedTransformTarget(
                  link: _accountPopup.link,
                  child: CompactIconButton(
                    key: _accountBtnKey,
                    onPressed: _toggleAccountPopup,
                    tooltip: '账号',
                    glass: false,
                    icon: Icons.account_circle_outlined,
                    child: _accountAvatar.isNotEmpty
                        ? ClipOval(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: Image.network(
                                _accountAvatar,
                                fit: BoxFit.cover,
                                headers: TaskManager.instance.avatarHeaders(_plat.id),
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.account_circle_outlined,
                                  size: 22,
                                ),
                              ),
                            ),
                          )
                        : null,
                  ),
                ),
                CompactIconButton(
                  icon: Icons.settings_outlined,
                  tooltip: '设置',
                  glass: false,
                  onPressed: widget.onOpenSettings,
                ),
              ],
            ),
          ),
        ],
      ),

      body: BackdropGroup(
        child: ListView.builder(
        controller: _scrollCtrl,
        padding: EdgeInsets.fromLTRB(
            kPageMargin,
            kToolbarHeight + PageInset.topOf(context) + 16,
            kPageMargin,
            16 + DockSpace.of(context)),
        itemCount: _feed.length + 1,
        itemBuilder: (context, index) {
          if (index > 0) {
            return _DynamicCard(platform: _plat.id, work: _feed[index - 1]);
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 0,
                children: [
                  for (var i = 0; i < _plat.modes.length; i++)
                    _modeChip(_plat, i),
                ],
              ),
              const SizedBox(height: 10),
              CardBox(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    GlassSurface(
                      shape: GlassShape.inner,
                      blur: false,
                      child: TextField(
                        controller: _input,
                        style: const TextStyle(fontSize: 14),
                        maxLines: _plat.searchMode == _mode ? 2 : 4,
                        minLines: _plat.searchMode == _mode ? 1 : 2,
                        contextMenuBuilder: (_, __) => const SizedBox.shrink(),
                        decoration: InputDecoration(
                          hintText: _plat.hint(_mode),
                          hintStyle: TextStyle(color: scheme.onSurfaceVariant),
                          contentPadding: const EdgeInsets.all(12),
                          border: InputBorder.none,
                          suffixIcon: _input.text.isEmpty
                              ? null
                              : CompactIconButton(
                                  icon: Icons.clear,
                                  tooltip: '清空',
                                  onPressed: () => _input.clear(),
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _parsing
                              ? GlassButton(
                                  onPressed: () =>
                                      setState(() => _cancelModes.add(_mode)),
                                  iconWidget: const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2),
                                  ),
                                  label: '停止',
                                  fontSize: 14,
                                  foregroundColor: scheme.error,
                                )
                              : GlassButton(
                                  onPressed: _parseInput,
                                  icon: Icons.travel_explore,
                                  label: _plat.parseButtonLabel(_mode),
                                  fontSize: 14,
                                  accent: scheme.primary,
                                ),
                        ),
                        if (_mode == 0) ...[
                          const SizedBox(width: 8),
                          Expanded(
                            child: GlassButton(
                              onPressed:
                                  _extracting ? null : _extractAuthorLink,
                              iconWidget: _extracting
                                  ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(
                                          strokeWidth: 2),
                                    )
                                  : const Icon(Icons.person_search, size: 18),
                              label: '提取作者链接',
                              fontSize: 13,
                            ),
                          ),
                        ] else if (_feed.length > 1) ...[
                          const SizedBox(width: 8),
                          Tooltip(
                            message: '下载全部',
                            child: GlassButton(
                              onPressed: _downloadAll,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: kGlassButtonCompactPadding),
                              minimumSize:
                                  const Size(0, kGlassButtonCompactHeight),
                              icon: Icons.download,
                              label: '全部 ${_feed.length}',
                              fontSize: 12,
                              accent: scheme.primary,
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (_parsing)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          '已解析 ${_parsedCountByMode[_mode] ?? 0} 个',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (configRow != null) ...[
                      const SizedBox(height: 8),
                      configRow,
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (_mode == 0 && _feed.length > 1)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: GlassSurface(
                    shape: GlassShape.inner,
                    tintColor: scheme.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.fact_check, size: 16, color: scheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '解析到 ${_feed.length} 条动态',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: scheme.primary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 8),
                        GlassButton(
                          onPressed: _downloadAll,
                          padding: const EdgeInsets.symmetric(
                              horizontal: kGlassButtonCompactPadding),
                          minimumSize: const Size(0, kGlassButtonCompactHeight),
                          icon: Icons.download,
                          label: '下载全部',
                          fontSize: 12,
                          accent: scheme.primary,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      ),
    );
  }

  Widget _modeChip(PlatformUI plat, int index) {
    final isSel = _mode == index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: GlassChip(
        label: plat.modes[index],
        selected: isSel,
        onTap: () => setState(() {
          _mode = index;
          _input.clear();
        }),
      ),
    );
  }
}

class _DynamicCard extends StatelessWidget {
  const _DynamicCard({required this.platform, required this.work});

  final String platform;
  final Work work;

  @override
  Widget build(BuildContext context) {
    final w = work;
    final stats = [
      if (w.duration > 0) '${w.duration}s',
      '赞 ${w.digg}',
      '评 ${w.comment}',
      if (w.view > 0) '播 ${w.view}',
    ].join(' · ');
    final meta =
        '${w.author.name.isEmpty ? "未知作者" : w.author.name}'
        '${stats.isEmpty ? "" : " · $stats"}'
        '${w.medias.isEmpty ? "" : " · ${w.medias.length} 个媒体"}';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: CardBox(
        height: 64,
        padding: const EdgeInsets.all(8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 52,
                height: 38,
                child: w.cover.isNotEmpty
                    ? Image.network(
                        w.cover,
                        fit: BoxFit.cover,
                        cacheWidth: 128,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => _coverFallback(context),
                      )
                    : w.author.avatar.isNotEmpty
                        ? Image.network(
                            w.author.avatar,
                            fit: BoxFit.cover,
                            cacheWidth: 128,
                            gaplessPlayback: true,
                            errorBuilder: (_, __, ___) =>
                                _coverFallback(context),
                          )
                        : _coverFallback(context),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    w.title.isEmpty ? w.workId : w.title,
                    style: const TextStyle(fontSize: 13, height: 1.2),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    meta,
                    style: Theme.of(context).textTheme.bodySmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            CompactIconButton(
              onPressed: () async {
                try {
                  TaskManager.instance.addItemManually(platform, w);
                  showToast(context, '已加入下载进度');
                } catch (e) {
                  await showInfoDialog(context,
                      content: e.toString());
                }
              },
              icon: Icons.download,
              tooltip: '下载',
            ),
          ],
        ),
      ),
    );
  }

  Widget _coverFallback(BuildContext context) {
    return NoGlass.placeholder(
      context,
      icon: Icons.theaters,
      iconSize: 20,
      radius: 0,
    );
  }
}
