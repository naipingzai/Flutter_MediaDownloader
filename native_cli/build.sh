#!/usr/bin/env bash
# 编译 MediaDownloader 统一命令行工具（静态 musl 单文件，x64 / arm64）
#
# 用法:
#   ./build.sh                编译全部架构（x64 + arm64）
#   ./build.sh x64            仅编译 x64
#   ./build.sh arm64          仅编译 arm64（可在 Android 运行）
#   ./build.sh --clean        清理产物与本地工具链
#
# 产物: bin/media-downloader-cli-<arch> 与 bin/ffmpeg-<arch>

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
NATIVE_DIR="$(cd "$ROOT_DIR/../native" && pwd)"
BUILD_DIR="$ROOT_DIR/build"
BIN_DIR="$ROOT_DIR/bin"

OPENSSL_VER="openssl-3.0.15"
CARES_VER="c-ares-1.34.5"
CURL_VER="curl-8.11.1"
CXXFLAGS="-std=c++17 -O2"

SOURCES=(
    "$ROOT_DIR/src/main.cpp"
    "$NATIVE_DIR/src/api.cpp"
)

log_info() { printf '\033[36m%s\033[0m\n' "$*"; }
log_warn() { printf '\033[33m%s\033[0m\n' "$*" >&2; }
log_err()  { printf '\033[31m%s\033[0m\n' "$*" >&2; }

arch_vars() {
    local arch="$1"
    case "$arch" in
        x64)
            TARGET_STATIC="x86_64-linux-musl"
            OPENSSL_CONF="linux-x86_64"
            FFMPEG_URL="https://www.johnvansickle.com/ffmpeg/releases/ffmpeg-release-amd64-static.tar.xz"
            ;;
        arm64)
            TARGET_STATIC="aarch64-linux-musl"
            OPENSSL_CONF="linux-aarch64"
            FFMPEG_URL="https://www.johnvansickle.com/ffmpeg/releases/ffmpeg-release-arm64-static.tar.xz"
            ;;
        *)
            log_err "未知架构: $arch（仅支持 x64 / arm64）"
            exit 1
            ;;
    esac
    TOOLDIR="$BUILD_DIR/.tools/$arch"
    OUT="$BIN_DIR/media-downloader-cli-$arch"
    export ZIG_GLOBAL_CACHE_DIR="$TOOLDIR/zig-global-cache"
    export ZIG_LOCAL_CACHE_DIR="$TOOLDIR/zig-cache"
}

ensure_mamba() {
    [ -x "$TOOLDIR/mamba/bin/micromamba" ] && return 0
    command -v curl >/dev/null 2>&1 || { log_err "需要 curl"; exit 1; }
    mkdir -p "$TOOLDIR/mamba/bin"
    log_info "下载 micromamba ..."
    curl -Ls https://micro.mamba.pm/api/micromamba/linux-64/latest \
        | tar -xj -C "$TOOLDIR/mamba/bin" --strip-components=1 bin/micromamba
    chmod +x "$TOOLDIR/mamba/bin/micromamba"
}

ensure_zig() {
    [ -x "$TOOLDIR/tools/bin/zig" ] && return 0
    ensure_mamba
    log_info "下载 zig ..."
    MAMBA_ROOT_PREFIX="$TOOLDIR/mamba" "$TOOLDIR/mamba/bin/micromamba" \
        create -y -p "$TOOLDIR/tools" -c conda-forge zig
}

build_from_source() {
    local pkg="$1" url="$2" cmd="$3"
    local work="$TOOLDIR/build" dl="$TOOLDIR/dl"
    mkdir -p "$work" "$dl"
    [ -f "$dl/$pkg.tar.gz" ] || curl -sSLo "$dl/$pkg.tar.gz" "$url"
    [ -d "$work/$pkg" ] || tar xzf "$dl/$pkg.tar.gz" -C "$work"
    ( cd "$work/$pkg"
      make clean >/dev/null 2>&1 || true
      eval "$cmd"
    )
}

