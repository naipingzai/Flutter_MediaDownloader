import 'package:flutter_test/flutter_test.dart';
import 'package:media_downloader/core/storage.dart';
import 'dart:io';

void main() {
  test('微博 cookie 存储回读', () async {
    final tmp = await Directory.systemTemp.createTemp('mdl_cookie_test');
    addTearDown(() => tmp.delete(recursive: true));
    await Storage.init(baseDir: tmp.path);
    const cookie =
        'SCF=AieVwf_w8BodW745Qb9iPKeU-iZwPd-hSWySuJgM7dSo_CFuSPQgayTc2peMZS0ahYsxPqjKCs6-FAvrkn9eYJY.; SUB=_2A25GL1jLDeRhGeRN7VEY8CnPwjmIHXVlRdQDrDV8PUNbmtAbLWbnkW9NU59jXTNmH92YiDaEhE9-V11wBqfNIna3; SUBP=0033WrSXqPxfM725Ws9jqgMF55529P9D9W5VKfxzNRfSJpZOy-Q_qBlV5JpX5KzhUgL.Foz0Soe4ehM01K-2dJLoIpRLxK-LBK-LBoqLxKML1KeLBoqLxKBLB.zL1KxVdrQt; ALF=02_1800582556';
    await Storage.instance.saveCookie('weibo', cookie);
    final back = Storage.instance.loadCookies()['weibo'] ?? '';
    expect(back.isNotEmpty, true, reason: '保存后回读为空！len=${back.length}');
    expect(back, cookie);
  });
}
