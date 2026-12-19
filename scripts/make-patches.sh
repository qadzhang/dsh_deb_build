#!/bin/bash
# 从 DeepSeek Harness 源码工作区的未提交改动，重新生成 patches/ 下的补丁。
#
# 用法：make-patches.sh [--repo 源码目录]
#
# 只读取工作区：不暂存、不提交、不改动索引。补丁基线是当前 HEAD；
# 把补丁提交到本项目时，请在文档里记下对应的 HEAD 提交号。
#
# 补丁是层叠的：每个补丁只包含它自己的改动，以“基线 + 它前面的补丁”为参照，
# 所以几个补丁改到同一个文件时，也能按编号顺序依次应用。

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) DSH_SOURCE_DIR=$(readlink -f "$2"); shift 2 ;;
    -h|--help) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done
require_source
cd "$DSH_SOURCE_DIR"

# 0001：Linux 窗口（隐藏菜单栏、窗口图标与窗口类名）和系统托盘。
WINDOW_TRAY_FILES=(
  apps/desktop/README.i18n.yaml
  apps/desktop/README.md
  apps/desktop/README.zh.md
  apps/desktop/electron-builder.config.d.mts
  apps/desktop/package.json
  apps/desktop/scripts/electron-builder-config.mjs
  apps/desktop/scripts/render-tray-icon.ts
  apps/desktop/src/main.ts
  apps/desktop/src/tray.ts
  apps/desktop/src/welcome-window.ts
  apps/desktop/tests/installer-packaging.spec.ts
  apps/desktop/tests/main-startup.spec.ts
  apps/desktop/tests/tray-icon.spec.ts
  apps/desktop/tests/tray.spec.ts
  apps/desktop/tests/welcome-startup.spec.ts
  apps/desktop/tests/welcome-window.spec.ts
  apps/desktop/src/icon-path.ts
  apps/desktop/resources/tray-linux.png
)
# 0002：新用户默认启用的官方插件包，以及插件市场的榜单索引。
DEFAULT_PLUGIN_FILES=(
  apps/desktop/src/project-manager.ts
  packages/experimental/plugin-market-bundle/cordis.patch.yml
)
# 0003：界面到后台服务的本机请求，在连接被掐断后自动重发（只限确认只做读取的路由）。
RESILIENCE_FILES=(
  apps/desktop/README.i18n.yaml
  apps/desktop/README.md
  apps/desktop/README.zh.md
  apps/desktop/src/host-reads.ts
  apps/desktop/src/transient-retry.ts
  apps/desktop/src/web-document.ts
  apps/desktop/src/welcome-backend.ts
  apps/desktop/tests/host-reads.spec.ts
  apps/desktop/tests/transient-retry.spec.ts
  apps/desktop/tests/web-document.spec.ts
  apps/desktop/tests/welcome-host.spec.ts
)

# 0004：Office 预览的中日韩字体。二进制 DOC/XLS/PPT 声明的字体读不出来，引擎在 Linux 上又不使用系统字体，
# 汉字全是空白；让 office-kit 透传引擎的 initialFontFamilies，并在应用配置里列出一组常见的中日韩字体族。
OFFICE_FONT_FILES=(
  docs/config-catalog.md
  docs/config-catalog.zh.md
  packages/bundle/web-app/cordis.patch.yml
  packages/document/office-kit/README.i18n.yaml
  packages/document/office-kit/README.md
  packages/document/office-kit/README.zh.md
  packages/document/office-kit/src/index.ts
  packages/document/office-kit/tests/provider.spec.ts
)

# 0005：把官方的 Linux 电脑操作驱动（实验性包，上游没有编进任何发行版）按“自带、默认关闭”的可选插件并入。
# 驱动自己声明成一个插件包（图标、组合文件、仅限 Linux），名字进官方的可选插件清单和“更多 / 实验”名单，
# 再由命令行包把它带进软件包集合。用户在插件页里自己打开，默认不启用。
# 另外让驱动把 SDK 的库路径指到 asar 解包目录：桌面版把运行时打进 asar 包，动态加载器读不了包里的路径。
COMPUTER_USE_FILES=(
  apps/cli/package.json
  packages/experimental/computer-use-cua-driver-native/cordis.patch.yml
  packages/experimental/computer-use-cua-driver-native/icon.svg
  packages/experimental/computer-use-cua-driver-native/package.json
  packages/experimental/computer-use-cua-driver-native/src/index.ts
  packages/experimental/computer-use-cua-driver-native/tests/unpacked-path.spec.ts
  packages/util/official-bundles/src/bundles.ts
  packages/util/official-bundles/src/plugin-manager.ts
  pnpm-lock.yaml
)

# 0006：插件页列出安装自带的三方插件。三方插件由构建脚本装进运行时并登记进安装清单以后，在上游的插件页里
# 既不算“官方的可选插件”也不算“用户安装的”，不会被列出；把“安装自带的”也算进列出条件。
PLUGIN_LIST_FILES=(
  packages/client/ui-plugin-manager/src/client/PluginManagerPage.tsx
)