setup_static_deps() {
    local arch="$1"
    local prefix="$TOOLDIR/static"
    [ -f "$prefix/lib/libcurl.a" ] && [ -f "$prefix/lib/libssl.a" ] && [ -f "$prefix/lib/libcares.a" ] && {
        log_info "$arch 静态依赖已存在，跳过"; return 0; }
    ensure_zig
    log_info "构建 $arch 静态依赖（OpenSSL + c-ares + curl）..."
    local zig="$TOOLDIR/tools/bin/zig"
    local cc="$zig cc -target $TARGET_STATIC"
    local cxx="$zig c++ -target $TARGET_STATIC"
    local jobs; jobs=$(nproc 2>/dev/null || echo 4)

    build_from_source "$OPENSSL_VER" "https://www.openssl.org/source/$OPENSSL_VER.tar.gz" \
        "CC='$cc' CXX='$cxx' ./Configure $OPENSSL_CONF no-shared no-asm no-tests --libdir=lib --prefix='$prefix' --openssldir='$prefix/ssl' >/dev/null && make -j$jobs build_libs >/dev/null && make install_dev >/dev/null"

    build_from_source "$CARES_VER" "https://github.com/c-ares/c-ares/releases/download/v1.34.5/$CARES_VER.tar.gz" \
        "CC='$cc' CXX='$cxx' ./configure --host=$TARGET_STATIC --prefix='$prefix' --disable-shared --enable-static >/dev/null && make -j$jobs >/dev/null && make install >/dev/null"

    build_from_source "$CURL_VER" "https://curl.se/download/$CURL_VER.tar.gz" \
        "CC='$cc' CXX='$cxx' ./configure --host=$TARGET_STATIC --prefix='$prefix' --with-openssl='$prefix' --enable-ares='$prefix' --disable-shared --enable-static --disable-ldap --disable-ldaps --without-libidn2 --without-libpsl --without-brotli --without-zstd --without-zlib --without-nghttp2 --without-librtmp --disable-threaded-resolver --enable-ipv6 >/dev/null && make -j$jobs >/dev/null && make install >/dev/null"

    log_info "$arch 静态依赖完成"
}

ensure_ffmpeg() {
    local arch="$1"
    local ff="$BIN_DIR/ffmpeg-$arch"
    [ -x "$ff" ] && { log_info "ffmpeg 已存在: $ff"; return 0; }
    log_info "下载 $arch 全功能静态 ffmpeg ..."
    mkdir -p "$TOOLDIR" "$BIN_DIR"
    local tmp="$TOOLDIR/ffmpeg-dl.tar.xz"
    local ext="$TOOLDIR/ffmpeg-tmp"
    curl -fsSL --connect-timeout 20 --max-time 300 --retry 3 -o "$tmp" "$FFMPEG_URL" || {
        log_warn "ffmpeg 下载失败（可手动放置 ffmpeg 到 $ff）"; return 1; }
    rm -rf "$ext"; mkdir -p "$ext"
    tar xJf "$tmp" -C "$ext" || {
        log_warn "ffmpeg 解压失败"; rm -rf "$ext" "$tmp"; return 1; }
    local bin; bin=$(find "$ext" -type f -name ffmpeg | head -1)
    [ -z "$bin" ] && { log_warn "压缩包中未找到 ffmpeg"; rm -rf "$ext" "$tmp"; return 1; }
    cp "$bin" "$ff"; chmod +x "$ff"
    rm -rf "$ext" "$tmp"
    log_info "ffmpeg 已就绪: $ff"
}

build_arch() {
    local arch="$1"
    arch_vars "$arch"
    setup_static_deps "$arch"
    local prefix="$TOOLDIR/static"
    local zig="$TOOLDIR/tools/bin/zig"
    mkdir -p "$BIN_DIR"
    log_info "编译统一命令行工具 $arch（静态 musl）..."
    "$zig" c++ -target "$TARGET_STATIC" -static $CXXFLAGS \
        -o "$OUT" "${SOURCES[@]}" \
        "-I$ROOT_DIR/src" "-I$NATIVE_DIR/include" \
        "-I$prefix/include" "-L$prefix/lib" \
        -lcurl -lssl -lcrypto -lcares
    ensure_ffmpeg "$arch" || true
    log_info "完成: $OUT"
    file "$OUT" 2>/dev/null || true
    printf '  动态依赖: '
    if readelf -d "$OUT" 2>/dev/null | grep -q NEEDED; then echo "有"; else echo "无（完全静态）"; fi
}

do_clean() {
    rm -rf "$BIN_DIR" "$BUILD_DIR"
    log_info "已清理 native_cli 产物与工具链"
}

TARGET="all"
CLEAN=0
for arg in "$@"; do
    case "$arg" in
        --clean|clean) CLEAN=1 ;;
        x64|arm64|all) TARGET="$arg" ;;
        --help|-h)
            sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
            exit 0 ;;
        *)
            log_err "未知参数: $arg"
            exit 1 ;;
    esac
done

if [ "$CLEAN" = "1" ]; then
    do_clean
    exit 0
fi

case "$TARGET" in
    x64) build_arch x64 ;;
    arm64) build_arch arm64 ;;
    all) build_arch x64; build_arch arm64 ;;
esac
