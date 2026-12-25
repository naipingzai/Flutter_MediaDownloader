import 'package:flutter/material.dart';

import '../core/models.dart';

class PlatformUI {
  final String id;
  final String label;
  final String badge; // 徽标文字（1 个汉字/字母）
  final Color color; // 徽标底色
  final List<String> modes;
  final List<String> hints; // 与 modes 一一对应
  final List<String> buttons; // 与 modes 一一对应的按钮文案（下载进度语义）
  final List<String> parseButtons; // 与 modes 一一对应：功能页解析按钮文案
  final String? cookieNote; // 非空：平台页显示 Cookie 提示

  const PlatformUI({
    required this.id,
    required this.label,
    required this.badge,
    required this.color,
    required this.modes,
    required this.hints,
    required this.buttons,
    required this.parseButtons,
    this.cookieNote,
  });

  String hint(int mode) => mode < hints.length ? hints[mode] : hints.first;

  String buttonLabel(int mode) =>
      mode < buttons.length ? buttons[mode] : buttons.first;

  String parseButtonLabel(int mode) =>
      mode < parseButtons.length ? parseButtons[mode] : '解析显示动态';

  static const douyin = PlatformUI(
    id: PlatformId.douyin,
    label: '抖音',
    badge: '抖',
    color: Color(0xFF26A69A),
    cookieNote: '详情/作者/评论接口需要登录 Cookie',
    modes: ['作品链接', '作者全部作品', '直播间', '关键词搜索'],
    hints: [
      '每行一个作品链接或分享文案',
      '每行一个作者主页链接 douyin.com/user/...\n留空 = 解析 Cookie 账号自己的全部作品',
      '每行一个直播间链接或直播分享文案\n非直播链接不下载（请用「作品链接」模式）',
      '输入关键词，每行一个',
    ],
    buttons: ['开始下载', '下载作者全集', '开始录制', '搜索并下载'],
    parseButtons: ['解析显示动态', '解析作者动态', '送入录制', '搜索显示动态'],
  );

  static const bilibili = PlatformUI(
    id: PlatformId.bilibili,
    label: 'B站',
    badge: 'B',
    color: Color(0xFF42A5F5),
    cookieNote: '未登录画质受限，大会员内容需 Cookie',
    modes: ['单个视频', 'UP主全部投稿', '收藏夹整夹'],
    hints: [
      '每行一个 BV 号、视频链接或 b23.tv 短链',
      '每行一个空间链接（space.bilibili.com/数字）',
      '收藏夹链接（ml 开头 / media_id=）\n留空直接解析 = 自己的全部收藏夹',
    ],
    buttons: ['开始下载', '下载UP主全集', '下载收藏夹'],
    parseButtons: ['解析显示动态', '解析UP主动态', '解析收藏夹'],
  );

  static const xiaohongshu = PlatformUI(
    id: PlatformId.xiaohongshu,
    label: '小红书',
    badge: '红',
    color: Color(0xFFE53935),
    cookieNote: '部分笔记需登录 Cookie 才可访问',
    modes: ['笔记链接', '作者全部笔记'],
    hints: [
      '每行一个笔记链接',
      '每行一个作者主页链接 /user/profile/...',
    ],
    buttons: ['开始下载', '下载作者全集'],
    parseButtons: ['解析显示动态', '解析作者动态'],
  );

  static const weibo = PlatformUI(
    id: PlatformId.weibo,
    label: '微博',
    badge: '微',
    color: Color(0xFFEF6C00),
    cookieNote: '缺少 Cookie 易触发反爬（418/432）',
    modes: ['单条微博', '用户相册'],
    hints: [
      '每行一个微博链接（weibo.com/uid/mid 或 status 链接）',
      '每行一个 UID、昵称或主页链接（需登录 Cookie）',
    ],
    buttons: ['下载微博', '下载用户相册'],
    parseButtons: ['解析微博内容', '解析主页动态'],
  );

  static const hongguo = PlatformUI(
    id: PlatformId.hongguo,
    label: '短剧',
    badge: '剧',
    color: Color(0xFF8E24AA),
    cookieNote: '正片/受限剧集建议登录 Cookie',
    modes: ['整部短剧'],
    hints: ['每行一个分享链接（红果 / ReelShort / DramaBox）'],
    buttons: ['下载整部短剧'],
    parseButtons: ['解析显示动态'],
  );

  static const hls = PlatformUI(
    id: PlatformId.hls,
    label: 'HLS',
    badge: 'H',
    color: Color(0xFF546E7A),
    modes: ['m3u8/直链'],
    hints: ['每行一个 m3u8 播放列表或媒体直链'],
    buttons: ['开始下载'],
    parseButtons: ['解析显示动态'],
  );

  static const all = [bilibili, douyin, xiaohongshu, weibo, hongguo, hls];

  static PlatformUI byId(String id) =>
      all.firstWhere((p) => p.id == id, orElse: () => hls);
}

class PlatformBadge extends StatelessWidget {
  const PlatformBadge({super.key, required this.plat, this.size = 24});

  final PlatformUI plat;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: plat.color,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      alignment: Alignment.center,
      child: Text(
        plat.badge,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.52,
          fontWeight: FontWeight.w700,
          height: 1.0,
        ),
      ),
    );
  }
}
