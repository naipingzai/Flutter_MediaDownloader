import 'package:flutter/material.dart';

import '../core/models.dart';

class PlatformUI {
  final String id;
  final String label;
  final String badge; // 徽标文字（1 个汉字/字母）
  final Color color; // 徽标底色
  final List<String> modes;
  final List<String> hints; // 与 modes 一一对应
  final List<String> parseButtons; // 与 modes 一一对应：功能页解析按钮文案
  final int? liveMode; // 直播间模式索引
  final int? searchMode; // 关键词搜索模式索引
  final bool pageLimit; // 显示最大翻页配置

  const PlatformUI({
    required this.id,
    required this.label,
    required this.badge,
    required this.color,
    required this.modes,
    required this.hints,
    required this.parseButtons,
    this.liveMode,
    this.searchMode,
    this.pageLimit = false,
  });

  String hint(int mode) => mode < hints.length ? hints[mode] : hints.first;

  String parseButtonLabel(int mode) =>
      mode < parseButtons.length ? parseButtons[mode] : '解析显示动态';

  static const douyin = PlatformUI(
    id: PlatformId.douyin,
    label: '抖音',
    badge: '抖',
    color: Color(0xFF26A69A),
    modes: ['作品链接', '作者全部作品', '直播间', '关键词搜索'],
    hints: ['作品链接', '作者主页链接', '直播间链接', '关键词'],
    parseButtons: ['解析显示动态', '解析作者动态', '送入录制', '搜索显示动态'],
    liveMode: 2,
    searchMode: 3,
  );

  static const bilibili = PlatformUI(
    id: PlatformId.bilibili,
    label: 'B站',
    badge: 'B',
    color: Color(0xFF42A5F5),
    modes: ['单个视频', 'UP主全部投稿', '收藏夹整夹'],
    hints: ['BV 号 / 视频链接', 'UP 主空间链接', '收藏夹链接'],
    parseButtons: ['解析显示动态', '解析UP主动态', '解析收藏夹'],
  );

  static const xiaohongshu = PlatformUI(
    id: PlatformId.xiaohongshu,
    label: '小红书',
    badge: '红',
    color: Color(0xFFE53935),
    modes: ['笔记链接', '作者全部笔记'],
    hints: ['笔记链接', '作者主页链接'],
    parseButtons: ['解析显示动态', '解析作者动态'],
  );

  static const weibo = PlatformUI(
    id: PlatformId.weibo,
    label: '微博',
    badge: '微',
    color: Color(0xFFEF6C00),
    modes: ['单条微博', '用户相册'],
    hints: ['微博链接', 'UID / 昵称 / 主页链接'],
    parseButtons: ['解析微博内容', '解析主页动态'],
    pageLimit: true,
  );

  static const hongguo = PlatformUI(
    id: PlatformId.hongguo,
    label: '短剧',
    badge: '剧',
    color: Color(0xFF8E24AA),
    modes: ['整部短剧'],
    hints: ['分享链接'],
    parseButtons: ['解析显示动态'],
  );

  static const hls = PlatformUI(
    id: PlatformId.hls,
    label: 'HLS',
    badge: 'H',
    color: Color(0xFF546E7A),
    modes: ['m3u8/直链'],
    hints: ['m3u8 / 媒体直链'],
    parseButtons: ['解析显示动态'],
  );

  static const all = [bilibili, douyin, xiaohongshu, weibo, hongguo, hls];

  static PlatformUI byId(String id) =>
      all.firstWhere((p) => p.id == id, orElse: () => hls);
}
