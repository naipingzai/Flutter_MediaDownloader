import 'package:flutter/material.dart';

import '../../core/task_manager.dart';
import '../platforms.dart';
import '../glass/glass_components.dart';
import '../no_glass/no_glass_components.dart';
import 'toast.dart';

class AccountPopupCard extends StatefulWidget {
  const AccountPopupCard({
    super.key,
    required this.plat,
    required this.onDismiss,
    this.maxHeight = 520,
  });

  final PlatformUI plat;
  final VoidCallback onDismiss;
  final double maxHeight; // 卡片最大高度（窗口过小时内部滚动）

  @override
  State<AccountPopupCard> createState() => _AccountPopupCardState();
}

class _AccountPopupCardState extends State<AccountPopupCard> {
  bool _loading = false;
  bool _hasCookie = false;
  bool _editing = false;
  final _cookieCtrl = TextEditingController();
  String _name = '';
  String _id = '';
  String _face = '';
  String _error = '';

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void dispose() {
    _cookieCtrl.dispose();
    super.dispose();
  }

  Future<void> _resolve() async {
    if (!mounted) return;
    final cookie = await TaskManager.instance.cookieForAsync(widget.plat.id);
    if (!mounted) return;
    setState(() {
      _hasCookie = cookie.isNotEmpty;
      _loading = cookie.isNotEmpty;
      _name = '';
      _id = '';
      _face = '';
      _error = '';
    });
    if (cookie.isEmpty) return;
    final info =
        await TaskManager.instance.accountInfo(widget.plat.id, cookie);
    if (!mounted) return;
    setState(() {
      _name = info.name;
      _id = info.id;
      _face = info.avatar;
      _error = info.error;
      _loading = false;
    });
  }

  Future<void> _saveCookieInline() async {
    final result = _cookieCtrl.text;
    if (result.trim().isEmpty) {
      if (!mounted) return;
      await showInfoDialog(context,
          content: '内容为空，Cookie 未保存');
      return;
    }
    final check = await runWithGlassLoading(
      context,
      () async {
        await TaskManager.instance.saveCookie(widget.plat.id, result);
        return TaskManager.instance.cookieForAsync(widget.plat.id);
      },
      label: '正在保存 Cookie',
    );
    if (!mounted) return;
    TaskManager.instance.logEvent(
      'COOKIE',
      'saved [${widget.plat.id}] len=${check.length}',
    );
    showToast(
      context,
      check.isNotEmpty
          ? '${widget.plat.label} Cookie 已保存（${check.length} 字符）'
          : '${widget.plat.label} Cookie 保存失败，请重试',
    );
    setState(() => _editing = false);
    _resolve();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      type: MaterialType.transparency,
      child: GlassSurface(
        shape: GlassShape.panel,
        padding: const EdgeInsets.all(14),
        child: SizedBox(
          width: 250,
          child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    PlatformBadge(plat: widget.plat, size: 20),
                    const SizedBox(width: 8),
                    Text(
                      '${widget.plat.label} 账号',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    CompactIconButton(
                      icon: Icons.close,
                      tooltip: '关闭',
                      onPressed: widget.onDismiss,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_loading && !_editing)
                  const Center(
                    child: GlassLoadingBox(label: '解析账号数据...'),
                  )
                else if (_editing) ...[
                  Text(
                    '粘贴 ${widget.plat.label} 的 Cookie：',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  GlassSurface(
                    shape: GlassShape.inner,
                    blur: false,
                    child: TextField(
                      controller: _cookieCtrl,
                      maxLines: 6,
                      style: const TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                      ),
                      contextMenuBuilder: (_, __) => const SizedBox.shrink(),
                      decoration: InputDecoration(
                        hintText: '浏览器 F12 → Network → 请求头 Cookie 整行',
                        hintStyle: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurfaceVariant,
                        ),
                        contentPadding: const EdgeInsets.all(10),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: GlassButton(
                          onPressed: _saveCookieInline,
                          label: '保存',
                          fontSize: 12,
                          minimumSize: const Size(0, kGlassButtonCompactHeight),
                          padding: const EdgeInsets.symmetric(
                              horizontal: kGlassButtonCompactPadding),
                          accent: scheme.primary,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: GlassButton(
                          onPressed: () => setState(() => _editing = false),
                          label: '取消',
                          fontSize: 12,
                          minimumSize: const Size(0, kGlassButtonCompactHeight),
                          padding: const EdgeInsets.symmetric(
                              horizontal: kGlassButtonCompactPadding),
                        ),
                      ),
                    ],
                  ),
                ] else if (!_hasCookie) ...[
                  Text(
                    '未设置 Cookie',
                    style: TextStyle(fontSize: 12, color: scheme.outline),
                  ),
                  const SizedBox(height: 8),
                  GlassButton(
                    onPressed: () async {
                      _cookieCtrl.text =
                          await TaskManager.instance.cookieForAsync(widget.plat.id);
                      if (!mounted) return;
                      setState(() => _editing = true);
                    },
                    label: '设置 Cookie',
                    fontSize: 12,
                    minimumSize: const Size(0, kGlassButtonCompactHeight),
                  ),
                ] else ...[
                  Row(
                    children: [
                      ClipOval(
                        child: SizedBox(
                          width: 36,
                          height: 36,
                          child: _face.isNotEmpty
                              ? Image.network(
                                  _face,
                                  fit: BoxFit.cover,
                                  headers: TaskManager.instance.avatarHeaders(widget.plat.id),
                                  errorBuilder: (_, __, ___) => PlatformBadge(
                                    plat: widget.plat,
                                    size: 36,
                                  ),
                                )
                              : PlatformBadge(plat: widget.plat, size: 36),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _name.isNotEmpty ? _name : '已登录',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (_id.isNotEmpty)
                              Text(
                                'ID $_id',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        _error,
                        style: TextStyle(fontSize: 11, color: scheme.error),
                      ),
                    ),
                  const SizedBox(height: 8),
                  GlassButton(
                    onPressed: () async {
                      _cookieCtrl.text =
                          await TaskManager.instance.cookieForAsync(widget.plat.id);
                      if (!mounted) return;
                      setState(() => _editing = true);
                    },
                    label: '编辑 Cookie',
                    fontSize: 12,
                    minimumSize: const Size(0, kGlassButtonCompactHeight),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
