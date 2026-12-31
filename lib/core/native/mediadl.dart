import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

class MediaDlCore {
  MediaDlCore._(DynamicLibrary lib) {
    // CRT 符号从进程空间解析（Windows 的 DLL 句柄不暴露 CRT 导出）
    final crt = Platform.isWindows ? DynamicLibrary.process() : lib;
    _malloc = crt
        .lookupFunction<Pointer<Uint8> Function(IntPtr), Pointer<Uint8> Function(int)>('malloc');
    _freeFn = crt
        .lookupFunction<Void Function(Pointer<Uint8>), void Function(Pointer<Uint8>)>('free');

    _urlEncodeF = _s2(this, lib, 'mediadl_url_encode');
    _extractUrlF = _s1(this, lib, 'mediadl_extract_url');
    _sanitizeF = _s1i(this, lib, 'mediadl_sanitize_filename');
    _jsonGetF = _s2(this, lib, 'mediadl_json_get');
    _jsonIsObjectF = _i1(this, lib, 'mediadl_json_is_object');
    _jsonHasF = _i2(this, lib, 'mediadl_json_has');
    _jsonLenF = _i2(this, lib, 'mediadl_json_len');

    _dyBaseParamsF = _s0(this, lib, 'mediadl_dy_base_params');
    _dySignF = _s3(this, lib, 'mediadl_dy_sign');
    _dySignSearchF = _s3(this, lib, 'mediadl_dy_sign_search');
    _dyExtractAwemeIdF = _s1(this, lib, 'mediadl_dy_extract_aweme_id');
    _dyExtractSecUidF = _s1(this, lib, 'mediadl_dy_extract_sec_uid');
    _dyExtractWebRidF = _s1(this, lib, 'mediadl_dy_extract_web_rid');
    _dyParseDetailF = _s1(this, lib, 'mediadl_dy_parse_detail');
    _dyParseAwemeListF = _s1(this, lib, 'mediadl_dy_parse_aweme_list');
    _dyParseCommentsF = _s1(this, lib, 'mediadl_dy_parse_comments');
    _dyParseUserF = _s1(this, lib, 'mediadl_dy_parse_user');
    _dyParseLiveF = _s1(this, lib, 'mediadl_dy_parse_live');

    _biliWbiSignF = _s4(this, lib, 'mediadl_bili_wbi_sign');
    _biliExtractBvidF = _s1(this, lib, 'mediadl_bili_extract_bvid');
    _biliExtractMidF = _s1(this, lib, 'mediadl_bili_extract_mid');
    _biliParseViewF = _s1(this, lib, 'mediadl_bili_parse_view');
    _biliParsePlayurlF = _s1(this, lib, 'mediadl_bili_parse_playurl');
    _biliParseSpaceF = _s1(this, lib, 'mediadl_bili_parse_space');
    _biliParseFavlistF = _s1(this, lib, 'mediadl_bili_parse_favlist');
    _biliParseSeasonF = _s1(this, lib, 'mediadl_bili_parse_season');
    _biliParseCommentsF = _s1(this, lib, 'mediadl_bili_parse_comments');

    _xhsExtractNoteIdF = _s1(this, lib, 'mediadl_xhs_extract_note_id');
    _xhsExtractUserIdF = _s1(this, lib, 'mediadl_xhs_extract_user_id');
    _xhsParseNoteF = _s2(this, lib, 'mediadl_xhs_parse_note');
    _xhsParseUserPageF = _s1(this, lib, 'mediadl_xhs_parse_user_page');

    _wbAjaxShowF = _s1(this, lib, 'mediadl_wb_parse_ajax_show');
    _wbAjaxMymblogF = _s1(this, lib, 'mediadl_wb_parse_ajax_mymblog');

    _hgParseLinkF = _s1(this, lib, 'mediadl_hg_parse_link');
    _hgParseSeriesF = _s4(this, lib, 'mediadl_hg_parse_series');
    _hgParseEpisodeF = _s2(this, lib, 'mediadl_hg_parse_episode');

    _hlsParseF = _s2(this, lib, 'mediadl_hls_parse');
    _hlsDecryptF = lib.lookupFunction<
        IntPtr Function(Pointer<Uint8>, IntPtr, Pointer<Uint8>, Pointer<Uint8>),
        int Function(Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>)>('mediadl_hls_decrypt');
    _hlsSeqIvF = lib.lookupFunction<Void Function(Uint64, Pointer<Uint8>),
        void Function(int, Pointer<Uint8>)>('mediadl_hls_seq_iv');
  }

