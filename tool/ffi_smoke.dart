// ffi_smoke.dart —— Ubuntu 桌面端核心链路自检（不依赖 Flutter UI）
// 用法: dart run tool/ffi_smoke.dart
import 'dart:io';

import 'package:media_downloader/core/native/mediadl.dart';

void expect(bool cond, String name) {
  // ignore: avoid_print
  print('${cond ? "PASS" : "FAIL"}  $name');
  if (!cond) {
    // ignore: avoid_print
    print('=== 存在失败项 ===');
    exitCode = 1;
  }
}

void main() {
  MediaDlCore.load();
  final c = MediaDlCore.instance;
  print('版本: ${c.version()}');

  expect(c.version().startsWith('mediadl 0.3'), '版本');
  expect(c.extractUrl('文案 https://v.douyin.com/abc/ 结束') == 'https://v.douyin.com/abc/',
      'extractUrl');
  expect(c.dyExtractAwemeId('https://www.douyin.com/video/7312345678901234567') ==
          '7312345678901234567',
      'aweme_id');
  expect(c.biliExtractBvid('BV1AbCdeFgHi xxx') == 'BV1AbCdeFgHi', 'bvid');
  expect(c.xhsExtractNoteId('https://www.xiaohongshu.com/explore/65f1a2b3c4d5e6f7a8b9c0d1') ==
          '65f1a2b3c4d5e6f7a8b9c0d1',
      'note_id');

  // 抖音签名
  final signed = c.dySign('aid=6383&aweme_id=7312345678901234567', 'Mozilla/5.0 Chrome', '');
  expect(signed.contains('a_bogus=') && signed.contains('x-secsdk-web-signature='),
      'dySign');

  // 带 cookie 的签名链路（输入 cookie 后的真实调用路径）
  const cookie =
      'ttwid=1%7Cabc; MONITOR_WEB_ID=123; msToken=AbCdEf123456_xYz; uifid=ABC-DEF-0123';
  final signedCookie =
      c.dySign('aid=6383&aweme_id=7312345678901234567', 'Mozilla/5.0 Chrome', cookie);
  expect(
      signedCookie.contains('uifid=ABC-DEF-0123') &&
          signedCookie.contains('msToken=AbCdEf123456_xYz') &&
          signedCookie.contains('a_bogus='),
      'dySign(cookie)');
  final signedSearch = c.dySignSearch('keyword=cat&offset=0', 'Mozilla/5.0 Chrome', cookie);
  expect(signedSearch.contains('msToken=AbCdEf123456_xYz'), 'dySignSearch(cookie)');
  final user = c.dyParseUser('{"data":{"nickname":"昵称"}}');
  expect(user.contains('"ok":'), 'dyParseUser');

  // WBI
  final wbi = c.biliWbiSign('{"mid":"1"}', '7cd084941338484aae1ad9425b84077c',
      '4932ccb017c52d84b7d650a847ee6b9c', '1700000000');
  expect(wbi.contains('w_rid='), 'wbi_sign');

  // 详情解析
  final detail = c.dyParseDetail(
      '{"aweme_detail":{"aweme_id":"1","desc":"标题","images":[{"url_list":["https://i/1.jpg"]}]}}');
  expect(detail.contains('"ok":1') && detail.contains('https://i/1.jpg'), 'dyParseDetail');

  // m3u8
  final hls = c.hlsParse(
      '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=100000\na.m3u8\n'
      '#EXT-X-STREAM-INF:BANDWIDTH=900000\nb.m3u8\n',
      'https://cdn/x/m.m3u8');
  expect(hls.contains('b.m3u8'), 'hlsParse master');

  // AES + seq IV
  final iv = c.hlsSeqIv(7);
  expect(iv.length == 16 && iv[15] == 7 && iv[14] == 0, 'hlsSeqIv');

  // 文件名清理
  expect(c.sanitizeFilename('a:b*c?', maxBytes: 80) == 'a_b_c_', 'sanitize');

  print('=== FFI 链路自检完成 ===');
}
