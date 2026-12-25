// 抖音直播全链路自测（真实网络 + 实际录制 6 秒）：
// 分享文案 → 短链重定向 → room_id → reflow 页面取 web_rid → 签名 enter API
// → dyParseLive 取流 → recordLive 实录验证
// 运行：LD_LIBRARY_PATH=native/build flutter test test/live_probe_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_downloader/core/engines.dart';
import 'package:media_downloader/core/http_client.dart';
import 'package:media_downloader/core/models.dart';
import 'package:media_downloader/core/native/mediadl.dart';

void main() {
  test('抖音直播分享链接全链路识别 + 6 秒实录', () async {
    MediaDlCore.load();
    final core = MediaDlCore.instance;

    const input =
        '在抖音，记录美好生活【大蒜】正在直播，来和我一起支持Ta吧。'
        '复制下方链接，打开【抖音】，直接观看直播！'
        ' https://v.douyin.com/EAk8Ur6hXXU/ 2@2.com :7pm';

    final home = Platform.environment['HOME'] ?? '';
    final cookies = jsonDecode(
            File('$home/MediaDownloader/cookies.json').readAsStringSync())
        as Map;
    final cookie = (cookies['douyin'] ?? '') as String;
    expect(cookie.isNotEmpty, isTrue, reason: '缺少抖音 Cookie');

    // 1. 提取短链 + 展开重定向
    final url = core.extractUrl(input);
    expect(url, 'https://v.douyin.com/EAk8Ur6hXXU/', reason: '提取短链');
    final http = HttpClientWrapper();
    final finalUrl = await http.resolveRedirect(
      url,
      ua: UA.dy,
      cookie: cookie,
    );
    // ignore: avoid_print
    print('重定向: ${finalUrl.length > 80 ? finalUrl.substring(0, 80) : finalUrl}…');

    // 2. 提取房间号（reflow 链接 → room_id）
    final roomOrRid = core.dyExtractWebRid(finalUrl);
    // ignore: avoid_print
    print('房间号: $roomOrRid（${finalUrl.contains('/reflow/') ? "room_id" : "web_rid"}）');
    expect(roomOrRid.isNotEmpty, isTrue, reason: '应能提取直播间房间号');

    // 3. reflow 链接：抓页面取真实 web_rid
    var rid = roomOrRid;
    if (finalUrl.contains('/reflow/')) {
      final page = await http.getText(
        'https://webcast.amemv.com/douyin/webcast/reflow/$roomOrRid',
        ua: UA.dy,
        referer: 'https://live.douyin.com/',
        cookie: cookie,
      );
      final m = RegExp(r'webRid\\?":\\?"?(\d{6,})').firstMatch(page.body);
      expect(m, isNotNull, reason: 'reflow 页面应包含 webRid');
      rid = m!.group(1)!;
      // ignore: avoid_print
      print('web_rid: $rid');
    }

    // 4. 签名 enter API
    final query = 'aid=6383&app_name=douyin_web&live_id=1&device_platform=web'
        '&language=zh-CN&enter_from=web_live&cookie_enabled=true'
        '&browser_language=zh-CN&browser_platform=MacIntel&browser_name=Chrome'
        '&browser_version=146.0.0.0&web_rid=$rid';
    final r = await http.getText(
      'https://live.douyin.com/webcast/room/web/enter/?${core.dySign(query, UA.dy, cookie)}',
      ua: UA.dy,
      referer: 'https://live.douyin.com/',
      cookie: cookie,
    );
    expect(r.body.isNotEmpty, isTrue, reason: '签名后的 enter API 不应返回空响应');

    // 房间已下播（status 4）：链路验证到房间数据为止，录制步骤跳过
    if (r.body.contains('"status":4')) {
      // ignore: avoid_print
      print('直播间当前未开播（status 4）：识别链路验证通过，跳过录制步骤');
      http.close();
      return;
    }

    final parsed = core.dyParseLive(r.body);
    final root = (jsonDecode(parsed) as Map).cast<String, dynamic>();
    // ignore: avoid_print
    print('dyParseLive: ${parsed.length > 300 ? parsed.substring(0, 300) : parsed}');
    expect(root['ok'], 1, reason: '解析应成功：${root['error']}');
    final hlsUrl = root['hls_url'] as String? ?? '';
    expect(hlsUrl.isNotEmpty, isTrue, reason: '应取到 HLS 拉流地址');

    // 5. 实际录制 6 秒验证录制链路
    final tmp = await Directory.systemTemp.createTemp('mdl_live_probe');
    addTearDown(() => tmp.delete(recursive: true));
    final out = '${tmp.path}/live_test.ts';
    final hls = HlsEngine(http, segmentsConcurrency: 4);
    final saved = await hls.recordLive(
      hlsUrl,
      out,
      ua: UA.dy,
      referer: 'https://live.douyin.com/',
      cookie: cookie,
      maxSeconds: 6,
    );
    final len = File(saved).lengthSync();
    // ignore: avoid_print
    print('录制完成: $saved（${len} 字节）');
    expect(len, greaterThan(0), reason: '录制的文件应有数据');
    http.close();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