# 生成一个层叠的补丁。先把此前的补丁依次应用到一份临时索引上作为参照，再把本补丁涉及的文件
# 换成工作区里的版本，两棵树的差异就是本补丁。临时索引用完即删，真正的索引不受影响。
#
# 工作区里是全部补丁改动的合集。同一个文件被几个补丁列出的时候，较早的补丁保留它已经记录的版本
# （取自现有的补丁文件），较晚的补丁承担差异；否则先生成的补丁会把后加的改动也吸收进去。
#
# 用法：stacked_patch <输出文件> <本补丁的文件列表> <后面补丁的文件列表> [此前的补丁文件...]
#   两个文件列表都是数组名；没有共享文件时，后面的列表可以是空数组。
stacked_patch() {
  local out=$1
  local -n files=$2 later=$3   # 用命名引用取整个数组，需要 bash 4.3 以上
  shift 3
  local index; index=$(mktemp -d)/index
  GIT_INDEX_FILE=$index git read-tree HEAD || die "无法读取 HEAD"
  local patch
  for patch in "$@"; do
    GIT_INDEX_FILE=$index git apply --cached "$patch" 2>/dev/null || die "无法把 $(basename "$patch") 应用到临时索引：补丁之间可能互相冲突"
  done
  local base; base=$(GIT_INDEX_FILE=$index git write-tree) || die "write-tree 失败"
  local file includes=()
  for file in "${files[@]}"; do
    case " ${later[*]} " in *" $file "*) includes+=(--include="$file") ;; esac
  done
  if [ ${#includes[@]} -gt 0 ]; then
    [ -f "$out" ] || die "$out 不存在，无法确定共享文件在较早补丁里的版本"
    GIT_INDEX_FILE=$index git apply --cached "${includes[@]}" "$out" 2>/dev/null \
      || die "无法从现有的 $(basename "$out") 取出共享文件的版本：它和前面的补丁不一致"
  fi
  local only=()
  for file in "${files[@]}"; do
    case " ${later[*]} " in *" $file "*) ;; *) only+=("$file") ;; esac
  done
  [ ${#only[@]} -eq 0 ] || GIT_INDEX_FILE=$index git update-index --add -- "${only[@]}" || die "无法读取工作区里的文件"
  local target; target=$(GIT_INDEX_FILE=$index git write-tree) || die "write-tree 失败"
  git diff-tree -p --binary --no-commit-id --no-color "$base" "$target" > "$out"
  rm -rf "$(dirname "$index")"
  [ -s "$out" ] || warn "$out 是空的：这些文件相对前面的补丁没有改动"
}

# 0001 之后还会改到的文件
LATER_THAN_WINDOW_TRAY=("${DEFAULT_PLUGIN_FILES[@]}" "${RESILIENCE_FILES[@]}")
# 0002 之后还会改到的文件
LATER_THAN_DEFAULT_PLUGINS=("${RESILIENCE_FILES[@]}")
NONE=()

P1="$PROJECT_DIR/patches/0001-linux-menu-bar-window-icon-and-system-tray.patch"
P2="$PROJECT_DIR/patches/0002-default-plugins-and-market-index.patch"
P3="$PROJECT_DIR/patches/0003-local-host-request-retry.patch"
P4="$PROJECT_DIR/patches/0004-office-preview-cjk-fonts.patch"
P5="$PROJECT_DIR/patches/0005-computer-use-linux-cua-driver.patch"
P6="$PROJECT_DIR/patches/0006-bundled-third-party-plugins-listed.patch"
stacked_patch "$P1" WINDOW_TRAY_FILES LATER_THAN_WINDOW_TRAY
stacked_patch "$P2" DEFAULT_PLUGIN_FILES LATER_THAN_DEFAULT_PLUGINS "$P1"
stacked_patch "$P3" RESILIENCE_FILES NONE "$P1" "$P2"
stacked_patch "$P4" OFFICE_FONT_FILES NONE "$P1" "$P2" "$P3"
stacked_patch "$P5" COMPUTER_USE_FILES NONE "$P1" "$P2" "$P3" "$P4"
stacked_patch "$P6" PLUGIN_LIST_FILES NONE "$P1" "$P2" "$P3" "$P4" "$P5"

# 提醒：工作区里还有改动没被任何补丁覆盖。
covered=" ${WINDOW_TRAY_FILES[*]} ${DEFAULT_PLUGIN_FILES[*]} ${RESILIENCE_FILES[*]} ${OFFICE_FONT_FILES[*]} ${COMPUTER_USE_FILES[*]} ${PLUGIN_LIST_FILES[*]} "
uncovered=$(git diff --name-only HEAD | awk -v covered="$covered" 'index(covered, " " $0 " ") == 0')
[ -z "$uncovered" ] || warn "以下改动没有写进补丁：$(echo "$uncovered" | tr '\n' ' ')"

log "已生成："
ls -l --time-style=+"%H:%M" "$PROJECT_DIR"/patches/*.patch | awk '{print "  " $5 "  " $NF}'
log "补丁基线：HEAD $(git rev-parse --short HEAD)"
