// api.cpp —— C API 实现（FFI 边界）
// 把 header-only 的算法实现包装为稳定的纯 C 接口。

#include "../include/mediadl.h"

#include <cstdlib>
#include <cstring>

#include "core/abogus.h"
#include "core/aes.h"
#include "core/json.h"
#include "core/jsonw.h"
#include "platforms/bilibili/bilibili.h"
#include "platforms/douyin/douyin.h"
#include "platforms/hongguo/hongguo.h"
#include "platforms/hls/hls.h"
#include "platforms/weibo/weibo.h"
#include "platforms/xiaohongshu/xiaohongshu.h"
#include "core/urlutil.h"

using mediadl::mediadl_strdup;
using namespace mediadl::urlutil;

// ── 内存管理 ──
void mediadl_free(char* p) {
    std::free(p);
}

// ── 版本 ──
const char* mediadl_version(void) {
    return "mediadl 0.3.0";
}

// ── 通用工具 ──
char* mediadl_url_encode(const char* input, const char* safe) {
    if (!input)
        return nullptr;
    return mediadl_strdup(abogus::percent_encode(input, safe ? safe : ""));
}

char* mediadl_extract_url(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::dy::extract_url(text));
}

char* mediadl_sanitize_filename(const char* name, int max_bytes) {
    if (!name)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::urlutil::sanitize_filename(name, max_bytes > 0 ? max_bytes : 80));
}

char* mediadl_json_get(const char* json, const char* path) {
    if (!json || !path)
        return mediadl_strdup("");
    using namespace mini_json;
    ValuePtr root = parse(json);
    if (!root)
        return mediadl_strdup("");
    ValuePtr node = resolve_path(root, path);
    if (!node)
        return mediadl_strdup("");
    return mediadl_strdup(node->as_str_or_num().c_str());
}

int mediadl_json_is_object(const char* json) {
    if (!json)
        return 0;
    using namespace mini_json;
    ValuePtr root = parse(json);
    return (root && root->type == Type::Object) ? 1 : 0;
}

int mediadl_json_has(const char* json, const char* path) {
    if (!json || !path)
        return 0;
    using namespace mini_json;
    ValuePtr root = parse(json);
    if (!root)
        return 0;
    return resolve_path(root, path) ? 1 : 0;
}

int mediadl_json_len(const char* json, const char* path) {
    if (!json || !path)
        return -1;
    using namespace mini_json;
    ValuePtr root = parse(json);
    if (!root)
        return -1;
    ValuePtr node = resolve_path(root, path);
    if (!node || node->type != Type::Array)
        return -1;
    return static_cast<int>(node->arr.size());
}

// ── 抖音 ──
char* mediadl_dy_base_params(void) {
    return mediadl_strdup(mediadl::dy::base_params_encoded());
}

char* mediadl_dy_sign(const char* query, const char* user_agent, const char* cookie) {
    if (!query || !user_agent)
        return nullptr;
    return mediadl_strdup(mediadl::dy::sign(query, user_agent, cookie ? cookie : ""));
}

char* mediadl_dy_sign_search(const char* query, const char* user_agent, const char* cookie) {
    if (!query || !user_agent)
        return nullptr;
    return mediadl_strdup(mediadl::dy::sign_search(query, user_agent, cookie ? cookie : ""));
}

char* mediadl_dy_extract_aweme_id(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::urlutil::extract_aweme_id(text));
}

char* mediadl_dy_extract_sec_uid(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::dy::extract_sec_uid(text));
}

char* mediadl_dy_extract_web_rid(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::dy::extract_web_rid(text));
}

char* mediadl_dy_parse_detail(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::dy::parse_detail(body));
}

char* mediadl_dy_parse_aweme_list(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::dy::parse_aweme_list(body));
}

char* mediadl_dy_parse_comments(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::dy::parse_comments(body));
}

char* mediadl_dy_parse_user(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::dy::parse_user(body));
}

char* mediadl_dy_parse_live(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::dy::parse_live(body));
}

// ── B 站 ──
char* mediadl_bili_wbi_sign(const char* params_json, const char* img_key, const char* sub_key,
                        const char* wts) {
    if (!params_json || !img_key || !sub_key || !wts)
        return nullptr;
    return mediadl_strdup(
        mediadl::bili::wbi_sign(params_json, img_key, sub_key, wts));
}

char* mediadl_bili_extract_bvid(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::bili::extract_bvid(text));
}

