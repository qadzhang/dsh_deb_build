#!/bin/bash
# 一条命令完成全部流程：应用补丁 → 安装依赖 → 构建 AppImage → 转成 deb → 产物放入 dist。
#
# 用法：build-all.sh [选项]
#   --quick            跳过依赖安装和官方一键构建，只重新打包（改了 apps/desktop 下的源码后使用）
#   其余选项原样传给 build-appimage.sh，例如：
#     --no-third-party           不加入第三方插件
#     --without-default-plugins  应用补丁时跳过 0002（默认插件与插件市场索引）
#
# 产物：dist/ 下的 AppImage、deb 和 SHA256SUMS

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

QUICK=0
FORWARD=()
while [ $# -gt 0 ]; do
  case "$1" in
    --quick) QUICK=1; shift ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) FORWARD+=("$1"); shift ;;
  esac
done

if [ "$QUICK" = 1 ]; then
  "$PROJECT_DIR/scripts/build-appimage.sh" --mode quick "${FORWARD[@]}" || exit 1
else
  "$PROJECT_DIR/scripts/build-appimage.sh" --mode full "${FORWARD[@]}" || exit 1
fi

APPIMAGE=$(ls -t "$DIST_DIR"/deepseek-harness-*-linux-x86_64-unsigned.AppImage 2>/dev/null | head -1)
[ -n "$APPIMAGE" ] || die "dist 中没有 AppImage"
# deb 的版本号取桌面端 package.json 的 version，与 AppImage 内嵌菜单项里的一致。
VERSION=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$APP_DIR/package.json" | head -1)
[ -n "$VERSION" ] || die "读不到 apps/desktop/package.json 的版本号"
DEB="$DIST_DIR/deepseek-harness_${VERSION}-1_amd64.deb"

"$PROJECT_DIR/scripts/appimage-to-deb.sh" "$APPIMAGE" "$DEB" || die "生成 deb 失败"

write_checksums
log "全部完成，产物在 $DIST_DIR："
(cd "$DIST_DIR" && ls -l --time-style=+"%H:%M" | awk 'NR>1 && $7 != ".gitkeep" {printf "  %12s  %s  %s\n", $5, $6, $7}')
