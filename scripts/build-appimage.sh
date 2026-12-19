#!/bin/bash
# 构建 DeepSeek Harness 桌面端的 Linux x64 AppImage。
#
# 用法：build-appimage.sh [选项]
#   --mode full|quick   full（默认）：应用补丁 → 安装依赖 → 官方一键构建 → 加入第三方插件 → 重新打包 → 自检
#                       quick：假定依赖和运行时资源已就绪，只做“应用补丁 → 重新打包 → 自检”。
#                              改了 apps/desktop 下的源码后用它在几分钟内出新包。
#   --no-third-party    不加入第三方插件（dshmarket 等）
#   --repack-only       不重新装配运行时，直接构建桌面端并打包（只用于 quick 模式）
#   --no-patch          不应用补丁
#   --no-install        不安装依赖（只对 full 模式有效）
#   --without-default-plugins  应用补丁时跳过 0002（默认插件与插件市场索引）
#
# 产物：dist/deepseek-harness-<版本>-linux-x86_64-unsigned.AppImage，以及 dist/SHA256SUMS
#
# 背景说明：
# - 官方一键命令 package:desktop:linux:x64:local 会依次完成 构建 → 打本地包 → 准备运行时 →
#   准备软件包集合 → 装配 dsh 运行时 → electron-builder → 自检，产出不含第三方插件的 AppImage。
# - 第三方插件要写进“软件包集合”，而一键命令在生成集合后立刻装配运行时，中间插不进去，
#   所以加入第三方插件时要在基础构建之后把后半段单独再跑一遍。

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

MODE=full
THIRD_PARTY=1
PATCH=1
INSTALL=1
REPACK_ONLY=0
PATCH_OPTIONS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --mode) MODE=$2; shift 2 ;;
    --no-third-party) THIRD_PARTY=0; shift ;;
    --repack-only) REPACK_ONLY=1; shift ;;
    --no-patch) PATCH=0; shift ;;
    --no-install) INSTALL=0; shift ;;
    --without-default-plugins) PATCH_OPTIONS+=(--without-default-plugins); shift ;;
    -h|--help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done
case "$MODE" in full|quick) ;; *) die "--mode 只能是 full 或 quick" ;; esac
[ "$MODE" = quick ] || [ "$REPACK_ONLY" = 0 ] || die "--repack-only 只用于 quick 模式"
set -o pipefail
require_source
use_node
use_packaging_env
mkdir -p "$DIST_DIR" "$CACHE_DIR"

