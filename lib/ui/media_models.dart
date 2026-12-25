import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/models.dart';

final ValueNotifier<int> mediaRescanRequest = ValueNotifier(0);

final ValueNotifier<String?> mediaAuthorJumpRequest = ValueNotifier(null);

class FeedReturnSnapshot {
  static List<MediaEntry>? entries;
  static int index = 0;
  static void clear() => entries = null;
  static bool get pending => entries != null;
}

class MediaEntry {
  MediaEntry(this.history, this.images, this.videos, this.audios)
      : authorName = history.author,
        authorId = '',
        authorSecUid = '',
        authorAvatar = '',
        desc = '',
        createTime = '',
        comments = [];

  final HistoryItem history;
  final List<File> images;
  final List<File> videos;
  final List<File> audios;
  String authorName;
  String authorId; // 作者 ID（info.json author.id）
  String authorSecUid; // 抖音作者 sec_uid（可空）
  String authorAvatar; // 头像文件路径（可空）
  String desc; // 动态描述
  String createTime;
  String shareUrl = ''; // 作品链接（info.json share_url，可按平台兜底构造）
  List<Comment> comments; // 作品目录下 comments.jsonl（可空）

  String get title => history.title.isEmpty ? history.workId : history.title;
  String get dir => history.outputDir;

  File? get cover {
    if (images.isNotEmpty) return images.first;
    if (authorAvatar.isNotEmpty) {
      final f = File(authorAvatar);
      if (f.existsSync()) return f;
    }
    return null;
  }
  int get total => images.length + videos.length + audios.length;

  String get workUrl {
    if (shareUrl.isNotEmpty) return shareUrl;
    final id = history.workId;
    if (id.isEmpty) return '';
    return switch (history.platform) {
      PlatformId.douyin => 'https://www.douyin.com/video/$id',
      PlatformId.bilibili => 'https://www.bilibili.com/video/$id',
      PlatformId.xiaohongshu => 'https://www.xiaohongshu.com/explore/$id',
      _ => '',
    };
  }

  String get authorUrl {
    if (authorSecUid.isNotEmpty) {
      return 'https://www.douyin.com/user/$authorSecUid';
    }
    if (authorId.isEmpty) return '';
    return switch (history.platform) {
      PlatformId.bilibili => 'https://space.bilibili.com/$authorId',
      PlatformId.xiaohongshu =>
        'https://www.xiaohongshu.com/user/profile/$authorId',
      PlatformId.weibo => 'https://weibo.com/u/$authorId',
      _ => '',
    };
  }
}
