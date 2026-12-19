#!/bin/bash
# 校验一个由 appimage-to-deb.sh 生成的 deb。
#
# 用法：verify-deb.sh <deb> <生成它的 AppImage> [工作目录]
#
# 检查五项，任何一项不过都以非零状态退出：
#   1. 包内全部文件归属 root，没有 setuid、setgid、粘滞位
#   2. md5sums 校验清单与包内文件全部吻合
#   3. /opt 下的应用文件与 AppImage 重新解压的结果逐文件一致（内容和链接目标）
#   4. 命令 /usr/bin/deepseek-harness 解析到包内的 AppRun 且可执行
#   5. 菜单项存在且 Exec 指向命令名
#
# 需要约 3 GB 临时空间，耗时约 1 分钟。默认工作目录是 cache/verify-deb，可用第三个参数指定。

set -uo pipefail

# 转成绝对路径：后面会切换到工作目录，相对路径届时失效。
DEB=$(readlink -f "${1:?用法: verify-deb.sh <deb> <AppImage> [工作目录]}")
APPIMAGE=$(readlink -f "${2:?用法: verify-deb.sh <deb> <AppImage> [工作目录]}")
PROJECT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${3:-$PROJECT_DIR/cache/verify-deb}
NAME=deepseek-harness
failures=0
pass() { echo "  通过  $*"; }
fail() { echo "  失败  $*"; failures=$((failures + 1)); }

rm -rf "$WORK"
mkdir -p "$WORK/deb" "$WORK/app"
# 后面用 readlink -f 解析出的都是绝对路径，工作目录也得是绝对的，否则第 4 项会误报。
WORK=$(readlink -f "$WORK")
dpkg-deb -x "$DEB" "$WORK/deb" && dpkg-deb -e "$DEB" "$WORK/deb/DEBIAN" || { echo "无法解包 $DEB"; exit 2; }

echo "== 控制信息"
dpkg-deb --field "$DEB" Package Version Architecture Installed-Size Depends | tr '\n' ' '
echo

echo "== 1. 文件归属与特殊权限位"
owners=$(dpkg-deb -c "$DEB" | awk '{print $2}' | sort -u | tr '\n' ' ')
special=$(dpkg-deb -c "$DEB" | awk 'substr($1, 4, 1) ~ /[sS]/ || substr($1, 7, 1) ~ /[sS]/ || substr($1, 10, 1) ~ /[tT]/ {print $1, $6}' | head -3)
[ "$owners" = "root/root " ] && pass "全部文件归属 root" || fail "存在其他归属：$owners"
[ -z "$special" ] && pass "没有 setuid、setgid、粘滞位" || fail "存在特殊权限位：$special"

echo "== 2. 校验清单"
if (cd "$WORK/deb" && md5sum --quiet -c DEBIAN/md5sums); then
  pass "md5sums 全部吻合，共 $(wc -l < "$WORK/deb/DEBIAN/md5sums") 个文件"
else
  fail "md5sums 不吻合"
fi

echo "== 3. 应用文件与 AppImage 解压结果比对"
( cd "$WORK/app" && "$APPIMAGE" --appimage-extract >/dev/null 2>&1 ) || { echo "无法解压 $APPIMAGE"; exit 2; }
hash_tree() {
  # 目录下全部普通文件和链接，按路径排序后逐项计算 sha256；对链接按其目标文件计算。
  ( cd "$1" && find . \( -type f -o -type l \) -print0 | sort -z | xargs -0 sha256sum )
}
if [ "$(hash_tree "$WORK/app/squashfs-root" | sha256sum)" = "$(hash_tree "$WORK/deb/opt/$NAME" | sha256sum)" ]; then
  pass "逐文件一致，共 $(hash_tree "$WORK/deb/opt/$NAME" | wc -l) 个文件和链接"
else
  fail "与 AppImage 解压结果不一致："
  diff <(hash_tree "$WORK/app/squashfs-root") <(hash_tree "$WORK/deb/opt/$NAME") | head -5 | sed 's/^/        /'
fi

echo "== 4. 命令链接"
target=$(readlink -f "$WORK/deb/usr/bin/$NAME")
if [ -x "$target" ] && [ "$target" = "$WORK/deb/opt/$NAME/AppRun" ]; then
  pass "/usr/bin/$NAME -> $(readlink "$WORK/deb/usr/bin/$NAME")，可解析、可执行"
else
  fail "命令链接不正确：$target"
fi

echo "== 5. 菜单项"
desktop="$WORK/deb/usr/share/applications/$NAME.desktop"
if [ -f "$desktop" ] && grep -q "^Exec=$NAME " "$desktop" && grep -q "^StartupWMClass=$NAME$" "$desktop"; then
  pass "菜单项存在：$(grep '^Exec=' "$desktop")，$(grep '^StartupWMClass=' "$desktop")"
else
  fail "菜单项缺失或内容不对"
fi

echo "图标：$(find "$WORK/deb/usr/share/icons/hicolor" -name "$NAME.png" | wc -l) 个尺寸"

rm -rf "$WORK"
[ "$failures" -eq 0 ] && echo "全部通过" || echo "有 $failures 项未通过"
[ "$failures" -eq 0 ]
