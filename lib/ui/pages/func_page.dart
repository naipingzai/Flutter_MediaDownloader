import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_platform.dart';
import '../../core/engines.dart';
import '../../core/models.dart';
import '../../core/native/mediadl.dart';
import '../../core/platforms_douyin_bili.dart';
import '../../core/platforms_other.dart';
import '../../core/storage.dart';
import '../../core/task_manager.dart';
import '../popups/account_card.dart';
import '../platforms.dart';
import '../widgets.dart';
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
  bool _extracting = false; // 提取作者链接中
  final _platformPopup = AnchoredPopup();

  late final _accountPopup = AnchoredPopup(onDismiss: _resolveAccountAvatar);
  final _platformBtnKey = GlobalKey();
  final _accountBtnKey = GlobalKey();
  String _accountAvatar = ''; // 当前平台账号头像（解析到则显示）
  int _mode = 0;
  final Map<int, List<Work>> _resultsByMode = {};
  final Map<int, String> _errorsByMode = {};
  final Set<int> _parsingModes = {}; // 正在解析的模式
  final Set<int> _cancelModes = {}; // 请求停止的模式
  final Map<int, int> _parsedCountByMode = {}; // 各模式本次已解析数量
  bool get _parsing => _parsingModes.contains(_mode);

  PlatformUI get _plat => widget.plat;
  Settings get _settings => TaskManager.instance.settings;
  List<Work> get _feed => _resultsByMode[_mode] ?? const [];
  String get _error => _errorsByMode[_mode] ?? '';

  @override
  void initState() {
    super.initState();
    _input.addListener(() {
      if (mounted) setState(() {}); // 刷新清空按钮显隐
    });
    _resolveAccountAvatar();
  }

  Future<void> _resolveAccountAvatar() async {
    final cookie = Storage.instance.loadCookies()[_plat.id] ?? '';
    if (cookie.isEmpty) {
      if (mounted) setState(() => _accountAvatar = '');
      return;
    }
    final avatar = await fetchAccountAvatar(
      platform: _plat.id,
      http: TaskManager.instance.http,
      cookie: cookie,
    );
    if (mounted) setState(() => _accountAvatar = avatar);
  }

  @override
  void didUpdateWidget(covariant FuncView old) {
    super.didUpdateWidget(old);
    if (old.plat.id != _plat.id) {
      _input.clear();
      _mode = 0;
      _resultsByMode.clear();
      _errorsByMode.clear();
      _parsingModes.clear();
      _cancelModes.clear();
      _accountAvatar = '';
      _resolveAccountAvatar(); // 切换平台刷新头像
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _platformPopup.dispose();
    _accountPopup.dispose();
    super.dispose();
  }

  Future<void> _openOutputDir() async {
    final dir = TaskManager.instance.settings.outputDir.isEmpty
        ? '${Storage.instance.rootDir}/output'
        : TaskManager.instance.settings.outputDir;
    final ok = await revealInFileManager(dir);
    if (!ok && mounted) {
      showToast(context, '未找到可用的文件管理器');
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
        http: TaskManager.instance.http,
        onDismiss: () => _accountPopup.close(),
        maxHeight: MediaQuery.sizeOf(context).height - 16,
      ),
    );
  }

  Future<void> _saveSettings() =>
      TaskManager.instance.updateSettings(_settings);

  Widget? _modeConfigRow() {
    final scheme = Theme.of(context).colorScheme;
    if (_plat.id == PlatformId.douyin && _mode == 2) {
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
    if (_plat.id == PlatformId.weibo) {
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

  static const _platformReferers = {
    PlatformId.douyin: 'https://www.douyin.com/?recommend=1',
    PlatformId.bilibili: 'https://www.bilibili.com/',
    PlatformId.xiaohongshu: 'https://www.xiaohongshu.com/',
  };

  Future<void> _extractAuthorLink() async {
    if (_extracting) return;
    final core = MediaDlCore.instance;
    final url = core.extractUrl(_input.text);
    if (url.isEmpty) {
      showToast(context, '请先粘贴作品链接');
      return;
    }
    setState(() => _extracting = true);
    try {
      final cookie = TaskManager.instance.cookieFor(_plat.id);
      final http = TaskManager.instance.http;
      final referer = _platformReferers[_plat.id];
      if (referer == null) {
        throw MediaDlException('该平台暂不支持提取作者链接');
      }
      final ua = switch (_plat.id) {
        PlatformId.douyin => UA.dy,
        PlatformId.bilibili => UA.bili,
        PlatformId.xiaohongshu => UA.xhs,
        _ => UA.dy,
      };
      final ctx = _PreviewCtx(() => false);
      final finalUrl = await http.resolveRedirect(url, ua: ua, cookie: cookie);
      String? authorLink;
      switch (_plat.id) {
        case PlatformId.douyin:
          if (finalUrl.contains('/user/') &&
              core.dyExtractSecUid(finalUrl).isNotEmpty) {
            authorLink =
                'https://www.douyin.com/user/${core.dyExtractSecUid(finalUrl)}';
            break;
          }
          var workId = core.dyExtractAwemeId(finalUrl);
          if (workId.isEmpty) workId = core.dyExtractAwemeId(_input.text);
          if (workId.isEmpty) {
            throw MediaDlException('无法从链接中识别作品 ID 或作者链接');
          }
          final work = await DouyinPlatform.fetchDetail(
            http,
            workId,
            cookie,
            ua,
            referer,
            ctx,
          );
          if (work.author.secUid.isEmpty) {
            throw MediaDlException('未获取到作者 sec_user_id');
          }
          authorLink = 'https://www.douyin.com/user/${work.author.secUid}';
        case PlatformId.bilibili:
          var mid = core.biliExtractMid(finalUrl);
          if (mid.isEmpty) mid = core.biliExtractMid(_input.text);
          if (mid.isNotEmpty) {
            authorLink = 'https://space.bilibili.com/$mid';
            break;
          }
          var bvid = core.biliExtractBvid(finalUrl);
          if (bvid.isEmpty) bvid = core.biliExtractBvid(_input.text);
          if (bvid.isEmpty) {
            throw MediaDlException('无法从链接中识别 BV 号或作者 UID');
          }
          final work = await BiliPlatform.fetchView(
            http,
            bvid,
            cookie,
            ua,
            referer,
            ctx,
          );
          if (work.author.id.isEmpty) {
            throw MediaDlException('未获取到作者 UID');
          }
          authorLink = 'https://space.bilibili.com/${work.author.id}';
        case PlatformId.xiaohongshu:
          if (finalUrl.contains('/user/profile/')) {
            final uid = core.xhsExtractUserId(finalUrl);
            if (uid.isNotEmpty) {
              authorLink = 'https://www.xiaohongshu.com/user/profile/$uid';
              break;
            }
          }
          var noteId = core.xhsExtractNoteId(finalUrl);
          if (noteId.isEmpty) noteId = core.xhsExtractNoteId(_input.text);
          if (noteId.isEmpty) {
            throw MediaDlException('无法从链接中识别笔记 ID 或作者链接');
          }
          final work = await XhsPlatform.fetchNote(
            http: http,
            noteId: noteId,
            cookie: cookie,
            ua: ua,
            referer: referer,
          );
          if (work.author.id.isEmpty) {
            throw MediaDlException('未获取到作者 ID');
          }
          authorLink =
              'https://www.xiaohongshu.com/user/profile/${work.author.id}';
        case PlatformId.weibo:
          final wm = RegExp(r'weibo\.com/(\d{6,})/')
              .firstMatch(finalUrl);
          if (wm == null) {
            throw MediaDlException('无法从链接中识别作者 UID');
          }
          authorLink = 'https://weibo.com/u/${wm.group(1)}';
        default:
          throw MediaDlException('该平台暂不支持提取作者链接');
      }
      if (!mounted) return;
      _showAuthorLinkResult(authorLink);
    } catch (err) {
      if (!mounted) return;
      showToast(context, '提取失败：$err');
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }

  void _showAuthorLinkResult(String link) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          constraints: const BoxConstraints(minWidth: 320, maxWidth: 400),
          insetPadding: const EdgeInsets.symmetric(horizontal: 40, vertical: 24),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(kRadiusCard)),
          titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
          contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          title: const Text('作者链接',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 40)),
                    child: const Text('关闭', style: TextStyle(fontSize: 13)),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: link));
                      showToast(context, '已复制到剪贴板');
                    },
                    style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40)),
                    icon: const Icon(Icons.copy, size: 16),
                    label: const Text('复制', style: TextStyle(fontSize: 13)),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _downloadAll() {
    for (final w in _feed) {
      TaskManager.instance.addItemManually(_plat.id, w);
    }
    showToast(context, '已将 ${_feed.length} 条动态全部送入下载进度（底部「下载进度」查看）');
  }

  Future<void> _parseInput() async {
    final platformId = _plat.id; // 解析结果只属于发起时的平台
    final modeAtStart = _mode; // 结果只写入发起时的功能模式
    var text = _input.text.trim();
    if (_plat.id == PlatformId.bilibili && _mode == 2 && text.isEmpty) {
      text = 'fav:mine';
    }
    if (_plat.id == PlatformId.douyin && _mode == 1 && text.isEmpty) {
      text = 'self';
    }
    if (_plat.id == PlatformId.bilibili && _mode == 1 && text.isEmpty) {
      final cookie = Storage.instance.loadCookies()[PlatformId.bilibili] ?? '';
      final mid =
          RegExp(r'DedeUserID=(\d+)').firstMatch(cookie)?.group(1) ?? '';
      if (mid.isEmpty) {
        showToast(context, '未设置 B 站 Cookie，无法解析自己的投稿（点右上角「账号」按钮设置）');
        return;
      }
      text = mid;
    }
    if (text.isEmpty) {
      showToast(context, '请先粘贴链接');
      return;
    }
    final core = MediaDlCore.instance;
    if (_plat.id == PlatformId.douyin && _mode == 2) {
      var webRid = core.dyExtractWebRid(text);
      if (webRid.isEmpty) {
        final url = core.extractUrl(text);
        if (url.isNotEmpty) {
          try {
            final finalUrl = await TaskManager.instance.http.resolveRedirect(
              url,
              ua: UA.dy,
              cookie: TaskManager.instance.cookieFor(_plat.id),
            );
            webRid = core.dyExtractWebRid(finalUrl);
          } catch (_) {}
        }
      }
      if (webRid.isEmpty) {
        showToast(context, '该链接不是直播间链接，请到「作品链接」模式下解析下载');
        return;
      }
      TaskManager.instance.submitLive(_plat.id, text);
      _input.clear();
      showToast(context, '直播间已送入下载进度开始录制');
      return;
    }
    if (_plat.id == PlatformId.douyin &&
        core.dyExtractWebRid(text).isNotEmpty) {
      showToast(context, '识别到直播间链接，请切换到「直播间」模式录制');
      return;
    }
    _cancelModes.remove(modeAtStart);
    _parsingModes.add(modeAtStart);
    _parsedCountByMode[modeAtStart] = 0;
    _errorsByMode.remove(modeAtStart);
    if (mounted) {
      setState(() {});
    }
    final ctx = _PreviewCtx(
      () => _cancelModes.contains(modeAtStart),
      onEmit: () {
        if (mounted) {
          setState(
            () => _parsedCountByMode[modeAtStart] =
                (_parsedCountByMode[modeAtStart] ?? 0) + 1,
          );
        }
      },
    );
    try {
      final cookie = TaskManager.instance.cookieFor(_plat.id);
      final http = TaskManager.instance.http;
      final settings = TaskManager.instance.settings;
      final outputRoot = settings.outputDir.isEmpty
          ? '${Storage.instance.rootDir}/output'
          : settings.outputDir;
      final hls = HlsEngine(
        http,
        segmentsConcurrency: settings.hlsSegmentsConcurrency,
      );

      if (_plat.id == PlatformId.douyin && _mode == 1) {
        var secUid = core.dyExtractSecUid(text);
        if (secUid.isEmpty) {
          final url = core.extractUrl(text);
          if (url.isNotEmpty) {
            ctx.log('展开作者链接...');
            final finalUrl = await http.resolveRedirect(
              url,
              ua: UA.dy,
              cookie: cookie,
            );
            ctx.log('重定向到: $finalUrl');
            secUid = core.dyExtractSecUid(finalUrl);
          }
        }
        if (secUid.isEmpty && text == 'self') {
          final self = await DouyinPlatform.fetchSelfAuthor(
            http,
            cookie,
            UA.dy,
            'https://www.douyin.com/?recommend=1',
            null,
          );
          secUid = self.secUid;
          if (!mounted) return;
          showToast(context, '已解析 Cookie 账号：${self.name}');
        }
        if (secUid.isEmpty) {
          throw MediaDlException('无法提取作者 sec_user_id（留空可解析 Cookie 账号自己的作品）');
        }
        ctx.works.addAll(
          await DouyinPlatform.fetchAuthorWorks(
            http: http,
            secUid: secUid,
            cookie: cookie,
            ua: UA.dy,
            referer: 'https://www.douyin.com/?recommend=1',
            maxPages: 20,
          ),
        );
      } else if (_plat.id == PlatformId.douyin && _mode == 3) {
        final kw = text.contains('http') ? core.extractUrl(text) : text;
        ctx.works.addAll(
          await DouyinPlatform.searchWorks(
            http: http,
            keyword: kw,
            cookie: cookie,
            ua: UA.dy,
          ),
        );
      } else if (_plat.id == PlatformId.bilibili && _mode == 1) {
        final mid = core.biliExtractMid(text);
        if (mid.isEmpty) {
          throw MediaDlException('无法提取 UP 主 mid');
        }
        ctx.works.addAll(
          await BiliPlatform.fetchSpaceWorks(
            http: http,
            mid: mid,
            cookie: cookie,
            limit: 50,
          ),
        );
      } else {
        switch (_plat.id) {
          case PlatformId.douyin:
            await DouyinPlatform.run(
              http: http,
              hls: hls,
              outputRoot: outputRoot,
              rawInput: text,
              cookie: cookie,
              settings: settings,
              ctx: ctx,
            );
          case PlatformId.bilibili:
            await BiliPlatform.run(
              http: http,
              outputRoot: outputRoot,
              rawInput: text,
              cookie: cookie,
              settings: settings,
              ctx: ctx,
            );
          case PlatformId.xiaohongshu:
            await XhsPlatform.run(
              http: http,
              outputRoot: outputRoot,
              rawInput: text,
              cookie: cookie,
              settings: settings,
              ctx: ctx,
            );
          case PlatformId.weibo:
            await WeiboPlatform.run(
              http: http,
              outputRoot: outputRoot,
              rawInput: text,
              mode: _mode,
              cookie: cookie,
              settings: settings,
              ctx: ctx,
            );
          case PlatformId.hongguo:
            await HongguoPlatform.run(
              http: http,
              hls: hls,
              outputRoot: outputRoot,
              rawInput: text,
              cookie: cookie,
              settings: settings,
              ctx: ctx,
            );
          case PlatformId.hls:
            await HlsPlatform.run(
              http: http,
              hls: hls,
              outputRoot: outputRoot,
              rawInput: text,
              cookie: cookie,
              ctx: ctx,
            );
        }
      }
      _parsingModes.remove(modeAtStart);
      if (!mounted || _plat.id != platformId) {
        if (mounted) {
          setState(() {});
        }
        return;
      }
      setState(() {
        _resultsByMode[modeAtStart] = ctx.works;
        _errorsByMode[modeAtStart] = ctx.works.isEmpty ? '未解析到动态内容' : '';
      });
    } catch (err) {
      _parsingModes.remove(modeAtStart);
      final cancelled = err is MediaDlException && err.message == '已取消';
      if (!mounted) return;
      if (_plat.id != platformId) {
        setState(() {});
        return;
      }
      setState(() {
        final partial = ctx.works;
        if (partial.isNotEmpty) {
          _resultsByMode[modeAtStart] = partial;
        }
        _errorsByMode[modeAtStart] = cancelled
            ? (partial.isEmpty ? '已停止' : '已停止（保留已解析内容）')
            : err.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final configRow = _modeConfigRow();
    return Scaffold(
      backgroundColor: Colors.transparent,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        automaticallyImplyLeading: false,
        centerTitle: false,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            PlatformBadge(plat: _plat, size: 22),
            const SizedBox(width: 10),
            Text(
              _plat.label,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: CompositedTransformTarget(
              link: _platformPopup.link,
              child: OutlinedButton.icon(
                key: _platformBtnKey,
                onPressed: _togglePlatformPopup,
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  minimumSize: const Size(0, 34),
                  side: BorderSide(color: scheme.outlineVariant),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(kRadiusButton),
                  ),
                ),
                icon: Icon(
                  _platformPopup.isOpen ? Icons.close : Icons.change_circle_outlined,
                  size: 16,
                ),
                label: Text(
                  _plat.label,
                  style: const TextStyle(fontSize: 12),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: CompositedTransformTarget(
              link: _accountPopup.link,
              child: CompactIconButton(
                key: _accountBtnKey,
                onPressed: _toggleAccountPopup,
                tooltip: '账号',
                icon: Icons.account_circle_outlined,
                child: _accountAvatar.isNotEmpty
                    ? ClipOval(
                        child: SizedBox(
                          width: 22,
                          height: 22,
                          child: Image.network(
                            _accountAvatar,
                            fit: BoxFit.cover,
                            headers: avatarHeadersFor(_plat.id),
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
          ),
          CompactIconButton(
            icon: Icons.folder_open,
            tooltip: '打开下载目录',
            onPressed: _openOutputDir,
          ),
          CompactIconButton(
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onPressed: widget.onOpenSettings,
          ),
        ],
      ),

      body: ListView(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + DockSpace.of(context)),
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 0,
            children: [
              for (var i = 0; i < _plat.modes.length; i++) _modeChip(_plat, i),
            ],
          ),
          const SizedBox(height: 10),
          CardBox(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _input,
                  style: const TextStyle(fontSize: 14),
                  maxLines: _mode == 3 && _plat.id == PlatformId.douyin ? 2 : 4,
                  minLines: _mode == 3 && _plat.id == PlatformId.douyin ? 1 : 3,
                  decoration: InputDecoration(
                    hintText: _plat.hint(_mode),
                    hintStyle: TextStyle(color: scheme.onSurfaceVariant),
                    contentPadding: const EdgeInsets.all(12),
                    suffixIcon: _input.text.isEmpty
                        ? null
                        : IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.clear, size: 18),
                            tooltip: '清空',
                            onPressed: () => _input.clear(),
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                if (_parsing)
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _cancelModes.add(_mode)),
                    icon: const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    label: const Text('停止', style: TextStyle(fontSize: 14)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: scheme.error,
                    ),
                  )
                else
                  FilledButton.icon(
                    onPressed: _parseInput,
                    icon: const Icon(Icons.travel_explore, size: 18),
                    label: Text(_plat.parseButtonLabel(_mode)),
                  ),
                const SizedBox(height: 8),
                if (_mode == 0)
                  OutlinedButton.icon(
                    onPressed: _extracting ? null : _extractAuthorLink,
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(double.infinity, 40),
                      side: BorderSide(color: scheme.outlineVariant),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(kRadiusButton),
                      ),
                    ),
                    icon: _extracting
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.person_search, size: 18),
                    label: const Text('提取作者链接', style: TextStyle(fontSize: 14)),
                  ),
                if (_parsing)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '已解析 ${_parsedCountByMode[_mode] ?? 0} 个，点「停止」可中断并保留结果',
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
          if (_plat.cookieNote != null &&
              (Storage.instance.loadCookies()[_plat.id] ?? '').isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.info_outline, size: 14, color: scheme.outline),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      '${_plat.cookieNote}（点右上角「账号」按钮设置）',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          if (_error.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: SelectableText(
                _error,
                style: TextStyle(fontSize: 13, color: scheme.error),
              ),
            ),
          if (_feed.length > 1)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: kTapAlpha),
                  borderRadius: BorderRadius.circular(kRadiusButton),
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
                    FilledButton.tonalIcon(
                      onPressed: _downloadAll,
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 32),
                      ),
                      icon: const Icon(Icons.download, size: 16),
                      label: const Text('下载全部', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
              ),
            ),
          for (final w in _feed) _DynamicCard(platform: _plat.id, work: w),
          if (_feed.isEmpty && _error.isEmpty && !_parsing)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(
                child: Text('贴链接解析后，动态会显示在这里', style: TextStyle(fontSize: 14)),
              ),
            ),
        ],
      ),
    );
  }

  Widget _modeChip(PlatformUI plat, int index) {
    final scheme = Theme.of(context).colorScheme;
    final isSel = _mode == index;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: ChoiceChip(
        label: Text(plat.modes[index], style: const TextStyle(fontSize: 13)),
        selected: isSel,
        onSelected: (_) => setState(() {
          _mode = index;
          _input.clear();
        }),
        selectedColor: scheme.primary,
        labelStyle: TextStyle(
          color: isSel ? scheme.onPrimary : scheme.onSurface,
        ),
        showCheckmark: false,
        visualDensity: VisualDensity.compact,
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
      padding: const EdgeInsets.only(bottom: 10),
      child: CardBox(
        height: 76,
        padding: const EdgeInsets.all(10),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(kRadiusMedia),
              child: SizedBox(
                width: 64,
                height: 48,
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
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    w.title.isEmpty ? w.workId : w.title,
                    style: const TextStyle(fontSize: 14, height: 1.2),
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
              onPressed: () {
                TaskManager.instance.addItemManually(platform, w);
                showToast(context, '已送入下载进度（底部「下载进度」查看）');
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
    final scheme = Theme.of(context).colorScheme;
    return Container(
      color: scheme.surfaceContainerHighest,
      alignment: Alignment.center,
      child: Icon(Icons.theaters, size: 20, color: scheme.outline),
    );
  }
}

class _PreviewCtx implements TaskContext {
  _PreviewCtx(this.isCancelled, {this.onEmit});

  final bool Function() isCancelled;
  final void Function()? onEmit; // 每解析出一条回调一次（用于计数显示）
  final works = <Work>[];
  final logs = <String>[];

  @override
  void log(String msg) {
    logs.add(msg);
  }

  @override
  void progress(double v) {}

  @override
  void status(String msg) {}

  @override
  void transfer(int received, int total) {}

  @override
  bool get cancelled => isCancelled();

  @override
  void emit(Work work, {String kind = 'normal'}) {
    works.add(work);
    onEmit?.call();
  }
}
