#!/bin/bash
# LC-iOSNative 构建脚本：在 macOS 上用 Xcode 自带 clang 把 Sources/*.m
# 编成 arm64 动态库，产物 dist/LC-iOSNative_v<VERSION>.dylib。
#
# 注意：不要加 -rpath / 预置 LC_RPATH。LiveContainer 签名注入时会自己加，
# 重复的 LC_RPATH 会导致 dlopen 失败。
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
mkdir -p dist logs

VERSION="$(tr -d '[:space:]' < VERSION 2>/dev/null || true)"
if [[ -z "$VERSION" ]]; then
  echo "error: VERSION file is missing or empty" >&2
  exit 2
fi
OUTPUT="dist/LC-iOSNative_v${VERSION}.dylib"
# 变体测试包：打开 6 版与切换卡滑动 6 版同号配对，一次编 6 个
# 明确标注的包（open<打开号>-<名>_switch<切换号>-<名>），1号另
# 复制为正式包名供 workflow 校验/发布。选定后删此循环。
# OPEN_VARIANTS=single 时只编正式包（打开1号+切换1号）。

build() {
  local sdk_path
  sdk_path="$(xcrun --sdk iphoneos --show-sdk-path)"
  echo "SDK: ${sdk_path}"
  echo "Version: ${VERSION}"
  echo "Output: ${OUTPUT}"

  shopt -s nullglob
  local sources=(Sources/*.m)
  shopt -u nullglob
  if [[ ${#sources[@]} -eq 0 ]]; then
    echo "error: no Objective-C sources found under Sources/" >&2
    return 2
  fi
  echo "Sources: ${sources[*]}"

  rm -f "$OUTPUT" dist/LC-iOSNative_v"${VERSION}"_open*.dylib dist/LC-iOSNative_v"${VERSION}"_switch*.dylib
  # 每项：打开宏:打开标注:切换宏:切换标注（同号配对）
  local variants="2:1-C-base:1:1-native-stack 4:2-fast-pop:2:2-fast-slide 5:3-jelly-pop:3:3-glide 6:4-width-first:4:4-depth-stack 7:5-tilt-pop:5:5-tilt-carousel 8:6-depth-pop:6:6-parallax"
  if [[ "${OPEN_VARIANTS:-all}" == "single" ]]; then
    variants="2:1-C-base:1:1-native-stack"
  fi
  local entry
  for entry in $variants; do
  local variant="${entry%%:*}"
  local rest="${entry#*:}"
  local label="${rest%%:*}"
  rest="${rest#*:}"
  local switch_variant="${rest%%:*}"
  local switch_label="${rest#*:}"
  local variant_output="dist/LC-iOSNative_v${VERSION}_open${label}_switch${switch_label}.dylib"
  echo "Variant: open${label} switch${switch_label} -> ${variant_output}"
  set -x
  xcrun --sdk iphoneos clang \
    -DLCNP_OPEN_VARIANT="${variant}" \
    -DLCNP_SWITCHER_VARIANT="${switch_variant}" \
    -isysroot "$sdk_path" \
    -arch arm64 \
    -miphoneos-version-min=16.0 \
    -fobjc-arc \
    -fblocks \
    -Oz \
    -g0 \
    -fvisibility=hidden \
    -dynamiclib \
    -install_name "@rpath/LC-iOSNative.dylib" \
    -framework UIKit \
    -framework Foundation \
    -framework CoreGraphics \
    -framework QuartzCore \
    -framework UniformTypeIdentifiers \
    -framework LocalAuthentication \
    -framework AVFoundation \
    -framework AVKit \
    -framework ImageIO \
    -lz \
    -I Sources \
    "${sources[@]}" \
    -o "$variant_output"
  local clang_status=$?
  set +x
  if [[ $clang_status -ne 0 || ! -f "$variant_output" ]]; then
    echo "error: clang link failed (exit ${clang_status})" >&2
    return 1
  fi
  strip -x "$variant_output" || true
  if [[ "$variant" == "2" ]]; then
    cp "$variant_output" "$OUTPUT"
  fi
  done
  
  ls -l dist/
  echo "BUILD OK -> ${OUTPUT}"
}

# 编译输出同时落日志；失败时把 error: 行单独打出来，
# 供 GitHub Actions workflow 转成 ::error:: 标注。
set +e
build 2>&1 | tee logs/build.log
status=${PIPESTATUS[0]}
set -e

if [[ $status -ne 0 ]]; then
  echo "----- build failed (exit ${status}), error lines -----" >&2
  grep -E 'error:' logs/build.log | head -n 20 >&2 || true
  exit "$status"
fi