  static MediaDlCore? _instance;

  static MediaDlCore get instance {
    final inst = _instance;
    if (inst != null) return inst;
    throw StateError('MediaDlCore 未初始化：先调用 MediaDlCore.load()');
  }

  static void load() {
    if (_instance != null) return;
    if (Platform.isIOS) {
      final framework =
          '${File(Platform.resolvedExecutable).parent.path}/Frameworks/mediadl.framework/mediadl';
      _instance = MediaDlCore._(DynamicLibrary.open(framework));
      return;
    }
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final libName = Platform.isWindows ? 'mediadl.dll' : 'libmediadl.so';
    final candidates = <String>[
      libName,
      '$exeDir/lib/$libName',
      '$exeDir/$libName',
    ];
    Object? lastErr;
    for (final path in candidates) {
      try {
        _instance = MediaDlCore._(DynamicLibrary.open(path));
        return;
      } catch (e) {
        lastErr = e;
      }
    }
    throw StateError('无法加载 $libName（尝试过 ${candidates.join(", ")}）：$lastErr');
  }

  late final Pointer<Uint8> Function(int) _malloc;
  late final void Function(Pointer<Uint8>) _freeFn;

  Pointer<Uint8> _toNative(String s) {
    final units = utf8.encode(s);
    final p = _malloc(units.length + 1);
    final list = p.asTypedList(units.length + 1);
    list.setAll(0, units);
    list[units.length] = 0;
    return p;
  }

  String _read(Pointer<Uint8>? p) {
    if (p == null) return '';
    int len = 0;
    while (p[len] != 0) {
      len++;
    }
    return utf8.decode(p.asTypedList(len), allowMalformed: true);
  }

  String _take(Pointer<Uint8> p) {
    final s = _read(p);
    _freeFn(p);
    return s;
  }

  static String Function() _s0(MediaDlCore self, DynamicLibrary lib, String name) {
    final f =
        lib.lookupFunction<Pointer<Uint8> Function(), Pointer<Uint8> Function()>(name);
    return () => self._take(f());
  }

  static String Function(String) _s1(MediaDlCore self, DynamicLibrary lib, String name) {
    final f = lib.lookupFunction<Pointer<Uint8> Function(Pointer<Uint8>),
        Pointer<Uint8> Function(Pointer<Uint8>)>(name);
    return (String a) {
      final pa = self._toNative(a);
      try {
        return self._take(f(pa));
      } finally {
        self._freeFn(pa);
      }
    };
  }

