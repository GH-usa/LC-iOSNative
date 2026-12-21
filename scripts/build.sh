#!/bin/bash
# LC-iOSNative 构建脚本：在 macOS 上用 Xcode 自带 clang 把 Sources/*.m
# 编成 arm64 动态库，同批十二包：完整版 dist/LC-iOSNative_v<VERSION>.dylib，
# 加闪退隔离变体 A对照 / B只轮询 / C完整关延后 / D空桌面不扫描 / E只建窗 /
# F只扫描不填充 / G填充占位不读图标 / H填充读图标关其余 /
# I只填网格不建Dock / J只建Dock不填网格 / K网格极简格
# （-DLCNP_VARIANT=1/2/3/4/5/6/7/8/9/10/11）。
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
OUTPUT_A="dist/LC-iOSNative_v${VERSION}_A对照.dylib"
OUTPUT_B="dist/LC-iOSNative_v${VERSION}_B只轮询.dylib"
OUTPUT_C="dist/LC-iOSNative_v${VERSION}_C完整关延后.dylib"
OUTPUT_D="dist/LC-iOSNative_v${VERSION}_D空桌面不扫描.dylib"
OUTPUT_E="dist/LC-iOSNative_v${VERSION}_E只建窗.dylib"
OUTPUT_F="dist/LC-iOSNative_v${VERSION}_F只扫描不填充.dylib"
OUTPUT_G="dist/LC-iOSNative_v${VERSION}_G填充占位不读图标.dylib"
OUTPUT_H="dist/LC-iOSNative_v${VERSION}_H填充读图标关其余.dylib"
OUTPUT_I="dist/LC-iOSNative_v${VERSION}_I只填网格不建Dock.dylib"
OUTPUT_J="dist/LC-iOSNative_v${VERSION}_J只建Dock不填网格.dylib"
OUTPUT_K="dist/LC-iOSNative_v${VERSION}_K网格极简格.dylib"

# 编一个变体：$1=LCNP_VARIANT 值，$2=产物路径，$3=说明。
# 十二包除变体宏外编译参数完全一致，保证隔离对照成立。
build_variant() {
  local variant="$1"
  local output="$2"
  local label="$3"
  echo "Variant ${variant} (${label}) -> ${output}"

  set -x
  xcrun --sdk iphoneos clang \
    -isysroot "$SDK_PATH" \
    -arch arm64 \
    -miphoneos-version-min=16.0 \
    -fobjc-arc \
    -fblocks \
    -O2 \
    -dynamiclib \
    -install_name "@rpath/LC-iOSNative.dylib" \
    -DLCNP_VARIANT="${variant}" \
    -framework UIKit \
    -framework Foundation \
    -framework CoreGraphics \
    -framework QuartzCore \
    -framework ImageIO \
    -weak_framework PhotosUI \
    -Wl,-needed_framework,Security \
    -I Sources \
    "${SOURCES[@]}" \
    -o "$output"
  local clang_status=$?
  set +x
  if [[ $clang_status -ne 0 || ! -f "$output" ]]; then
    echo "error: clang link failed for variant ${variant} (${label}, exit ${clang_status}), no dylib produced" >&2
    return 1
  fi

  # 去掉本地符号表，减小体积；失败不阻断构建。
  strip -x "$output" || true
}

build() {
  SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
  echo "SDK: ${SDK_PATH}"
  echo "Version: ${VERSION}"

  shopt -s nullglob
  SOURCES=(Sources/*.m)
  shopt -u nullglob
  if [[ ${#SOURCES[@]} -eq 0 ]]; then
    echo "error: no Objective-C sources found under Sources/" >&2
    return 2
  fi
  echo "Sources: ${SOURCES[*]}"

  # 清掉本版本旧产物，避免 artifact 混进上一批残包。
  rm -f "$OUTPUT" "$OUTPUT_A" "$OUTPUT_B" "$OUTPUT_C" "$OUTPUT_D" "$OUTPUT_E" \
    "$OUTPUT_F" "$OUTPUT_G" "$OUTPUT_H" "$OUTPUT_I" "$OUTPUT_J" "$OUTPUT_K"

  build_variant 0 "$OUTPUT" "完整版" || return 1
  build_variant 1 "$OUTPUT_A" "A对照 constructor不做事" || return 1
  build_variant 2 "$OUTPUT_B" "B只轮询 不装桌面" || return 1
  build_variant 3 "$OUTPUT_C" "C完整关延后" || return 1
  build_variant 4 "$OUTPUT_D" "D空桌面不扫描" || return 1
  build_variant 5 "$OUTPUT_E" "E只建窗 不装桌面VC" || return 1
  build_variant 6 "$OUTPUT_F" "F只扫描不填充" || return 1
  build_variant 7 "$OUTPUT_G" "G填充占位不读图标" || return 1
  build_variant 8 "$OUTPUT_H" "H填充读图标关其余" || return 1
  build_variant 9 "$OUTPUT_I" "I只填网格不建Dock" || return 1
  build_variant 10 "$OUTPUT_J" "J只建Dock不填网格" || return 1
  build_variant 11 "$OUTPUT_K" "K网格极简格" || return 1

  ls -l dist/
  echo "BUILD OK -> ${OUTPUT} ${OUTPUT_A} ${OUTPUT_B} ${OUTPUT_C} ${OUTPUT_D} ${OUTPUT_E} ${OUTPUT_F} ${OUTPUT_G} ${OUTPUT_H} ${OUTPUT_I} ${OUTPUT_J} ${OUTPUT_K}"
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