char* mediadl_bili_extract_mid(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::bili::extract_mid(text));
}

char* mediadl_bili_parse_view(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::bili::parse_view(body));
}

char* mediadl_bili_parse_playurl(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::bili::parse_playurl(body));
}

char* mediadl_bili_parse_space(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::bili::parse_space(body));
}

char* mediadl_bili_parse_favlist(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::bili::parse_favlist(body));
}

char* mediadl_bili_parse_season(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::bili::parse_season(body));
}

char* mediadl_bili_parse_comments(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::bili::parse_comments(body));
}

// ── 小红书 ──
char* mediadl_xhs_extract_note_id(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::urlutil::extract_note_id(text));
}

char* mediadl_xhs_extract_user_id(const char* text) {
    if (!text)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::xhs::extract_user_id(text));
}

char* mediadl_xhs_parse_note(const char* html, const char* note_id) {
    if (!html || !note_id)
        return mediadl_strdup("{\"ok\":0,\"error\":\"参数为空\"}");
    return mediadl_strdup(mediadl::xhs::parse_note_page(html, note_id));
}

char* mediadl_xhs_parse_user_page(const char* html) {
    if (!html)
        return mediadl_strdup("{\"ok\":0,\"error\":\"参数为空\"}");
    return mediadl_strdup(mediadl::xhs::parse_user_page(html));
}

// ── 微博 ──
char* mediadl_wb_parse_index(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::wb::parse_index(body));
}

char* mediadl_wb_parse_user_name(const char* body) {
    if (!body)
        return mediadl_strdup("");
    return mediadl_strdup(mediadl::wb::parse_user_name(body));
}

char* mediadl_wb_parse_ajax_show(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::wb::parse_ajax_show(body));
}

char* mediadl_wb_parse_ajax_mymblog(const char* body) {
    if (!body)
        return mediadl_strdup("{\"ok\":0,\"error\":\"空响应\"}");
    return mediadl_strdup(mediadl::wb::parse_ajax_mymblog(body));
}

// ── 短剧 ──
char* mediadl_hg_parse_link(const char* text) {
    if (!text)
        return mediadl_strdup("{\"ok\":0}");
    return mediadl_strdup(mediadl::hg::parse_link(text));
}

char* mediadl_hg_parse_series(const char* platform, const char* html, const char* book_id,
                          const char* slug) {
    if (!platform || !html)
        return mediadl_strdup("{\"ok\":0,\"error\":\"参数为空\"}");
    std::string p = platform;
    std::string json;
    if (p == "hongguo") {
        json = mediadl::hg::extract_router_json(html);
        if (json.empty())
            return mediadl_strdup("{\"ok\":0,\"error\":\"页面无 _ROUTER_DATA\"}");
        return mediadl_strdup(mediadl::hg::parse_series_hongguo(json));
    }
    json = mediadl::hg::extract_next_data(html);
    if (json.empty())
        return mediadl_strdup("{\"ok\":0,\"error\":\"页面无 __NEXT_DATA__\"}");
    if (p == "reelshort")
        return mediadl_strdup(mediadl::hg::parse_series_reelshort(json, book_id ? book_id : "",
                                                         slug ? slug : ""));
    return mediadl_strdup(mediadl::hg::parse_series_dramabox(json));
}

char* mediadl_hg_parse_episode(const char* platform, const char* html) {
    if (!platform || !html)
        return mediadl_strdup("{\"ok\":0,\"error\":\"参数为空\"}");
    return mediadl_strdup(mediadl::hg::parse_episode(platform, html));
}

// ── HLS ──
char* mediadl_hls_parse(const char* content, const char* base_url) {
    if (!content)
        return mediadl_strdup("{\"master\":0,\"best_variant\":\"\",\"media_sequence\":0,\"init\":\"\","
                          "\"segments\":[]}");
    return mediadl_strdup(
        mediadl::hls::parse(content, base_url ? base_url : ""));
}

int mediadl_hls_decrypt(uint8_t* data, int len, const uint8_t* key, const uint8_t* iv) {
    if (!data || !key || !iv)
        return -2;
    int n = aes128::decrypt_cbc(data, len, key, iv);
    if (n < 0)
        return n;
    int real = aes128::pkcs7_unpad(data, n);
    return real >= 0 ? real : -3;
}

void mediadl_hls_seq_iv(uint64_t seq, uint8_t* iv_out) {
    if (!iv_out)
        return;
    aes128::seq_to_iv(seq, iv_out);
}
