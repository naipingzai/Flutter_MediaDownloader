import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/http_client.dart';
import '../../core/models.dart';
import '../../core/native/mediadl.dart';
import '../../core/platforms_douyin_bili.dart';
import '../../core/storage.dart';
import '../platforms.dart';
import '../widgets.dart';
import 'toast.dart';

Map<String, String> avatarHeadersFor(String platform) {
  switch (platform) {
    case PlatformId.douyin:
      return {'user-agent': UA.dy, 'referer': 'https://www.douyin.com/'};
    case PlatformId.bilibili:
      return {'referer': 'https://www.bilibili.com/'};
    default:
      return const {};
  }
}

Future<String> fetchAccountAvatar({
  required String platform,
  required HttpClientWrapper http,
  required String cookie,
}) async {
  if (cookie.isEmpty) return '';
  try {
    switch (platform) {
      case PlatformId.douyin:
        final author = await DouyinPlatform.fetchSelfAuthor(
          http,
          cookie,
          UA.dy,
          'https://www.douyin.com/?recommend=1',
          null,
        );
        return author.avatar;
      case PlatformId.bilibili:
        final r = await http.getText(
          'https://api.bilibili.com/x/web-interface/nav',
          ua: UA.bili,
          referer: 'https://www.bilibili.com/',
          cookie: cookie,
          retries: 1,
        );
        if (!r.ok) return '';
        final root = (jsonDecode(r.body) as Map).cast<String, dynamic>();
        final data = (root['data'] as Map?)?.cast<String, dynamic>();
        return data?['face'] as String? ?? '';
      default:
        return '';
    }
  } catch (_) {
    return '';
  }
}

class AccountPopupCard extends StatefulWidget {
  const AccountPopupCard({
    super.key,
    required this.plat,
    required this.http,
    required this.onDismiss,
    this.maxHeight = 520,
  });

  final PlatformUI plat;
  final HttpClientWrapper http;
  final VoidCallback onDismiss;
  final double maxHeight; // 卡片最大高度（窗口过小时内部滚动）

  @override
  State<AccountPopupCard> createState() => _AccountPopupCardState();
}

