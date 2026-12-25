// selftest.cpp —— mediadl 自测（零依赖，退出码 0 = 全部通过）
#include <cstring>
#include <cstdio>
#include <string>
#include <vector>

#include "mediadl.h"
#include "core/aes.h"

static int g_fail = 0;

#define CHECK(cond, name)                                                     \
    do {                                                                      \
        if (cond) {                                                           \
            std::printf("  PASS  %s\n", name);                                \
        } else {                                                              \
            std::printf("  FAIL  %s\n", name);                                \
            ++g_fail;                                                         \
        }                                                                     \
    } while (0)

// RAII 帮助器：拿结果字符串
struct Str {
    char* p = nullptr;
    ~Str() {
        if (p)
            mediadl_free(p);
    }
    std::string v() const {
        return p ? std::string(p) : std::string();
    }
};

static bool contains(const std::string& hay, const std::string& needle) {
    return hay.find(needle) != std::string::npos;
}

int main() {
    std::printf("== mediadl 自测 ==\n");
    CHECK(std::strcmp(mediadl_version(), "mediadl 0.3.0") == 0, "version");

    // ── URL 编解码 ──
    {
        Str s;
        s.p = mediadl_url_encode("a b&c=中", "*-._");
        CHECK(s.v() == "a%20b%26c%3D%E4%B8%AD", "url_encode 中文");
    }
    {
        Str s;
        s.p = mediadl_url_decode("a%20b%26c%3D%E4%B8%AD");
        CHECK(s.v() == "a b&c=中", "url_decode 中文");
    }
    {
        Str s;
        s.p = mediadl_url_resolve("https://a.com/live/index.m3u8", "seg_1.ts");
        CHECK(s.v() == "https://a.com/live/seg_1.ts", "url_resolve 相对");
    }
    {
        Str s;
        s.p = mediadl_url_resolve("https://a.com/live/index.m3u8", "/abs/seg.ts");
        CHECK(s.v() == "https://a.com/abs/seg.ts", "url_resolve 根相对");
    }

    // ── 提取 URL ──
    {
        Str s;
        s.p = mediadl_extract_url("复制的文案 https://v.douyin.com/abcd123/ 快来");
        CHECK(s.v() == "https://v.douyin.com/abcd123/", "extract_url 中文边界");
    }

    // ── aweme_id 提取 ──
    {
        Str s;
        s.p = mediadl_dy_extract_aweme_id("https://www.douyin.com/video/7312345678901234567");
        CHECK(s.v() == "7312345678901234567", "aweme_id 标准链接");
    }
    {
        Str s;
        s.p = mediadl_dy_extract_aweme_id("7312345678901234567");
        CHECK(s.v() == "7312345678901234567", "aweme_id 纯数字");
    }

    // ── 抖音其余提取 ──
    {
        Str s;
        s.p = mediadl_dy_extract_sec_uid("https://www.douyin.com/user/MS4wLjABAAAAabcd_-123?x=1");
        CHECK(s.v() == "MS4wLjABAAAAabcd_-123", "sec_uid 提取");
    }
    {
        Str s;
        s.p = mediadl_dy_extract_mix_id("https://www.douyin.com/worker?mix_id=7280012345678901234");
        CHECK(s.v() == "7280012345678901234", "mix_id query");
    }
    {
        Str s;
        s.p = mediadl_dy_extract_mix_id("https://www.douyin.com/mix/7280012345678901234");
        CHECK(s.v() == "7280012345678901234", "mix_id 路径");
    }
    {
        Str s;
        s.p = mediadl_dy_extract_web_rid("看直播 https://live.douyin.com/987654321 啦");
        CHECK(s.v() == "987654321", "web_rid 提取");
    }
    {
        // 直播分享短链重定向的最终形态：webcast reflow 链接里的 room_id
        Str s;
        s.p = mediadl_dy_extract_web_rid(
            "https://webcast.amemv.com/douyin/webcast/reflow/7722711032452975403"
            "?u_code=x&utm_source=copy");
        CHECK(s.v() == "7722711032452975403", "reflow room_id 提取");
    }
    {
        Str s;
        s.p = mediadl_dy_extract_web_rid("https://live.douyin.com/?web_rid=4154154&a=1");
        CHECK(s.v() == "4154154", "web_rid 参数提取");
    }

    // ── 小红书 note_id / user_id ──
    {
        Str s;
        s.p = mediadl_xhs_extract_note_id(
            "看这个 https://www.xiaohongshu.com/explore/65f1a2b3c4d5e6f7a8b9c0d1");
        CHECK(s.v() == "65f1a2b3c4d5e6f7a8b9c0d1", "note_id explore 链接");
    }
    {
        Str s;
        s.p = mediadl_xhs_extract_user_id(
            "https://www.xiaohongshu.com/user/profile/5ff0e6410000000001008400");
        CHECK(s.v() == "5ff0e6410000000001008400", "xhs user_id 提取");
    }

    // ── B 站提取 ──
    {
        Str s;
        s.p = mediadl_bili_extract_bvid("视频 https://b23.tv/BV1AbCdeFgHi 复制");
        CHECK(s.v() == "BV1AbCdeFgHi", "bvid 提取");
    }
    {
        Str s;
        s.p = mediadl_bili_extract_mid("https://space.bilibili.com/94697482");
        CHECK(s.v() == "94697482", "mid 空间链接");
    }
    {
        Str s;
        s.p = mediadl_bili_extract_mid("94697482");
        CHECK(s.v() == "94697482", "mid 纯数字");
    }

    // ── 文件名 ──
    {
        Str s;
        s.p = mediadl_sanitize_filename("我的视频: 好看?/ep<1>", 80);
        CHECK(s.v() == "我的视频_ 好看__ep_1_", "sanitize 非法字符");
    }

    // ── 抖音签名 ──
    {
        Str s;
        s.p = mediadl_dy_sign("device_platform=webapp&aid=6383&aweme_id=7312345678901234567",
                          "Mozilla/5.0 (Windows NT 10.0; Win64; x64)", "");
        CHECK(contains(s.v(), "a_bogus="), "sign 含 a_bogus");
        CHECK(contains(s.v(), "x-secsdk-web-signature="), "sign 含 web_sign");
        CHECK(contains(s.v(), "uifid="), "sign 含 uifid");
        CHECK(contains(s.v(), "timestamp="), "sign 含 timestamp");
    }
    {
        Str s;
        s.p = mediadl_dy_sign("aid=6383&aweme_id=1", "UA",
                          "uifid=ABC-DEF; msToken=TOKENXYZ; other=v");
        CHECK(contains(s.v(), "uifid=ABC-DEF"), "sign cookie uifid 优先");
    }
    {
        Str s;
        s.p = mediadl_dy_base_params();
        CHECK(contains(s.v(), "device_platform=webapp") && contains(s.v(), "aid=6383"),
              "base_params");
    }
    {
        Str s;
        s.p = mediadl_dy_sign_search("keyword=cat&offset=0", "UA", "msToken=T1");
        CHECK(contains(s.v(), "msToken=T1") && contains(s.v(), "a_bogus="),
              "sign_search msToken+a_bogus");
        CHECK(!contains(s.v(), "uifid="), "sign_search 无 uifid");
    }

    // ── 抖音解析：详情 ──
    {
        const char* body = R"({"aweme_detail":{
            "aweme_id":"7312345678901234567","desc":"标题文本 #话题","create_time":"1700000000",
            "location":"上海","statistics":{"digg_count":123,"comment_count":45,"play_count":6789},
            "video":{"duration":45600,
                     "cover":{"url_list":["https://c/cover.jpg"]},
                     "bit_rate":[{"bit_rate":2000,"play_addr":{"url_list":["https://v/low.mp4"]}},
                                 {"bit_rate":9000,"play_addr":{"url_list":["https://v/high.mp4"]}}]},
            "author":{"nickname":"作者名","sec_uid":"MS4wLjAB","uid":"8888",
                      "follower_count":1000,"aweme_count":30,
                      "avatar_larger":{"url_list":["https://a/avatar.jpg"]}}}})";
        Str s;
        s.p = mediadl_dy_parse_detail(body);
        CHECK(contains(s.v(), "\"ok\":1"), "dy detail ok");
        CHECK(contains(s.v(), "https://v/high.mp4"), "dy detail 选最高码率");
        CHECK(contains(s.v(), "标题文本"), "dy detail 标题去 #");
        CHECK(contains(s.v(), "https://www.douyin.com/video/7312345678901234567"),
              "dy detail share_url");
        CHECK(contains(s.v(), "\"duration\":45"), "dy detail 毫秒转秒");
        CHECK(contains(s.v(), "\"media_type\":\"video\""), "dy detail video 类型");
    }
    {
        const char* body = R"({"filter_detail":{"detail_msg":"作品不可见"}})";
        Str s;
        s.p = mediadl_dy_parse_detail(body);
        CHECK(contains(s.v(), "\"ok\":0") && contains(s.v(), "作品不可见"),
              "dy detail 不可见原因");
    }
    {
        // 图集
        const char* body = R"({"aweme_detail":{"aweme_id":"111","desc":"图集",
            "images":[{"url_list":["https://i/1.jpg"]},{"url_list":["https://i/2.jpg"]}]}})";
        Str s;
        s.p = mediadl_dy_parse_detail(body);
        CHECK(contains(s.v(), "\"media_type\":\"images\""), "dy detail 图集类型");
        CHECK(contains(s.v(), "https://i/1.jpg") && contains(s.v(), "https://i/2.jpg"),
              "dy detail 两张图");
    }

    // ── 抖音解析：列表（作者作品 / 搜索两种形状）──
    {
        const char* body =
            R"({"aweme_list":[{"aweme_id":"1","desc":"A","video":{"play_addr":{"url_list":["https://v/a.mp4"]}}},
                              {"aweme_id":"2","desc":"B","images":[{"url_list":["https://i/b.jpg"]}]}]})";
        Str s;
        s.p = mediadl_dy_parse_aweme_list(body);
        CHECK(contains(s.v(), "https://v/a.mp4") && contains(s.v(), "https://i/b.jpg"),
              "dy list aweme_list 形状");
    }
    {
        const char* body =
            R"({"data":[{"aweme_info":{"aweme_id":"9","desc":"S","video":{"play_addr":{"url_list":["https://v/s.mp4"]}}}},
                        {"type":"none"}]})";
        Str s;
        s.p = mediadl_dy_parse_aweme_list(body);
        CHECK(contains(s.v(), "https://v/s.mp4"), "dy list search 形状");
    }

    // ── 抖音解析：评论 / 用户 / 直播 ──
    {
        const char* body =
            R"({"comments":[{"user":{"nickname":"路人","uid":"7","avatar_thumb":{"url_list":["https://a/7.jpg"]}},
                             "text":"说得好","digg_count":5}],
             "has_more":1,"cursor":20})";
        Str s;
        s.p = mediadl_dy_parse_comments(body);
        CHECK(contains(s.v(), "路人") && contains(s.v(), "说得好"), "dy comments 内容");
        CHECK(contains(s.v(), "\"has_more\":1") && contains(s.v(), "\"cursor\":\"20\""),
              "dy comments 分页");
    }
    {
        const char* body =
            R"({"user":{"nickname":"UP","sec_uid":"MS4w","uid":"42","follower_count":9,
                        "avatar_thumb":{"url_list":["https://a/up.jpg"]}}})";
        Str s;
        s.p = mediadl_dy_parse_user(body);
        CHECK(contains(s.v(), "UP") && contains(s.v(), "https://a/up.jpg"), "dy user 解析");
    }
    {
        const char* body =
            R"({"data":{"data":[{"id_str":"9001","title":"直播间","stream_url":{"flv_pull_url":{"HD1":"https://f/hd.flv","FULL_HD1":"https://f/fhd.flv"}},
                                 "owner":{"nickname":"主播","id_str":"7","sec_uid":"MS4wLIVE",
                                          "avatar_thumb":{"url_list":["https://a/live.jpg","https://a/2.jpg"]}}}]}})";
        Str s;
        s.p = mediadl_dy_parse_live(body);
        CHECK(contains(s.v(), "https://f/fhd.flv"), "dy live 优先 FULL_HD1");
        CHECK(contains(s.v(), "\"quality\":\"FULL_HD1\""), "dy live 画质标签");
        CHECK(contains(s.v(), "\"room_id\":\"9001\""), "dy live 房间号");
        CHECK(contains(s.v(), "\"name\":\"主播\"") && contains(s.v(), "\"sec_uid\":\"MS4wLIVE\""),
              "dy live 主播信息");
        CHECK(contains(s.v(), "\"avatar\":\"https://a/live.jpg\""), "dy live 主播头像取首地址");

        // HLS 流存在时输出 hls_url 且 stream_url 优先 HLS（无 ffmpeg 也可录制）
        const char* liveBodyHls = R"({"data":{"data":[{"title":"直播间",)"
            "\"stream_url\":{\"flv_pull_url\":{\"HD1\":\"https://f/hd.flv\"},"
            "\"hls_pull_url_map\":{\"FULL_HD1\":\"https://h/fhd.m3u8\"}}}]}}";
        Str s2;
        s2.p = mediadl_dy_parse_live(liveBodyHls);
        CHECK(contains(s2.v(), "\"hls_url\":\"https://h/fhd.m3u8\"") &&
                  contains(s2.v(), "\"stream_url\":\"https://h/fhd.m3u8\""),
              "dy live 优先 HLS");
        // 无 owner 节点时字段为空串，不影响流地址输出
        CHECK(contains(s2.v(), "\"owner\":{\"id\":\"\",\"sec_uid\":\"\",\"name\":\"\",\"avatar\":\"\"}"),
              "dy live 无 owner 兜底");
    }

    // ── B 站 WBI 签名（结构校验）──
    {
        // 真实 img/sub key 各 32 位 hex
        const char* img32 = "7cd084941338484aae1ad9425b84077c";
        const char* sub32 = "4932ccb017c52d84b7d650a847ee6b9c";
        Str s;
        s.p = mediadl_bili_wbi_sign(R"({"mid":"94697482","ps":"30"})", img32, sub32, "1700000000");
        CHECK(contains(s.v(), "mid=94697482") && contains(s.v(), "ps=30"), "wbi 参数保留");
        CHECK(contains(s.v(), "wts=1700000000"), "wbi wts");
        size_t rid = s.v().find("w_rid=");
        bool rid_ok = rid != std::string::npos && s.v().size() - rid - 6 >= 32;
        CHECK(rid_ok, "wbi w_rid 32 位");
        // 排序：mid 在 ps 前
        CHECK(s.v().find("mid=") < s.v().find("ps="), "wbi 键排序");
        // 确定性：同参数两次结果一致
        Str s2;
        s2.p = mediadl_bili_wbi_sign(R"({"mid":"94697482","ps":"30"})", img32, sub32, "1700000000");
        CHECK(s.v() == s2.v(), "wbi 确定性");
        // 已知向量（bilibili-API-collect 文档示例流程）：key 拼接截取正确
        Str m;
        m.p = mediadl_bili_wbi_sign("{}", img32, sub32, "0");
        CHECK(contains(m.v(), "w_rid="), "wbi 空参数可用");
    }

    // ── B 站解析：view / playurl / space / favlist / comments ──
    {
        const char* body =
            R"({"code":0,"data":{"bvid":"BV1AbCdeFgHi","aid":123,"cid":456,"title":"视频标题",
                "pic":"https://i/cover.jpg","desc":"简介","pubdate":1700000000,"duration":600,
                "owner":{"mid":94697482,"name":"UP主","face":"https://a/face.jpg","sign":"签名"},
                "stat":{"view":1000,"danmaku":50,"reply":20,"like":100,"share":7},
                "pages":[{"cid":456,"part":"P1"},{"cid":789,"part":"P2"}]}})";
        Str s;
        s.p = mediadl_bili_parse_view(body);
        CHECK(contains(s.v(), "BV1AbCdeFgHi") && contains(s.v(), "视频标题"), "bili view 字段");
        CHECK(contains(s.v(), "https://i/cover.jpg"), "bili view 封面");
        CHECK(contains(s.v(), "{\"cid\":\"456\",\"part\":\"P1\"}") &&
                  contains(s.v(), "{\"cid\":\"789\",\"part\":\"P2\"}"),
              "bili view 分 P");
    }
    {
        const char* body =
            R"({"code":-404,"message":"稿件不可见"})";
        Str s;
        s.p = mediadl_bili_parse_view(body);
        CHECK(contains(s.v(), "\"ok\":0") && contains(s.v(), "稿件不可见"), "bili view 错误");
    }
    {
        const char* body =
            R"({"code":0,"data":{"dash":{"video":[
                {"id":80,"bandwidth":2000000,"baseUrl":"https://v/1080.m4s"},
                {"id":64,"bandwidth":8000000,"baseUrl":"https://v/720hi.m4s","frameRate":"59.940"}],
                "audio":[{"bandwidth":320000,"baseUrl":"https://a/30280.m4s"}]}}})";
        Str s;
        s.p = mediadl_bili_parse_playurl(body);
        CHECK(contains(s.v(), "https://v/720hi.m4s"), "bili playurl 选最高带宽");
        CHECK(contains(s.v(), "\"quality\":64"), "bili playurl 画质 id");
        CHECK(contains(s.v(), "https://a/30280.m4s"), "bili playurl 音频");
        CHECK(contains(s.v(), "720P 高清"), "bili playurl 画质名");
    }
    {
        const char* body =
            R"({"code":0,"data":{"durl":[{"url":"https://f/direct.flv"}],"quality":32}})";
        Str s;
        s.p = mediadl_bili_parse_playurl(body);
        CHECK(contains(s.v(), "https://f/direct.flv"), "bili playurl durl 兜底");
    }
    {
        const char* body =
            R"({"code":0,"data":{"page":{"count":100},"list":{"vlist":[{"bvid":"BV1x","bvid2":0},
                {"bvid":"BV1y"}]}}})";
        Str s;
        s.p = mediadl_bili_parse_space(body);
        CHECK(contains(s.v(), "BV1x") && contains(s.v(), "BV1y"), "bili space bvids");
        CHECK(contains(s.v(), "\"total_pages\":4") && contains(s.v(), "\"count\":100"),
              "bili space 页数");
    }
    {
        const char* body =
            R"({"data":{"has_more":1,"medias":[{"bvid":"BV1f","title":"收藏","upper":{"name":"UPA"}}]}})";
        Str s;
        s.p = mediadl_bili_parse_favlist(body);
        CHECK(contains(s.v(), "BV1f") && contains(s.v(), "UPA"), "bili favlist");
        CHECK(contains(s.v(), "\"has_more\":1"), "bili favlist has_more");
    }
    {
        // 合集列表解析
        const char* body =
            R"({"code":0,"data":{"meta":{"name":"我的合集","total":3},"archives":[
              {"bvid":"BV1xx1","title":"第一集"},{"bvid":"BV1xx2","title":"第二集"}]}})";
        Str s;
        s.p = mediadl_bili_parse_season(body);
        CHECK(contains(s.v(), "\"ok\":1"), "bili season ok");
        CHECK(contains(s.v(), "我的合集"), "bili season 名称");
        CHECK(contains(s.v(), "BV1xx1") && contains(s.v(), "BV1xx2"),
              "bili season 分集");
        CHECK(contains(s.v(), "\"total\":3"), "bili season total");
    }
    {
        // has_more 为布尔 true 的响应（B 站实际返回布尔，as_int 必须支持）
        const char* body =
            R"({"code":0,"data":{"medias":[{"bvid":"BV1Jr15z6Eg3","title":"t"}],"has_more":true}})";
        Str s;
        s.p = mediadl_bili_parse_favlist(body);
        CHECK(contains(s.v(), "\"has_more\":1"), "bili favlist 布尔 has_more");
    }
    {
        const char* body =
            R"({"code":0,"data":{"page":{"count":1},"replies":[{"member":{"uname":"评论人","mid":5,
                "face":"https://a/5.jpg"},"content":{"message":"不错"},"like":3,"ctime":1700000000}]}})";
        Str s;
        s.p = mediadl_bili_parse_comments(body);
        CHECK(contains(s.v(), "评论人") && contains(s.v(), "不错"), "bili comments");
    }

    // ── 小红书解析 ──
    {
        std::string html =
            "<html><script>window.__INITIAL_STATE__={\"noteDetailMap\":{"
            "\"65f1a2b3c4d5e6f7a8b9c0d1\":{\"note\":{"
            "\"title\":\"笔记标题\",\"desc\":\"描述\","
            "\"user\":{\"userId\":\"5ff0e6410000000001008400\",\"nickname\":\"博主\","
            "\"avatar\":\"https://a/x.jpg\"},"
            "\"interactInfo\":{\"likedCount\":10,\"commentCount\":2,\"collectedCount\":3,"
            "\"shareCount\":1},"
            "\"imageList\":[{\"urlDefault\":\"https://img/1.jpg\"},{\"url\":\"https://img/2.webp\"}]"
            "}}}};</script></html>";
        Str s;
        s.p = mediadl_xhs_parse_note(html.c_str(), "65f1a2b3c4d5e6f7a8b9c0d1");
        CHECK(contains(s.v(), "\"ok\":1"), "xhs note ok");
        CHECK(contains(s.v(), "笔记标题"), "xhs note 标题");
        CHECK(contains(s.v(), "https://img/1.jpg") && contains(s.v(), "https://img/2.webp"),
              "xhs note 图片");
        CHECK(contains(s.v(), "\"media_type\":\"image\""), "xhs note 图文类型");
        CHECK(contains(s.v(), "博主"), "xhs note 作者");
    }
    {
        std::string html =
            "<html><script>var __INITIAL_STATE__={\"noteDetailMap\":{\"x\":{\"note\":{"
            "\"title\":\"视频笔记\",\"user\":{\"userId\":\"u1\",\"nickname\":\"n\"},"
            "\"imageList\":[{\"urlDefault\":\"https://img/c.jpg\"}],"
            "\"video\":{\"media\":{\"stream\":{\"h265\":[{\"masterUrl\":\"https://v/x.mp4\"}]}}}}"
            "}}};</script></html>";
        Str s;
        s.p = mediadl_xhs_parse_note(html.c_str(), "x");
        CHECK(contains(s.v(), "\"medias\":[{\"url\":\"https://v/x.mp4\""),
              "xhs note 视频在 medias 最前");
        CHECK(contains(s.v(), "\"media_type\":\"video\""), "xhs note 视频类型");
    }
    {
        std::string html =
            "<html><script>window.__INITIAL_STATE__={\"user\":{\"userId\":\"u9\","
            "\"nickname\":\"UP\",\"noteList\":[{\"noteId\":\"n1\"},{\"id\":\"n2\"}]}};</script>";
        Str s;
        s.p = mediadl_xhs_parse_user_page(html.c_str());
        CHECK(contains(s.v(), "\"user_id\":\"u9\"") && contains(s.v(), "\"n1\"") &&
                  contains(s.v(), "\"n2\""),
              "xhs user page");
    }

    // ── 微博解析 ──
    {
        const char* body =
            R"({"ok":1,"data":{"cards":[
              {"mblog":{"mid":"m1","isTop":true,"pics":[{"large":{"url":"https://wx.sinaimg.cn/mw690/top.jpg"}}]}},
              {"mblog":{"mid":"m2","pics":[
                 {"large_url":"https://wx.sinaimg.cn/orj1080/a.jpg"},
                 {"url":"https://wx.sinaimg.cn/thumb150/b.png"}]}},
              {"mblog":{"mid":"m3","page_info":{"media_info":{"stream_url":"https://v/1.mp4"}}}},
              {"mblog":{"mid":"m4","pics":[{"large":{"url":"https://wx.sinaimg.cn/mw690/c.jpg"}}]}}]}})";
        Str s;
        s.p = mediadl_wb_parse_index(body);
        CHECK(!contains(s.v(), "large/top.jpg"), "wb 置顶图已跳过");
        CHECK(contains(s.v(), "large/a.jpg"), "wb mw690→large 升级");
        CHECK(contains(s.v(), "large/b.png"), "wb thumb150→large 升级");
        CHECK(contains(s.v(), "https://v/1.mp4"), "wb 动态视频");
        CHECK(contains(s.v(), "\"mid\":\"m4\",\"index\":1"), "wb mid+index");
        CHECK(contains(s.v(), "\"has_more\":1"), "wb has_more");
    }
    {
        // 单条微博 statuses/show
        const char* body =
            R"({"ok":1,"data":{"text_raw":"这是一条测试微博 https://weibo.com","user":{"screen_name":"测试用户"},
              "pics":[{"large":{"url":"https://wx.sinaimg.cn/mw690/p1.jpg"}},
                      {"url":"https://wx.sinaimg.cn/thumb150/p2.png"}],
              "page_info":{"type":"video","media_info":{"playback_list":[{"play_info":{"url":"https://v/720.mp4"}}]}}}})";
        Str s;
        s.p = mediadl_wb_parse_show(body);
        CHECK(contains(s.v(), "\"ok\":1"), "wb show ok");
        CHECK(contains(s.v(), "测试微博"), "wb show 文本");
        CHECK(contains(s.v(), "测试用户"), "wb show 作者");
        CHECK(contains(s.v(), "large/p1.jpg"), "wb show 图片 large");
        CHECK(contains(s.v(), "large/p2.png"), "wb show 图片升级");
        CHECK(contains(s.v(), "https://v/720.mp4"), "wb show 视频");
        CHECK(contains(s.v(), "\"video\":\"1\""), "wb show 视频标记");
    }
    {
        const char* body = R"({"ok":0,"message":"微博不存在"})";
        Str s;
        s.p = mediadl_wb_parse_show(body);
        CHECK(contains(s.v(), "\"ok\":0") && contains(s.v(), "微博不存在"),
              "wb show 错误透传");
    }
    {
        // weibo.com ajax 单条（顶层微博对象；图片在新版只给 pic_ids，需构造 URL）
        const char* body =
            R"({"ok":true,"mblogid":"Rwdr1tPf7","text_raw":"测试动态 ​","user":{"screen_name":"某人"},
              "pic_ids":["0062GZUBgy1ik28cfeldtj31s02dcnpe","0062GZUBgy1ik28cqfyqjj31s02dcb2a"],
              "page_info":{"type":"video","media_info":{"playback_list":[{"play_info":{"url":"https://v/hd.mp4"}}]}}})";
        Str s;
        s.p = mediadl_wb_parse_ajax_show(body);
        CHECK(contains(s.v(), "\"ok\":1"), "wb ajax show ok(bool)");
        CHECK(contains(s.v(), "https://wx1.sinaimg.cn/large/0062GZUBgy1ik28cfeldtj31s02dcnpe.jpg"),
            "wb ajax show pic_ids 构造");
        CHECK(contains(s.v(), "https://v/hd.mp4"), "wb ajax show 视频");
    }
    {
        // weibo.com ajax 用户相册（扁平化 + mid 注入）
        const char* body =
            R"({"ok":1,"data":{"list":[
              {"mid":"111","pics":[{"large":{"url":"https://wx.sinaimg.cn/large/a.jpg"}}]},
              {"mid":"222","page_info":{"type":"video","media_info":{"mp4_hd_mp4":"https://v/b.mp4"}}}]}})";
        Str s;
        s.p = mediadl_wb_parse_ajax_mymblog(body);
        CHECK(contains(s.v(), "\"ok\":1"), "wb ajax mymblog ok");
        CHECK(contains(s.v(), "large/a.jpg"), "wb ajax mymblog 图");
        CHECK(contains(s.v(), "https://v/b.mp4"), "wb ajax mymblog 视频");
        CHECK(contains(s.v(), "\"mid\":\"111\""), "wb ajax mymblog mid 注入");
        CHECK(contains(s.v(), "{\"url\"") && contains(s.v(), "}{") == 0,
              "wb ajax mymblog 无缺逗号拼接");
        CHECK(contains(s.v(), "\"has_more\":1"), "wb ajax mymblog has_more");
    }

    // ── 短剧 ──
    {
        Str s;
        s.p = mediadl_hg_parse_link("https://hongguoduanju.com/player/7123456789012345678?x=1");
        CHECK(contains(s.v(), "\"platform\":\"hongguo\"") &&
                  contains(s.v(), "\"series_id\":\"7123456789012345678\""),
              "hg link hongguo /player/");
    }
    {
        Str s;
        s.p = mediadl_hg_parse_link("7123456789012345678");
        CHECK(contains(s.v(), "\"series_id\":\"7123456789012345678\""), "hg link 纯数字");
    }
    {
        Str s;
        s.p = mediadl_hg_parse_link("https://www.reelshort.com/movie/my-drama-741258963");
        CHECK(contains(s.v(), "\"platform\":\"reelshort\"") &&
                  contains(s.v(), "\"book_id\":\"741258963\"") &&
                  contains(s.v(), "\"slug\":\"my-drama\""),
              "hg link reelshort");
    }
    {
        Str s;
        s.p = mediadl_hg_parse_link("https://www.dramabox.com/drama/box123?x=1");
        CHECK(contains(s.v(), "\"platform\":\"dramabox\"") &&
                  contains(s.v(), "\"book_id\":\"box123\""),
              "hg link dramabox");
    }
    {
        std::string html =
            "<script>window._ROUTER_DATA={\"loaderData\":{\"player_page\":{\"seriesDetail\":{"
            "\"series_name\":\"红果剧名\",\"vid_list\":[\"711\",\"712\",\"713\"]}}}};</script>";
        Str s;
        s.p = mediadl_hg_parse_series("hongguo", html.c_str(), "", "");
        CHECK(contains(s.v(), "红果剧名"), "hg series hongguo 标题");
        CHECK(contains(s.v(), "\"vid\":\"711\"") && contains(s.v(), "\"vid\":\"713\""),
              "hg series hongguo 分集");
    }
    {
        std::string html =
            "<script id=\"__NEXT_DATA__\" type=\"application/json\">{\"props\":{\"pageProps\":"
            "{\"data\":{\"book_title\":\"RS剧\",\"online_base\":["
            "{\"serial_number\":\"1\",\"chapter_id\":\"c1\",\"chapter_name\":\"第一集\"},"
            "{\"serial_number\":\"2\",\"chapter_id\":\"c2\",\"chapter_name\":\"第二集\","
            "\"locked\":true}]}}}}</script>";
        Str s;
        s.p = mediadl_hg_parse_series("reelshort", html.c_str(), "741258963", "my-drama");
        CHECK(contains(s.v(), "RS剧"), "hg series reelshort 标题");
        CHECK(contains(s.v(), "reelshort:741258963:1:c1:my-drama"), "hg reelshort vid 组合");
        CHECK(!contains(s.v(), "c2"), "hg reelshort 锁定集跳过");
    }
    {
        std::string html =
            "<script id=\"__NEXT_DATA__\" type=\"application/json\">{\"props\":{\"pageProps\":{"
            "\"bookInfo\":{\"bookName\":\"DB剧\"},"
            "\"chapterList\":[{\"id\":\"k1\",\"name\":\"第一章\",\"mp4\":\"https://v/1.mp4\"},"
            "{\"id\":\"k2\",\"name\":\"第二章\",\"mp4\":\"\"}]}}}</script>";
        Str s;
        s.p = mediadl_hg_parse_series("dramabox", html.c_str(), "", "");
        CHECK(contains(s.v(), "DB剧") && contains(s.v(), "https://v/1.mp4"),
              "hg series dramabox");
        CHECK(!contains(s.v(), "k2"), "hg dramabox 无 mp4 跳过");
    }
    {
        std::string html =
            "<html><script type=\"application/ld+json\">{\"@type\":\"VideoObject\","
            "\"contentUrl\":\"https://v/ep.mp4\"}</script></html>";
        Str s;
        s.p = mediadl_hg_parse_episode("hongguo", html.c_str());
        CHECK(contains(s.v(), "https://v/ep.mp4"), "hg episode hongguo ld+json");
    }
    {
        std::string html =
            "<script id=\"__NEXT_DATA__\" type=\"application/json\">{\"props\":{\"pageProps\":"
            "{\"data\":{\"video_url\":\"https://v/rs.mp4\"}}}}</script>";
        Str s;
        s.p = mediadl_hg_parse_episode("reelshort", html.c_str());
        CHECK(contains(s.v(), "https://v/rs.mp4"), "hg episode reelshort");
    }

    // ── HLS 解析 ──
    {
        const char* m3u8 =
            "#EXTM3U\n"
            "#EXT-X-VERSION:3\n"
            "#EXT-X-STREAM-INF:BANDWIDTH=1280000,RESOLUTION=640x360\n"
            "v360.m3u8\n"
            "#EXT-X-STREAM-INF:BANDWIDTH=4128000,RESOLUTION=1920x1080\n"
            "v1080.m3u8\n";
        Str s;
        s.p = mediadl_hls_parse(m3u8, "https://cdn.example.com/live/master.m3u8");
        CHECK(contains(s.v(), "\"master\":1"), "hls master 判定");
        CHECK(contains(s.v(),
                       "https://cdn.example.com/live/v1080.m3u8"),
              "hls 选最高码率");
    }
    {
        const char* m3u8 =
            "#EXTM3U\n"
            "#EXT-X-VERSION:3\n"
            "#EXT-X-MEDIA-SEQUENCE:7\n"
            "#EXT-X-KEY:METHOD=AES-128,URI=\"key.bin\",IV=0x00112233445566778899aabbccddeeff\n"
            "seg0.ts\n"
            "seg1.ts\n"
            "#EXT-X-KEY:METHOD=NONE\n"
            "seg2.ts\n";
        Str s;
        s.p = mediadl_hls_parse(m3u8, "https://cdn.example.com/v/index.m3u8");
        CHECK(contains(s.v(), "https://cdn.example.com/v/seg0.ts"), "hls 分片绝对化");
        CHECK(contains(s.v(), "\"key_method\":\"AES-128\""), "hls 密钥方法");
        CHECK(contains(s.v(), "https://cdn.example.com/v/key.bin"), "hls 密钥 URI 绝对化");
        CHECK(contains(s.v(), "00112233445566778899aabbccddeeff"), "hls IV 保留 hex");
        CHECK(contains(s.v(), "\"key_seq\":7"), "hls media sequence 起始");
        CHECK(!contains(s.v(), "seg2.ts\",\"key_method\":\"AES-128\""), "hls NONE 后无密钥");
    }
    {
        const char* m3u8 =
            "#EXTM3U\n"
            "#EXT-X-MAP:URI=\"init.mp4\"\n"
            "s1.m4s\n";
        Str s;
        s.p = mediadl_hls_parse(m3u8, "https://cdn.example.com/v/list.m3u8");
        CHECK(contains(s.v(), "\"init\":\"https://cdn.example.com/v/init.mp4\""),
              "hls EXT-X-MAP init");
    }

    // ── AES-128 ──
    {
        // FIPS-197 附录 C.1 已知答案：AES-128
        uint8_t key[16] = {0x00, 0x01, 0x02, 0x03, 0x04, 0x05, 0x06, 0x07,
                           0x08, 0x09, 0x0a, 0x0b, 0x0c, 0x0d, 0x0e, 0x0f};
        uint8_t pt[16] = {0x00, 0x11, 0x22, 0x33, 0x44, 0x55, 0x66, 0x77,
                          0x88, 0x99, 0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff};
        uint8_t ct[16] = {0x69, 0xc4, 0xe0, 0xd8, 0x6a, 0x7b, 0x04, 0x30,
                          0xd8, 0xcd, 0xb7, 0x80, 0x70, 0xb4, 0xc5, 0x5a};
        uint8_t iv[16] = {0};
        uint8_t buf[16];
        std::memcpy(buf, ct, 16);
        uint8_t rk[11][16];
        aes128::detail::expand_key(key, rk);
        aes128::decrypt_block(buf, buf, rk);
        CHECK(std::memcmp(buf, pt, 16) == 0, "AES-128 FIPS-197 解密向量");
        // 加密往返
        auto cipher = aes128::encrypt_cbc_padded(pt, 16, key, iv);
        int n = aes128::decrypt_cbc(cipher.data(), (int)cipher.size(), key, iv);
        int real = n > 0 ? aes128::pkcs7_unpad(cipher.data(), n) : -1;
        CHECK(real == 16 && std::memcmp(cipher.data(), pt, 16) == 0, "AES-CBC 往返");
        // 任意长度（含 0）
        uint8_t data[37];
        for (int i = 0; i < 37; ++i)
            data[i] = (uint8_t)(i * 7 + 3);
        auto c2 = aes128::encrypt_cbc_padded(data, 37, key, iv);
        int n2 = aes128::decrypt_cbc(c2.data(), (int)c2.size(), key, iv);
        int real2 = n2 > 0 ? aes128::pkcs7_unpad(c2.data(), n2) : -1;
        CHECK(real2 == 37 && std::memcmp(c2.data(), data, 37) == 0, "AES-CBC 37 字节往返");
    }

    // ── HLS AES 解密（C API 级） ──
    {
        uint8_t key[16] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};
        uint8_t iv[16];
        mediadl_hls_seq_iv(7, iv);
        uint8_t data[40];
        for (int i = 0; i < 40; ++i)
            data[i] = (uint8_t)(255 - i);
        auto cipher = aes128::encrypt_cbc_padded(data, 40, key, iv);
        int real = mediadl_hls_decrypt(cipher.data(), (int)cipher.size(), key, iv);
        CHECK(real == 40 && std::memcmp(cipher.data(), data, 40) == 0,
              "mediadl_hls_decrypt + seq IV");
    }

    std::printf(g_fail == 0 ? "== 全部通过 ==\n" : "== 失败 %d 项 ==\n", g_fail);
    return g_fail == 0 ? 0 : 1;
}
