#!/usr/bin/env bash
# 本地一键编译：./build.sh [linux|android|all]（默认 all）
# 产物输出到 dist/：
#   MediaDownloader-linux-x64.tar.gz  解压后运行 MediaDownloader-linux-x64/media_downloader
#   MediaDownloader-android-arm64.apk adb install -r 安装（覆盖升级）
set -euo pipefail

TARGET="${1:-all}"
ROOT="$(cd "$(dirname "$0")" && pwd)"
DIST="$ROOT/dist"
mkdir -p "$DIST"

build_linux() {
  (cd "$ROOT" && flutter build linux --release --no-tree-shake-icons)
  tar -czf "$DIST/MediaDownloader-linux-x64.tar.gz" \
    -C "$ROOT/build/linux/x64/release" \
    --transform 's,^bundle,MediaDownloader-linux-x64,' bundle
  echo "✔ Linux 完成: $DIST/MediaDownloader-linux-x64.tar.gz"
}

build_android() {
  # 清理 NDK 自动下载中断留下的半截目录（缺 source.properties 会导致 CXX1101 失败）
  NDK_DIR="$HOME/Android/Sdk/ndk/29.0.14206865"
  if [ -d "$NDK_DIR" ] && [ ! -f "$NDK_DIR/source.properties" ]; then
    rm -rf "$NDK_DIR"
    echo "已清理残留的半截 NDK 目录"
  fi
  (cd "$ROOT" && flutter build apk --release --target-platform android-arm64)
  cp "$ROOT/build/app/outputs/flutter-apk/app-release.apk" \
    "$DIST/MediaDownloader-android-arm64.apk"
  echo "✔ Android 完成: $DIST/MediaDownloader-android-arm64.apk"
}

case "$TARGET" in
  linux) build_linux ;;
  android) build_android ;;
  all) build_linux; build_android ;;
  *) echo "用法: ./build.sh [linux|android|all]"; exit 1 ;;
esac