class _AccountPopupCardState extends State<AccountPopupCard> {
  bool _loading = false;
  bool _hasCookie = false;
  bool _editing = false; // 弹层内嵌 Cookie 编辑态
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
    final cookie = Storage.instance.loadCookies()[widget.plat.id] ?? '';
    setState(() {
      _hasCookie = cookie.isNotEmpty;
      _loading = cookie.isNotEmpty;
      _name = '';
      _id = '';
      _face = '';
      _error = '';
    });
    if (cookie.isEmpty) return;
    try {
      switch (widget.plat.id) {
        case PlatformId.bilibili:
          final r = await widget.http.getText(
            'https://api.bilibili.com/x/web-interface/nav',
            ua: UA.bili,
            referer: 'https://www.bilibili.com/',
            cookie: cookie,
            retries: 2,
          );
          if (!mounted) return;
          if (r.ok) {
            final root = (jsonDecode(r.body) as Map).cast<String, dynamic>();
            final apiCode = (root['code'] as num?)?.toInt();
            final data = (root['data'] as Map?)?.cast<String, dynamic>();
            final isLogin = data?['isLogin'];
            final loggedIn =
                isLogin == true || (isLogin is num && isLogin.toInt() == 1);
            if (data != null && loggedIn) {
              setState(() {
                _name = data['uname'] as String? ?? '';
                _id =
                    (data['mid'] as num?)?.toString() ??
                    data['mid']?.toString() ??
                    '';
                _face = data['face'] as String? ?? '';
                _loading = false;
              });
              return;
            }
            setState(() {
              _error = switch (apiCode) {
                -101 => 'Cookie 未登录或已失效，请重新复制',
                -412 || -352 => '接口风控拦截（$apiCode），Cookie 本身可能有效',
                _ =>
                  '校验未通过（code ${apiCode ?? '?'}）：'
                      '${root['message'] ?? ''}',
              };
              _loading = false;
            });
            return;
          }
          setState(() {
            _error =
                '网络请求失败 HTTP=${r.code}${r.error.isEmpty ? "" : "（${r.error}）"}，'
                '检查网络/代理后重试';
            _loading = false;
          });
          return;
        case PlatformId.douyin:
          final author = await DouyinPlatform.fetchSelfAuthor(
            widget.http,
            cookie,
            UA.dy,
            'https://www.douyin.com/?recommend=1',
            null,
          );
          if (!mounted) return;
          setState(() {
            _name = author.name;
            _id = author.id;
            _face = author.avatar;
            _loading = false;
          });
          return;
        case PlatformId.weibo:
          final mid =
              RegExp(r'DedeUserID=(\d+)').firstMatch(cookie)?.group(1) ?? '';
          if (mid.isNotEmpty) {
            final r = await widget.http.getText(
              'https://weibo.com/ajax/profile/info?uid=$mid',
              ua: UA.wbpc,
              referer: 'https://weibo.com/',
              cookie: cookie,
              retries: 1,
            );
            if (!mounted) return;
            if (r.ok) {
              final core = MediaDlCore.instance;
              setState(() {
                _name = core.jsonGet(r.body, 'data.user.screen_name');
                _face = core.jsonGet(r.body, 'data.user.avatar_large');
                if (_face.isEmpty) {
                  _face = core.jsonGet(r.body, 'data.user.profile_image_url');
                }
                _loading = false;
              });
              return;
            }
          }
          final id = _idFromCookie(widget.plat.id, cookie);
          if (!mounted) return;
          setState(() {
            _id = id;
            _loading = false;
          });
          return;
        default:
          break;
      }
      final id = _idFromCookie(widget.plat.id, cookie);
      if (!mounted) return;
      setState(() {
        _id = id;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  String _idFromCookie(String platform, String cookie) {
    final keys = switch (platform) {
      PlatformId.bilibili => ['DedeUserID'],
      PlatformId.douyin => ['uid_tt', 'uid_tt_ss', 'MONITOR_WEB_ID'],
      PlatformId.xiaohongshu => ['customer-sso-sso-id', 'xsecappid'],
      PlatformId.weibo => ['SUP', 'SUB'],
      _ => <String>[],
    };
    for (final k in keys) {
      final m = RegExp('${RegExp.escape(k)}=([^;]+)').firstMatch(cookie);
      if (m != null) return m.group(1)!;
    }
    return '';
  }

  Future<void> _saveCookieInline() async {
    final result = _cookieCtrl.text;
    if (result.trim().isEmpty) {
      if (!mounted) return;
      showToast(context, '内容为空，Cookie 未保存');
      return;
    }
    await Storage.instance.saveCookie(widget.plat.id, result);
    final check = Storage.instance.loadCookies()[widget.plat.id] ?? '';
    if (!mounted) return;
    Storage.instance.log(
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
      color: popupSurface(context),
      borderRadius: BorderRadius.circular(kRadiusCard),
      elevation: 6,
      child: Container(
        width: 250,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(kRadiusCard),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Container(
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
                    InkWell(
                      onTap: widget.onDismiss,
                      child: const Icon(
                        Icons.close,
                        size: 16,
                        color: Colors.grey,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (_loading && !_editing)
                  const Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 10),
                      Text('解析账号数据...', style: TextStyle(fontSize: 12)),
                    ],
                  )
                else if (_editing) ...[
                  Text(
                    '粘贴 ${widget.plat.label} 的 Cookie：',
                    style: const TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _cookieCtrl,
                    maxLines: 6,
                    style: const TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                    ),
                    decoration: InputDecoration(
                      hintText: '浏览器 F12 → Network → 请求头 Cookie 整行',
                      hintStyle: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                      contentPadding: const EdgeInsets.all(8),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton(
                          onPressed: _saveCookieInline,
                          child: const Text(
                            '保存',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => setState(() => _editing = false),
                          child: const Text(
                            '取消',
                            style: TextStyle(fontSize: 12),
                          ),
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
                  OutlinedButton(
                    onPressed: () async {
                      _cookieCtrl.text =
                          Storage.instance.loadCookies()[widget.plat.id] ?? '';
                      setState(() => _editing = true);
                    },
                    child: const Text(
                      '设置 Cookie',
                      style: TextStyle(fontSize: 12),
                    ),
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
                                  headers: avatarHeadersFor(widget.plat.id),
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
                  OutlinedButton(
                    onPressed: () async {
                      _cookieCtrl.text =
                          Storage.instance.loadCookies()[widget.plat.id] ?? '';
                      setState(() => _editing = true);
                    },
                    child: const Text(
                      '编辑 Cookie',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
