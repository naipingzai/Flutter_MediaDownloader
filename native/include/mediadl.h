// mediadl.h —— C++ 核心 C API（Dart FFI 的唯一边界）
//
// 设计原则：
//   1. 纯 C ABI，任何语言可直接绑定
//   2. 核心只提供"算法服务"：签名 / 编解码 / 解析 / 工具（无网络、无文件 IO）
//   3. 所有返回的字符串（char*）必须用 mediadl_free() 释放；静态串（const char*）不释放
//   4. 线程安全：全部为无状态纯函数
//   5. 结构化结果统一为 JSON 文本；{"ok":0,"error":"..."} 表示失败
#ifndef MEDIADL_H
#define MEDIADL_H

#include <stdint.h>

#if defined(_WIN32)
#define MEDIADL_API __declspec(dllexport)
#else
#define MEDIADL_API
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* ---------- 内存管理 ---------- */

/* 释放由本库返回的字符串 */
MEDIADL_API void mediadl_free(char* p);

/* ---------- 版本 ---------- */

MEDIADL_API const char* mediadl_version(void);

/* ---------- 通用工具 ---------- */

/* 百分号编码（safe: 额外不转义的字符集），失败返回 NULL */
MEDIADL_API char* mediadl_url_encode(const char* input, const char* safe);

/* 百分号解码，失败返回 NULL */
MEDIADL_API char* mediadl_url_decode(const char* input);

/* 相对 URL → 绝对 URL（hls resolve_url） */
MEDIADL_API char* mediadl_url_resolve(const char* base, const char* rel);

/* 从分享文案提取第一个 http(s) URL；找不到返回 "" */
MEDIADL_API char* mediadl_extract_url(const char* text);

/* 文件名清理：非法字符 → '_'、UTF-8 边界截断 */
MEDIADL_API char* mediadl_sanitize_filename(const char* name, int max_bytes);

/* JSON 点路径取值（只读）。找不到返回 "" */
MEDIADL_API char* mediadl_json_get(const char* json, const char* path);

/* ---------- 抖音 ---------- */

/* 公共参数串（BASE_PARAMS，已编码） */
MEDIADL_API char* mediadl_dy_base_params(void);

/*
 * 完整签名：query 末尾附加 uifid（cookie 大小写不敏感提取，缺失随机 UUID）
 * 与 msToken，再 normalize → a_bogus → web_sign。返回最终 query。
 */
MEDIADL_API char* mediadl_dy_sign(const char* query, const char* user_agent, const char* cookie);

/* 仅 a_bogus + msToken（搜索接口用） */
MEDIADL_API char* mediadl_dy_sign_search(const char* query, const char* user_agent, const char* cookie);

/* 分享文案提取 aweme_id（15 位以上数字）；找不到返回 "" */
MEDIADL_API char* mediadl_dy_extract_aweme_id(const char* text);

/* 作者主页链接提取 sec_user_id */
MEDIADL_API char* mediadl_dy_extract_sec_uid(const char* text);

/* 合集链接提取 mix_id */
MEDIADL_API char* mediadl_dy_extract_mix_id(const char* text);

/* 直播间链接提取 web_rid */
MEDIADL_API char* mediadl_dy_extract_web_rid(const char* text);

/* 详情接口响应解析 → {"ok":1,"work":{...}} / {"ok":0,"error":...} */
MEDIADL_API char* mediadl_dy_parse_detail(const char* body);

/* 列表接口响应（aweme_list[] / data[].aweme_info）→ {"ok":1,"works":[...]} */
MEDIADL_API char* mediadl_dy_parse_aweme_list(const char* body);

/* 评论接口响应 → {"ok":1,"comments":[...],"has_more":0/1,"cursor":"..."} */
MEDIADL_API char* mediadl_dy_parse_comments(const char* body);

/* 用户资料接口响应 → {"ok":1,"author":{...}} */
MEDIADL_API char* mediadl_dy_parse_user(const char* body);

/* 直播间接口响应 → {"ok":1,"title","stream_url","quality"} */
MEDIADL_API char* mediadl_dy_parse_live(const char* body);

/* ---------- B 站 ---------- */

/*
 * WBI 签名。params_json: {"k":"v",...}；wts: 秒级时间戳（测试可传固定值）。
 * 返回 "k=v&...&wts=..&w_rid=.."。
 */
MEDIADL_API char* mediadl_bili_wbi_sign(const char* params_json, const char* img_key, const char* sub_key,
                        const char* wts);

/* 文本提取 BV 号（BV + 12 位字母数字） */
MEDIADL_API char* mediadl_bili_extract_bvid(const char* text);

