#!/usr/bin/env bash
# 一键编译所有平台：代码检查 → Dart 测试 → C++ 核心自测 → Linux 桌面 → Android APK
#
# 用法：
#   ./tool/build_all.sh                 # 全流程（默认 release）
#   ./tool/build_all.sh --skip-tests    # 跳过 analyze/test，直接编译
#   ./tool/build_all.sh --skip-native   # 跳过 C++ 核心构建与自测
#   ./tool/build_all.sh --skip-linux    # 跳过 Linux 桌面
#   ./tool/build_all.sh --skip-android  # 跳过 Android APK
#   ./tool/build_all.sh --debug         # debug 而非 release（release 必须带
#                                       # --no-tree-shake-icons，脚本始终带上）
#   ./tool/build_all.sh --dist          # 产物收集到 dist/（Linux 打 tar.gz）
#
# 产物位置：
#   Linux   build/linux/x64/<mode>/bundle/media_downloader（bundle 目录可直接分发）
#   Android build/app/outputs/flutter-apk/app-<mode>.apk
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

MODE=release
SKIP_TESTS=0 SKIP_NATIVE=0 SKIP_LINUX=0 SKIP_ANDROID=0 DIST=0
for arg in "$@"; do
  case "$arg" in
    --debug) MODE=debug ;;
    --skip-tests) SKIP_TESTS=1 ;;
    --skip-native) SKIP_NATIVE=1 ;;
    --skip-linux) SKIP_LINUX=1 ;;
    --skip-android) SKIP_ANDROID=1 ;;
    --dist) DIST=1 ;;
    -h|--help) grep '^#' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "未知参数: $arg（--help 查看用法）" >&2; exit 2 ;;
  esac
done

step() { printf '\n\033[1;36m════ %s ════\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m✔ %s\033[0m\n' "$*"; }

command -v flutter >/dev/null || { echo "未找到 flutter 命令" >&2; exit 1; }

# ── 0. 代码检查 + 测试（改动门槛：analyze 0 issue，测试全过）──
if [ "$SKIP_TESTS" -eq 0 ]; then
  step "flutter analyze"
  flutter analyze
  ok "analyze 0 issue"

  step "flutter test"
  # C++ 核心自测用例（live_probe_test）经 FFI 加载 libmediadl.so
  if [ -f native/build/libmediadl.so ]; then
    LD_LIBRARY_PATH="$ROOT/native/build${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" flutter test
  else
    flutter test
  fi
  ok "Dart 测试全部通过"
fi

# ── 1. C++ 核心库 mediadl：构建 + 自测（ctest）──
if [ "$SKIP_NATIVE" -eq 0 ]; then
  step "native/mediadl（C++ 核心）"
  cmake -S native -B native/build -DCMAKE_BUILD_TYPE=Release >/dev/null
  cmake --build native/build -j"$(nproc)"
  ctest --test-dir native/build --output-on-failure
  ok "mediadl 自测通过"
fi

ARTIFACTS=()

# ── 2. Linux 桌面（GTK bundle，含 libmediadl.so）──
if [ "$SKIP_LINUX" -eq 0 ]; then
  step "Linux 桌面（$MODE）"
  # release 图标摇树会误删用到的字形（界面出现乱码方块），必须带 --no-tree-shake-icons
  flutter build linux --"$MODE" --no-tree-shake-icons
  BUNDLE="$ROOT/build/linux/x64/$MODE/bundle"
  [ -x "$BUNDLE/media_downloader" ] || { echo "Linux 产物缺失：$BUNDLE" >&2; exit 1; }
  ARTIFACTS+=("$BUNDLE")
  ok "Linux bundle：$BUNDLE"
fi

# ── 3. Android APK（gradle externalNativeBuild 自动编入各 ABI 的 mediadl）──
if [ "$SKIP_ANDROID" -eq 0 ]; then
  step "Android APK（$MODE）"
  flutter build apk --"$MODE" --no-tree-shake-icons
  APK="$ROOT/build/app/outputs/flutter-apk/app-$MODE.apk"
  [ -f "$APK" ] || { echo "Android 产物缺失：$APK" >&2; exit 1; }
  ARTIFACTS+=("$APK")
  ok "Android APK：$APK"
fi

# ── 4. 产物收集（--dist）：dist/ 下按日期归档 ──
if [ "$DIST" -eq 1 ]; then
  step "收集产物到 dist/"
  STAMP="$(date +%Y%m%d-%H%M%S)"
  DIST_DIR="$ROOT/dist/$STAMP"
  mkdir -p "$DIST_DIR"
  for a in "${ARTIFACTS[@]}"; do
    case "$a" in
      *.apk) cp "$a" "$DIST_DIR/media_downloader-android-$MODE.apk" ;;
      *bundle*) tar -C "$(dirname "$a")" -czf \
        "$DIST_DIR/media_downloader-linux-x64-$MODE.tar.gz" "$(basename "$a")" ;;
    esac
  done
  ARTIFACTS=("$DIST_DIR")
  ok "已归档：$DIST_DIR"
fi

# ── 汇总 ──
step "编译完成"
for a in "${ARTIFACTS[@]}"; do
  if [ -d "$a" ]; then
    printf '  %-8s %s\n' "[目录]" "$a"
  else
    printf '  %-8s %s (%s)\n' "[文件]" "$a" "$(du -h "$a" | cut -f1)"
  fi
done