  static String Function(String, String) _s2(MediaDlCore self, DynamicLibrary lib, String name) {
    final f = lib.lookupFunction<Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>),
        Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>)>(name);
    return (String a, String b) {
      final pa = self._toNative(a);
      final pb = self._toNative(b);
      try {
        return self._take(f(pa, pb));
      } finally {
        self._freeFn(pa);
        self._freeFn(pb);
      }
    };
  }

  static String Function(String, String, String) _s3(MediaDlCore self, DynamicLibrary lib,
      String name) {
    final f = lib.lookupFunction<
        Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>),
        Pointer<Uint8> Function(Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>(name);
    return (String a, String b, String c) {
      final pa = self._toNative(a);
      final pb = self._toNative(b);
      final pc = self._toNative(c);
      try {
        return self._take(f(pa, pb, pc));
      } finally {
        self._freeFn(pa);
        self._freeFn(pb);
        self._freeFn(pc);
      }
    };
  }

  static String Function(String, String, String, String) _s4(MediaDlCore self, DynamicLibrary lib,
      String name) {
    final f = lib.lookupFunction<
        Pointer<Uint8> Function(
            Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>),
        Pointer<Uint8> Function(
            Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>, Pointer<Uint8>)>(name);
    return (String a, String b, String c, String d) {
      final pa = self._toNative(a);
      final pb = self._toNative(b);
      final pc = self._toNative(c);
      final pd = self._toNative(d);
      try {
        return self._take(f(pa, pb, pc, pd));
      } finally {
        self._freeFn(pa);
        self._freeFn(pb);
        self._freeFn(pc);
        self._freeFn(pd);
      }
    };
  }

  static int Function(String) _i1(MediaDlCore self, DynamicLibrary lib, String name) {
    final f = lib.lookupFunction<Int32 Function(Pointer<Uint8>),
        int Function(Pointer<Uint8>)>(name);
    return (String a) {
      final pa = self._toNative(a);
      try {
        return f(pa);
      } finally {
        self._freeFn(pa);
      }
    };
  }

  static int Function(String, String) _i2(MediaDlCore self, DynamicLibrary lib, String name) {
    final f = lib.lookupFunction<Int32 Function(Pointer<Uint8>, Pointer<Uint8>),
        int Function(Pointer<Uint8>, Pointer<Uint8>)>(name);
    return (String a, String b) {
      final pa = self._toNative(a);
      final pb = self._toNative(b);
      try {
        return f(pa, pb);
      } finally {
        self._freeFn(pa);
        self._freeFn(pb);
      }
    };
  }

  static String Function(String, int) _s1i(MediaDlCore self, DynamicLibrary lib, String name) {
    final f = lib.lookupFunction<Pointer<Uint8> Function(Pointer<Uint8>, Int32),
        Pointer<Uint8> Function(Pointer<Uint8>, int)>(name);
    return (String a, int b) {
      final pa = self._toNative(a);
      try {
        return self._take(f(pa, b));
      } finally {
        self._freeFn(pa);
      }
    };
  }

  late final String Function(String, String) _urlEncodeF;
  late final String Function(String) _extractUrlF;
  late final String Function(String, int) _sanitizeF;
  late final String Function(String, String) _jsonGetF;
  late final int Function(String) _jsonIsObjectF;
  late final int Function(String, String) _jsonHasF;
  late final int Function(String, String) _jsonLenF;

  late final String Function() _dyBaseParamsF;
  late final String Function(String, String, String) _dySignF;
  late final String Function(String, String, String) _dySignSearchF;
  late final String Function(String) _dyExtractAwemeIdF;
  late final String Function(String) _dyExtractSecUidF;
  late final String Function(String) _dyExtractWebRidF;
  late final String Function(String) _dyParseDetailF;
  late final String Function(String) _dyParseAwemeListF;
  late final String Function(String) _dyParseCommentsF;
  late final String Function(String) _dyParseUserF;
  late final String Function(String) _dyParseLiveF;

  late final String Function(String, String, String, String) _biliWbiSignF;
  late final String Function(String) _biliExtractBvidF;
  late final String Function(String) _biliExtractMidF;
  late final String Function(String) _biliParseViewF;
  late final String Function(String) _biliParsePlayurlF;
  late final String Function(String) _biliParseSpaceF;
  late final String Function(String) _biliParseFavlistF;
  late final String Function(String) _biliParseSeasonF;
  late final String Function(String) _biliParseCommentsF;

  late final String Function(String) _xhsExtractNoteIdF;
  late final String Function(String) _xhsExtractUserIdF;
  late final String Function(String, String) _xhsParseNoteF;
  late final String Function(String) _xhsParseUserPageF;

  late final String Function(String) _wbAjaxShowF;
  late final String Function(String) _wbAjaxMymblogF;

  late final String Function(String) _hgParseLinkF;
  late final String Function(String, String, String, String) _hgParseSeriesF;
  late final String Function(String, String) _hgParseEpisodeF;

  late final String Function(String, String) _hlsParseF;
  late final int Function(Pointer<Uint8>, int, Pointer<Uint8>, Pointer<Uint8>) _hlsDecryptF;
  late final void Function(int, Pointer<Uint8>) _hlsSeqIvF;



  String urlEncode(String input, {String safe = ''}) => _urlEncodeF(input, safe);
  String extractUrl(String text) => _extractUrlF(text);
  String sanitizeFilename(String name, {int maxBytes = 80}) => _sanitizeF(name, maxBytes);
  String jsonGet(String json, String path) => _jsonGetF(json, path);
  bool jsonIsObject(String json) => _jsonIsObjectF(json) == 1;
  bool jsonHas(String json, String path) => _jsonHasF(json, path) == 1;
  int jsonLen(String json, String path) => _jsonLenF(json, path);

  String dyBaseParams() => _dyBaseParamsF();
  String dySign(String query, String ua, String cookie) => _dySignF(query, ua, cookie);
  String dySignSearch(String query, String ua, String cookie) =>
      _dySignSearchF(query, ua, cookie);
  String dyExtractAwemeId(String text) => _dyExtractAwemeIdF(text);
  String dyExtractSecUid(String text) => _dyExtractSecUidF(text);
  String dyExtractWebRid(String text) => _dyExtractWebRidF(text);
  String dyParseDetail(String body) => _dyParseDetailF(body);
  String dyParseAwemeList(String body) => _dyParseAwemeListF(body);
  String dyParseComments(String body) => _dyParseCommentsF(body);
  String dyParseUser(String body) => _dyParseUserF(body);
  String dyParseLive(String body) => _dyParseLiveF(body);

  String biliWbiSign(String paramsJson, String imgKey, String subKey, String wts) =>
      _biliWbiSignF(paramsJson, imgKey, subKey, wts);
  String biliExtractBvid(String text) => _biliExtractBvidF(text);
  String biliExtractMid(String text) => _biliExtractMidF(text);
  String biliParseView(String body) => _biliParseViewF(body);
  String biliParsePlayurl(String body) => _biliParsePlayurlF(body);
  String biliParseSpace(String body) => _biliParseSpaceF(body);
  String biliParseFavlist(String body) => _biliParseFavlistF(body);
  String biliParseSeason(String body) => _biliParseSeasonF(body);
  String biliParseComments(String body) => _biliParseCommentsF(body);

  String xhsExtractNoteId(String text) => _xhsExtractNoteIdF(text);
  String xhsExtractUserId(String text) => _xhsExtractUserIdF(text);
  String xhsParseNote(String html, String noteId) => _xhsParseNoteF(html, noteId);
  String xhsParseUserPage(String html) => _xhsParseUserPageF(html);

  String wbAjaxParseShow(String body) => _wbAjaxShowF(body);
  String wbAjaxParseMymblog(String body) => _wbAjaxMymblogF(body);

  String hgParseLink(String text) => _hgParseLinkF(text);
  String hgParseSeries(String platform, String html, String bookId, String slug) =>
      _hgParseSeriesF(platform, html, bookId, slug);
  String hgParseEpisode(String platform, String html) => _hgParseEpisodeF(platform, html);

  String hlsParse(String content, String baseUrl) => _hlsParseF(content, baseUrl);

  Uint8List hlsDecrypt(Uint8List data, Uint8List key, Uint8List iv) {
    final buf = _malloc(data.length);
    final list = buf.asTypedList(data.length);
    list.setAll(0, data);
    final keyPtr = _malloc(16);
    keyPtr.asTypedList(16).setAll(0, key);
    final ivPtr = _malloc(16);
    ivPtr.asTypedList(16).setAll(0, iv);
    try {
      final n = _hlsDecryptF(buf, data.length, keyPtr, ivPtr);
      if (n < 0) {
        throw StateError('AES 解密失败（code=$n，需 16 的倍数）');
      }
      return Uint8List.fromList(list.sublist(0, n));
    } finally {
      _freeFn(buf);
      _freeFn(keyPtr);
      _freeFn(ivPtr);
    }
  }

  Uint8List hlsSeqIv(int seq) {
    final ivPtr = _malloc(16);
    try {
      _hlsSeqIvF(seq, ivPtr);
      return Uint8List.fromList(ivPtr.asTypedList(16));
    } finally {
      _freeFn(ivPtr);
    }
  }
}