/* 空间链接/纯数字提取 UP 主 mid */
MEDIADL_API char* mediadl_bili_extract_mid(const char* text);

/* 视频详情响应 → {"ok":1,"work":{...,pages:[{cid,part}]}} */
MEDIADL_API char* mediadl_bili_parse_view(const char* body);

/* 播放地址响应 → {ok,video,audio,quality,quality_name,frame_rate,available} */
MEDIADL_API char* mediadl_bili_parse_playurl(const char* body);

/* 空间投稿响应 → {ok,bvids[],total_pages,count} */
MEDIADL_API char* mediadl_bili_parse_space(const char* body);

/* 收藏夹响应 → {ok,items[{bvid,title,up}],has_more} */
MEDIADL_API char* mediadl_bili_parse_favlist(const char* body);

/* 合集/系列列表响应 → {ok,name,total,items[{bvid,title}]} */
MEDIADL_API char* mediadl_bili_parse_season(const char* body);

/* 评论响应 → {ok,comments[...],count} */
MEDIADL_API char* mediadl_bili_parse_comments(const char* body);

/* ---------- 小红书 ---------- */

/* 分享文本提取笔记 ID（20 位以上 hex） */
MEDIADL_API char* mediadl_xhs_extract_note_id(const char* text);

/* 作者主页链接提取 userId */
MEDIADL_API char* mediadl_xhs_extract_user_id(const char* text);

/* 笔记页 HTML → {"ok":1,"work":{...}} */
MEDIADL_API char* mediadl_xhs_parse_note(const char* html, const char* note_id);

/* 作者主页 HTML → {"ok":1,"user_id","nickname","notes":[...]} */
MEDIADL_API char* mediadl_xhs_parse_user_page(const char* html);

/* ---------- 微博 ---------- */

/* getIndex 一页响应 → {ok,items[{url,video,mid,index}],has_more} */
MEDIADL_API char* mediadl_wb_parse_index(const char* body);

/* uid→昵称接口响应 → screen_name（失败 ""） */
MEDIADL_API char* mediadl_wb_parse_user_name(const char* body);

/* 单条微博 statuses/show 响应 → {ok,text,author,items[{url,video,index}]} */
MEDIADL_API char* mediadl_wb_parse_show(const char* body);

/* weibo.com ajax：单条 /ajax/statuses/show（顶层微博对象）
 * → {ok,text,author,items[{url,video,index}]} */
MEDIADL_API char* mediadl_wb_parse_ajax_show(const char* body);

/* weibo.com ajax：用户相册 /ajax/statuses/mymblog
 * → {ok,items[{url,video,mid,index}],has_more} */
MEDIADL_API char* mediadl_wb_parse_ajax_mymblog(const char* body);

/* ---------- 短剧 ---------- */

/* 链接识别 → {ok,platform,series_id,book_id,slug} */
MEDIADL_API char* mediadl_hg_parse_link(const char* text);

/*
 * 剧集页 HTML 解析（自动提取内嵌 JSON）。
 * platform: hongguo / reelshort / dramabox；book_id、slug 仅 reelshort 需要。
 * → {ok,platform,title,eps:[{vid,title,url}]}
 */
MEDIADL_API char* mediadl_hg_parse_series(const char* platform, const char* html, const char* book_id,
                          const char* slug);

/* 单集页 HTML → {ok,url}（红果 ld+json / ReelShort __NEXT_DATA__） */
MEDIADL_API char* mediadl_hg_parse_episode(const char* platform, const char* html);

/* ---------- HLS / m3u8 ---------- */

/*
 * m3u8 内容解析。
 * → {master,best_variant,media_sequence,init,
 *    segments:[{url,key_method,key_uri,key_iv,key_seq}...]}
 * key_iv 为 hex 串（无 0x）；为空时用 key_seq 大端 16 字节作 IV。
 */
MEDIADL_API char* mediadl_hls_parse(const char* content, const char* base_url);

/*
 * AES-128-CBC 解密（原地）。len 必须为 16 的倍数。
 * 返回 PKCS7 去填充后的明文长度；失败返回负数。
 */
MEDIADL_API int mediadl_hls_decrypt(uint8_t* data, int len, const uint8_t* key, const uint8_t* iv);

/* seq → 16 字节大端 IV（HLS 无显式 IV 时） */
MEDIADL_API void mediadl_hls_seq_iv(uint64_t seq, uint8_t* iv_out);

#ifdef __cplusplus
} // extern "C"
#endif

#endif // MDLCORE_H