# 下载并校验第三方插件 tar 包。清单每行：名称 版本 下载地址 sha512校验值
# 带作用域的名称（@scope/name）存成 scope-name-version.tgz：软件包集合里的 tar 包都放在同一层目录。
fetch_third_party() {
  local name version url integrity tgz actual flat
  local -a expected=()
  while read -r name version url integrity; do
    [ -n "$name" ] || continue
    flat="${name#@}"
    tgz="$CACHE_DIR/third-party/${flat//\//-}-$version.tgz"
    expected+=("$(basename "$tgz")")
    actual=nothing
    [ -f "$tgz" ] && actual="sha512-$(openssl dgst -sha512 -binary "$tgz" | base64 -w0)"
    if [ "$actual" != "$integrity" ]; then
      log "下载 $name@$version"
      curl -fL --retry 5 --retry-all-errors --connect-timeout 20 -m 600 -o "$tgz" "$url" || die "无法下载 $url"
      actual="sha512-$(openssl dgst -sha512 -binary "$tgz" | base64 -w0)"
      [ "$actual" = "$integrity" ] || die "$tgz 校验失败：$actual"
    fi
  done < "$PROJECT_DIR/third-party-plugins.list"
  # 加入插件时会把缓存目录下的每个 tar 包都加进去，清单外的旧包要移走，否则同一个插件会出现两个版本。
  for tgz in "$CACHE_DIR"/third-party/*.tgz; do
    [ -e "$tgz" ] || continue
    actual="$(basename "$tgz")"
    if [[ " ${expected[*]} " != *" $actual "* ]]; then
      log "移除清单外的旧包 $actual"
      rm -f "$tgz"
    fi
  done
}

# 软件包集合 → 加入第三方插件 → 装配 dsh 运行时 → 去掉占位文件 → 登记第三方插件 → 核对封印。
stage_plugins() {
  fetch_third_party
  log "阶段：准备软件包集合"
  (cd "$APP_DIR" && pnpm run prepare:packages) || die "prepare:packages 失败"
  log "阶段：加入第三方插件"
  node "$PROJECT_DIR/scripts/extend-package-set.mjs" "$BUILD_DIR/package-set" "$CACHE_DIR/third-party" || die "加入第三方插件失败"
  log "阶段：装配 dsh 运行时"
  (cd "$APP_DIR" && pnpm run prepare:dsh) || die "prepare:dsh 失败"
  drop_placeholders
  log "阶段：登记第三方插件"
  node "$PROJECT_DIR/scripts/mark-bundled-plugins.mjs" "$BUILD_DIR/dsh" "$CACHE_DIR/third-party" || die "登记第三方插件失败"
  check_seal
}

# electron-builder 不把空的 .gitkeep 占位文件打进包，而打包后的校验要求包内文件与封印清单逐文件一致。
# 第三方插件 dshmarket 自带的嵌套依赖里就有这样一个文件，所以装配后先去掉，再去核对封印。
drop_placeholders() {
  local file
  while IFS= read -r file; do
    log "移除不会被打包的占位文件：${file#"$BUILD_DIR/dsh/"}"
    rm -f "$file"
  done < <(find "$BUILD_DIR/dsh" -type f -name .gitkeep -size 0 2>/dev/null)
}

check_seal() {
  log "阶段：核对运行时封印"
  (cd "$APP_DIR" && pnpm exec tsx "$PROJECT_DIR/scripts/reseal-runtime.ts" "$BUILD_DIR/dsh" "$DSH_SOURCE_DIR") || die "封印核对失败"
}

# 打包并确认运行时目录里的每个文件都进了包。有遗漏时移除这些文件、重新封印、再打包一次。
pack_and_verify() {
  local missing round
  for round in 1 2; do
    log "阶段：electron-builder 打包（第 $round 次）"
    (cd "$APP_DIR" && pnpm exec electron-builder --config electron-builder.config.mjs --linux --x64 --publish never) || die "electron-builder 失败"
    missing=$(node "$PROJECT_DIR/scripts/package-diff.mjs" "$BUILD_DIR/dsh" "$ARTIFACT_DIR/linux-unpacked/resources/app.asar")
    [ -z "$missing" ] && return 0
    if [ "$round" = 2 ]; then
      die "重新打包后仍有文件没有进入包内：$(echo "$missing" | tr '\n' ' ')"
    fi
    warn "以下文件没有进入打包结果，将从运行时目录移除后重新封印并重新打包："
    echo "$missing" | sed 's/^/    /'
    while IFS= read -r file; do rm -f "$BUILD_DIR/dsh/$file"; done <<< "$missing"
    check_seal
  done
}

# 把产物复制到 dist，并重写全部产物的校验值。
collect() {
  local appimage
  appimage=$(ls -t "$ARTIFACT_DIR"/deepseek-harness-*-linux-x86_64-unsigned.AppImage 2>/dev/null | head -1)
  [ -n "$appimage" ] || die "找不到 AppImage 产物"
  cp -f "$appimage" "$DIST_DIR/${appimage##*/}"
  write_checksums
  log "产物：$DIST_DIR/${appimage##*/}"
  log "校验值：$(sha256_of "$DIST_DIR/${appimage##*/}")"
}

log "模式：$MODE；第三方插件：$THIRD_PARTY；源码：$DSH_SOURCE_DIR"

if [ "$PATCH" = 1 ]; then
  "$PROJECT_DIR/scripts/apply-patches.sh" "${PATCH_OPTIONS[@]}" || die "应用补丁失败"
fi

if [ "$MODE" = full ]; then
  if [ "$INSTALL" = 1 ]; then
    "$PROJECT_DIR/scripts/install-deps.sh" || die "依赖安装失败"
  fi
  log "阶段：官方一键构建（首次需要下载 Electron、Node、CPython 等运行时资源）"
  (cd "$DSH_SOURCE_DIR" && pnpm run package:desktop:linux:x64:local) || die "官方一键构建失败"
  if [ "$THIRD_PARTY" = 0 ]; then
    collect
    exit 0
  fi
fi

if [ "$THIRD_PARTY" = 1 ] && [ "$REPACK_ONLY" = 0 ]; then
  stage_plugins
fi

log "阶段：构建桌面端"
(cd "$DSH_SOURCE_DIR" && pnpm --filter @deepseek-ai/dsh-desktop run build) || die "桌面端构建失败"
pack_and_verify
log "阶段：打包后自检"
(cd "$APP_DIR" && pnpm exec tsx scripts/smoke-packaged-runtime.ts --unsigned) || die "打包后自检失败"

collect
log "完成"
