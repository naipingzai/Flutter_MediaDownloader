import 'dart:convert';

class Media {
  final String url;
  final String type; // video / image / audio / dash_video / dash_audio
  final String ext; // mp4 / jpg / m4s ...
  final String quality;
  final int duration;

  const Media({
    required this.url,
    required this.type,
    required this.ext,
    this.quality = '',
    this.duration = 0,
  });

  factory Media.fromJson(Map<String, dynamic> j) => Media(
        url: j['url'] as String? ?? '',
        type: j['type'] as String? ?? 'video',
        ext: j['ext'] as String? ?? 'mp4',
        quality: j['quality'] as String? ?? '',
        duration: (j['duration'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'url': url,
        'type': type,
        'ext': ext,
        if (quality.isNotEmpty) 'quality': quality,
        if (duration > 0) 'duration': duration,
      };
}

class Author {
  final String id;
  final String secUid;
  final String name;
  final String avatar;
  final String signature;
  final int followers;
  final int following;
  final int likes;
  final int works;

  const Author({
    this.id = '',
    this.secUid = '',
    this.name = '',
    this.avatar = '',
    this.signature = '',
    this.followers = 0,
    this.following = 0,
    this.likes = 0,
    this.works = 0,
  });

  factory Author.fromJson(Map<String, dynamic> j) => Author(
        id: j['id'] as String? ?? '',
        secUid: j['sec_uid'] as String? ?? '',
        name: j['name'] as String? ?? '',
        avatar: j['avatar'] as String? ?? '',
        signature: j['signature'] as String? ?? '',
        followers: (j['followers'] as num?)?.toInt() ?? 0,
        following: (j['following'] as num?)?.toInt() ?? 0,
        likes: (j['likes'] as num?)?.toInt() ?? 0,
        works: (j['works'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        if (secUid.isNotEmpty) 'sec_uid': secUid,
        'name': name,
        if (avatar.isNotEmpty) 'avatar': avatar,
        if (signature.isNotEmpty) 'signature': signature,
        if (followers > 0) 'followers': followers,
      };
}

class Page {
  final String cid;
  final String part;
  const Page(this.cid, this.part);
}

class Work {
  final String workId;
  final String aid;
  final String cid;
  final String title;
  final String cover;
  final String shareUrl;
  final String mediaType; // video / images
  final String createTime;
  final String location;
  final int duration;
  final int digg;
  final int comment;
  final int view;
  final int share;
  final int collected;
  final int danmaku;
  final String desc;
  final Author author;
  final List<Media> medias;
  final List<Page> pages;
  final String groupTitle; // 合集/系列名（多P、合集分集共用分组目录）
  final int groupIndex; // 组内集序（从 1 起；0 = 未分组）

  const Work({
    this.workId = '',
    this.aid = '',
    this.cid = '',
    this.title = '',
    this.cover = '',
    this.shareUrl = '',
    this.mediaType = 'video',
    this.createTime = '',
    this.location = '',
    this.duration = 0,
    this.digg = 0,
    this.comment = 0,
    this.view = 0,
    this.share = 0,
    this.collected = 0,
    this.danmaku = 0,
    this.desc = '',
    this.author = const Author(),
    this.medias = const [],
    this.pages = const [],
    this.groupTitle = '',
    this.groupIndex = 0,
  });

  Map<String, dynamic> toJson() => {
        'work_id': workId,
        if (aid.isNotEmpty) 'aid': aid,
        if (cid.isNotEmpty) 'cid': cid,
        'title': title,
        if (cover.isNotEmpty) 'cover': cover,
        if (shareUrl.isNotEmpty) 'share_url': shareUrl,
        'media_type': mediaType,
        if (createTime.isNotEmpty) 'create_time': createTime,
        if (location.isNotEmpty) 'location': location,
        if (duration > 0) 'duration': duration,
        if (digg > 0) 'digg': digg,
        if (comment > 0) 'comment': comment,
        if (view > 0) 'view': view,
        if (share > 0) 'share': share,
        if (collected > 0) 'collected': collected,
        if (danmaku > 0) 'danmaku': danmaku,
        if (desc.isNotEmpty) 'desc': desc,
        'author': author.toJson(),
        'medias': [for (final m in medias) m.toJson()],
        'pages': [for (final p in pages) {'cid': p.cid, 'part': p.part}],
        if (groupTitle.isNotEmpty) 'group_title': groupTitle,
        if (groupIndex > 0) 'group_index': groupIndex,
      };

  factory Work.fromJson(Map<String, dynamic> j) => Work(
        workId: j['work_id'] as String? ?? '',
        aid: j['aid'] as String? ?? '',
        cid: j['cid'] as String? ?? '',
        title: j['title'] as String? ?? '',
        cover: j['cover'] as String? ?? '',
        shareUrl: j['share_url'] as String? ?? '',
        mediaType: j['media_type'] as String? ?? 'video',
        createTime: j['create_time'] as String? ?? '',
        location: j['location'] as String? ?? '',
        duration: (j['duration'] as num?)?.toInt() ?? 0,
        digg: (j['digg'] as num?)?.toInt() ?? 0,
        comment: (j['comment'] as num?)?.toInt() ?? 0,
        view: (j['view'] as num?)?.toInt() ?? 0,
        share: (j['share'] as num?)?.toInt() ?? 0,
        collected: (j['collected'] as num?)?.toInt() ?? 0,
        danmaku: (j['danmaku'] as num?)?.toInt() ?? 0,
        desc: j['desc'] as String? ?? '',
        author: Author.fromJson((j['author'] as Map?)?.cast<String, dynamic>() ?? {}),
        medias: ((j['medias'] as List?) ?? [])
            .whereType<Map>()
            .map((m) => Media.fromJson(m.cast<String, dynamic>()))
            .toList(),
        pages: ((j['pages'] as List?) ?? [])
            .whereType<Map>()
            .map((p) => Page(p['cid'] as String? ?? '', p['part'] as String? ?? ''))
            .toList(),
        groupTitle: j['group_title'] as String? ?? '',
        groupIndex: (j['group_index'] as num?)?.toInt() ?? 0,
      );

  Work copyWith(
      {String? groupTitle,
      int? groupIndex,
      List<Page>? pages,
      String? cid,
      String? title}) {
    return Work(
      workId: workId,
      aid: aid,
      cid: cid ?? this.cid,
      title: title ?? this.title,
      cover: cover,
      shareUrl: shareUrl,
      mediaType: mediaType,
      createTime: createTime,
      location: location,
      duration: duration,
      digg: digg,
      comment: comment,
      view: view,
      share: share,
      collected: collected,
      danmaku: danmaku,
      desc: desc,
      author: author,
      medias: medias,
      pages: pages ?? this.pages,
      groupTitle: groupTitle ?? this.groupTitle,
      groupIndex: groupIndex ?? this.groupIndex,
    );
  }

  static Work fromResultJson(String json) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    if (root['ok'] != 1) {
      throw MediaDlException(root['error'] as String? ?? '解析失败');
    }
    return Work.fromJson((root['work'] as Map).cast<String, dynamic>());
  }

  static List<Work> listFromResultJson(String json) {
    final root = jsonDecode(json) as Map<String, dynamic>;
    if (root['ok'] != 1) {
      throw MediaDlException(root['error'] as String? ?? '解析失败');
    }
    return ((root['works'] as List?) ?? [])
        .whereType<Map>()
        .map((w) => Work.fromJson(w.cast<String, dynamic>()))
        .toList();
  }
}

class Comment {
  final String userId;
  final String nickname;
  final String avatar;
  final String text;
  final int digg;

  const Comment(this.userId, this.nickname, this.avatar, this.text, this.digg);

  factory Comment.fromJson(Map<String, dynamic> j) => Comment(
        j['user_id'] as String? ?? '',
        j['nickname'] as String? ?? '',
        j['avatar'] as String? ?? '',
        j['text'] as String? ?? '',
        (j['digg'] as num?)?.toInt() ?? (j['like'] as num?)?.toInt() ?? 0,
      );
}

class MediaDlException implements Exception {
  final String message;
  MediaDlException(this.message);
  @override
  String toString() => message;
}

class HistoryItem {
  final String platform;
  final String workId;
  final String title;
  final String author;
  final String cover; // 作品封面 URL
  final String desc; // 作品描述
  final String outputDir; // 保存目录
  final List<String> files; // 保存的文件（相对 outputDir）
  final int finishedAt; // epoch ms
  final String note; // 附加说明（如"音视频未合并"）

  HistoryItem({
    required this.platform,
    required this.workId,
    required this.title,
    required this.author,
    this.cover = '',
    this.desc = '',
    required this.outputDir,
    required this.files,
    required this.finishedAt,
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'work_id': workId,
        'title': title,
        'author': author,
        if (cover.isNotEmpty) 'cover': cover,
        if (desc.isNotEmpty) 'desc': desc,
        'output_dir': outputDir,
        'files': files,
        'finished_at': finishedAt,
        'note': note,
      };

  factory HistoryItem.fromJson(Map<String, dynamic> j) => HistoryItem(
        platform: j['platform'] as String? ?? '',
        workId: j['work_id'] as String? ?? '',
        title: j['title'] as String? ?? '',
        author: j['author'] as String? ?? '',
        cover: j['cover'] as String? ?? '',
        desc: j['desc'] as String? ?? '',
        outputDir: j['output_dir'] as String? ?? '',
        files: ((j['files'] as List?) ?? []).cast<String>(),
        finishedAt: (j['finished_at'] as num?)?.toInt() ?? 0,
        note: j['note'] as String? ?? '',
      );
}

class Settings {
  int threads; // 并发下载线程
  int taskConcurrency; // 同时进行的任务数
  bool saveAvatar = true; // 保存作者头像
  int hlsSegmentsConcurrency; // HLS 分片并发
  bool saveComments = true; // 保存评论
  bool saveMeta = true; // 保存 info.json
  int douyinLiveDuration; // 抖音直播录制时长（秒，0=手动停止）；入口在功能页直播间模式
  int weiboMaxPages; // 微博每用户最大翻页（0=不限）；入口在功能页微博模式
  int background; // 背景色预设索引
  bool glassColorPick; // 玻璃取色开关：关闭=按背景明暗使用黑/白中性底色，开启=从玻璃后方内容取色
  int glassEffect; // 液态玻璃强度 0~100（模糊/填充/描边综合系数，默认 20）
  bool showPendingBadge; // 底部 dock「下载进度」是否显示待下载数量角标
  bool globalBackButton; // 全局悬浮返回按钮开关（全平台生效）
  double globalBackX; // 全局返回按钮自定义位置（0~1 归一化，-1=默认右下角）
  double globalBackY;
  String defaultPlatform; // 启动时功能页默认显示的平台 id（设置页「通用」可选）
  bool backgroundKeepAlive = false; // 后台保活开关（Android：前台服务 + 权限申请）
  bool foregroundKeepAlive = false; // 前台保活开关（全平台：阻止自动息屏）
  Map<String, Map<String, int>> platformConcurrency;
  int mediaImageColumns; // 详情页网格模式列数（2~8）
  bool mediaImageFitComplete; // 详情页网格图片完整显示（contain；关闭=裁切填满）
  int mediaLibraryColumns; // 媒体库多列显示列数（2~5）
  bool mediaPreviewStrip; // 全屏图片查看器底部预览条开关
  Map<String, List<String>> detailHiddenByPlatform;

  Settings({
    this.threads = 3,
    this.taskConcurrency = 2,
    this.saveAvatar = true,
    this.hlsSegmentsConcurrency = 8,
    this.saveComments = true,
    this.saveMeta = true,
    this.douyinLiveDuration = 0,
    this.weiboMaxPages = 0,
    this.background = 0,
    this.glassColorPick = false,
    this.glassEffect = 20,
    this.showPendingBadge = true,
    this.globalBackButton = true,
    this.globalBackX = -1,
    this.globalBackY = -1,
    this.defaultPlatform = PlatformId.bilibili,
    this.backgroundKeepAlive = false,
    this.foregroundKeepAlive = false,
    this.platformConcurrency = const {},
    this.mediaImageColumns = 3,
    this.mediaImageFitComplete = false,
    this.mediaLibraryColumns = 3,
    this.mediaPreviewStrip = true,
    Map<String, List<String>>? detailHiddenByPlatform,
  }) : detailHiddenByPlatform =
      detailHiddenByPlatform ?? <String, List<String>>{};

  bool detailHidden(String platform, String section) =>
      detailHiddenByPlatform[platform]?.contains(section) ?? false;

  void toggleDetailHidden(String platform, String section) {
    final list = detailHiddenByPlatform.putIfAbsent(platform, () => []);
    if (!list.remove(section)) list.add(section);
    if (list.isEmpty) detailHiddenByPlatform.remove(platform);
  }

  Map<String, dynamic> toJson() => {
        'threads': threads,
        'task_concurrency': taskConcurrency,
        'save_avatar': saveAvatar,
        'hls_segments_concurrency': hlsSegmentsConcurrency,
        'save_comments': saveComments,
        'save_meta': saveMeta,
        'douyin_live_duration': douyinLiveDuration,
        'weibo_max_pages': weiboMaxPages,
        'background': background,
        'glass_color_pick': glassColorPick,
        'glass_effect': glassEffect,
        'show_pending_badge': showPendingBadge,
        'global_back_button': globalBackButton,
        'global_back_x': globalBackX,
        'global_back_y': globalBackY,
        'default_platform': defaultPlatform,
        'background_keep_alive': backgroundKeepAlive,
        'foreground_keep_alive': foregroundKeepAlive,
        'platform_concurrency': {
          for (final e in platformConcurrency.entries) e.key: e.value,
        },
        'media_image_columns': mediaImageColumns,
        'media_image_fit_complete': mediaImageFitComplete,
        'media_library_columns': mediaLibraryColumns,
        'media_preview_strip': mediaPreviewStrip,
        'detail_hidden_by_platform': detailHiddenByPlatform,
      };

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        threads: (j['threads'] as num?)?.toInt() ?? 3,
        taskConcurrency: (j['task_concurrency'] as num?)?.toInt() ?? 2,
        saveAvatar: j['save_avatar'] as bool? ?? true,
        hlsSegmentsConcurrency:
            (j['hls_segments_concurrency'] as num?)?.toInt() ?? 8,
        saveComments: j['save_comments'] as bool? ?? true,
        saveMeta: j['save_meta'] as bool? ?? true,
        douyinLiveDuration: (j['douyin_live_duration'] as num?)?.toInt() ?? 0,
        weiboMaxPages: (j['weibo_max_pages'] as num?)?.toInt() ?? 0,
        background: (j['background'] as num?)?.toInt() ?? 0,
        glassColorPick: j['glass_color_pick'] as bool? ?? false,
        glassEffect:
            ((j['glass_effect'] as num?)?.toInt() ?? 20).clamp(0, 100),
        showPendingBadge: j['show_pending_badge'] as bool? ?? true,
        globalBackButton: j['global_back_button'] as bool? ?? true,
        globalBackX: (j['global_back_x'] as num?)?.toDouble() ?? -1,
        globalBackY: (j['global_back_y'] as num?)?.toDouble() ?? -1,
        defaultPlatform:
            j['default_platform'] as String? ?? PlatformId.bilibili,
        backgroundKeepAlive: j['background_keep_alive'] as bool? ?? false,
        foregroundKeepAlive:
            j['foreground_keep_alive'] as bool? ?? false,
        platformConcurrency: ((j['platform_concurrency'] as Map?) ?? {})
            .map((k, v) => MapEntry(
                k as String,
                ((v as Map?) ?? {})
                    .map((k2, v2) => MapEntry(k2 as String,
                        (v2 as num?)?.toInt() ?? 0)))),
        mediaImageColumns: (j['media_image_columns'] as num?)?.toInt() ?? 3,
        mediaImageFitComplete:
            j['media_image_fit_complete'] as bool? ?? false,
        mediaLibraryColumns:
            ((j['media_library_columns'] as num?)?.toInt() ?? 3)
                .clamp(2, 5),
        mediaPreviewStrip: j['media_preview_strip'] as bool? ?? true,
        detailHiddenByPlatform:
            (j['detail_hidden_by_platform'] as Map?)?.map((k, v) => MapEntry(
                k as String,
                ((v as List?) ?? []).map((e) => e as String).toList())) ??
            {},
      );

  ({int taskConcurrency, int threads, int hlsSegmentsConcurrency})
      concurrencyFor(String platform) {
    final o = platformConcurrency[platform];
    return (
      taskConcurrency: o?['task_concurrency'] ?? taskConcurrency,
      threads: o?['threads'] ?? threads,
      hlsSegmentsConcurrency:
          o?['hls_segments_concurrency'] ?? hlsSegmentsConcurrency,
    );
  }

  void setConcurrencyFor(String platform,
      {int? taskConcurrency, int? threads, int? hlsSegmentsConcurrency}) {
    final m = Map<String, int>.from(platformConcurrency[platform] ?? const {});
    if (taskConcurrency != null) {
      m['task_concurrency'] = taskConcurrency;
    }
    if (threads != null) {
      m['threads'] = threads;
    }
    if (hlsSegmentsConcurrency != null) {
      m['hls_segments_concurrency'] = hlsSegmentsConcurrency;
    }
    final cur = Map<String, Map<String, int>>.from(platformConcurrency);
    cur[platform] = m;
    platformConcurrency = cur;
  }
}

class UA {
  static const dy =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/146.0.0.0 Safari/537.36';
  static const bili = dy;
  static const xhs = dy;
  static const wb =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1';
  static const wbpc =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';
  static const hg =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Safari/537.36';
  static const hls = dy;
}

class PlatformId {
  static const douyin = 'douyin';
  static const bilibili = 'bilibili';
  static const xiaohongshu = 'xiaohongshu';
  static const weibo = 'weibo';
  static const hongguo = 'hongguo';
  static const hls = 'hls';

  static const all = [douyin, bilibili, xiaohongshu, weibo, hongguo, hls];

  static String label(String id) {
    switch (id) {
      case douyin:
        return '抖音';
      case bilibili:
        return 'B站';
      case xiaohongshu:
        return '小红书';
      case weibo:
        return '微博';
      case hongguo:
        return '短剧';
      case hls:
        return 'HLS/直链';
    }
    return id;
  }
}
