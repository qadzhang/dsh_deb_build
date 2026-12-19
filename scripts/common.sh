#!/bin/bash
# 公共函数与环境变量。其余脚本通过 `source "$(dirname "$0")/common.sh"` 使用。
#
# 可用环境变量覆盖的默认值：
#   DSH_SOURCE_DIR    DeepSeek Harness 源码目录（默认：与本项目同级的 deepseek-harness）
#   DSH_NODE_DIR      自带 Node 的目录，其下应有 bin/node（默认：/home/user/tools/node-v24.24.0-linux-x64；
#                     不存在时使用 PATH 中的 node）
#   DIST_DIR          最终产物目录（默认：本项目的 dist）
#   CACHE_DIR         下载缓存目录（默认：本项目的 cache）
#   NPM_REGISTRY      npm 镜像（默认：npmmirror）
#   ELECTRON_MIRROR   Electron 下载镜像（默认：npmmirror）

PROJECT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
: "${DSH_SOURCE_DIR:=$(cd "$PROJECT_DIR/.." && pwd)/deepseek-harness}"
: "${DIST_DIR:=$PROJECT_DIR/dist}"
: "${CACHE_DIR:=$PROJECT_DIR/cache}"
: "${NPM_REGISTRY:=https://registry.npmmirror.com}"
: "${ELECTRON_MIRROR:=https://npmmirror.com/mirrors/electron/}"
: "${DSH_NODE_DIR:=/home/user/tools/node-v24.24.0-linux-x64}"
TOOLS_BIN="$PROJECT_DIR/.tools/bin"
APP_DIR="$DSH_SOURCE_DIR/apps/desktop"
BUILD_DIR="$APP_DIR/.desktop-build/targets/linux-x64"
ARTIFACT_DIR="$BUILD_DIR/unsigned-artifacts"

log() { printf '\033[1;34m[%s]\033[0m %s\n' "$(date +%H:%M:%S)" "$*"; }
warn() { printf '\033[1;33m[警告]\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

# 确认源码目录存在且是 DeepSeek Harness 仓库。
require_source() {
  [ -f "$APP_DIR/package.json" ] || die "找不到源码目录 $DSH_SOURCE_DIR（应包含 apps/desktop/package.json）；请用 DSH_SOURCE_DIR 指定"
  [ -f "$DSH_SOURCE_DIR/pnpm-lock.yaml" ] || die "$DSH_SOURCE_DIR 不是 DeepSeek Harness 仓库"
}

# 把符合版本要求的 Node 和 pnpm 放进 PATH。
# 仓库要求 Node ^24.22.3 || >=26.13.1、pnpm 11.28.5（由 package.json 的 packageManager 字段决定）。
use_node() {
  local node_bin=""
  if [ -x "$DSH_NODE_DIR/bin/node" ]; then
    node_bin="$DSH_NODE_DIR/bin"
  elif command -v node >/dev/null 2>&1; then
    node_bin=$(dirname "$(command -v node)")
  else
    die "找不到 Node；请安装 Node 24.22.3 以上，或用 DSH_NODE_DIR 指定其目录"
  fi
  export PATH="$node_bin:$PATH"
  node -e '
    const [major, minor, patch] = process.versions.node.split(".").map(Number)
    const ok = (major === 24 && (minor > 22 || (minor === 22 && patch >= 3))) || (major === 26 && (minor > 13 || (minor === 13 && patch >= 1))) || major > 26
    if (!ok) { console.error("Node " + process.versions.node + " 不满足 ^24.22.3 || >=26.13.1"); process.exit(1) }' \
    || die "Node 版本不符合仓库要求"
  command -v corepack >/dev/null 2>&1 || die "这个 Node 没有 corepack，无法取得 pnpm 11.28.5"
  # corepack 垫片按当前目录所在工程的 packageManager 字段选择 pnpm 版本，所以始终在源码目录内调用。
  export COREPACK_ENABLE_DOWNLOAD_PROMPT=0
  # 把 pnpm 垫片装进本项目目录，不改动 Node 安装目录和系统。
  if [ ! -x "$TOOLS_BIN/pnpm" ]; then
    mkdir -p "$TOOLS_BIN"
    corepack enable --install-directory "$TOOLS_BIN" pnpm || die "无法创建 pnpm 垫片"
  fi
  export PATH="$TOOLS_BIN:$PATH"
  require_source
  local version
  version=$(cd "$DSH_SOURCE_DIR" && pnpm --version 2>/dev/null)
  [ "$version" = "11.28.5" ] || die "需要 pnpm 11.28.5，当前为 ${version:-未知}（在 $DSH_SOURCE_DIR 内探测）"
  log "Node $(node --version)，pnpm $version"
}

# 打包各阶段共用的环境变量。镜像用于 Electron、Node、CPython 等运行时资源的下载。
use_packaging_env() {
  # CI=true 让根目录的 postinstall 跳过 git 钩子安装，并让 pnpm 不进入交互模式。
  export CI=true
  export DSH_TELEMETRY_DISABLED=1
  # 文档记录的冷构建内存峰值为 8–12 GiB。内存小的机器可以用 DSH_NODE_MAX_OLD_SPACE 调低单个 Node 进程的堆上限
  # （MB），让它早点回收而不是把机器拖进交换空间；再配合上游的 DSH_GATE_CONCURRENCY=1 让构建步骤不并行。
  export NODE_OPTIONS="--max-old-space-size=${DSH_NODE_MAX_OLD_SPACE:-8192}"
  export ELECTRON_MIRROR
  export DSH_DESKTOP_NPM_REGISTRY="$NPM_REGISTRY"
  export DSH_RESOURCE_DOWNLOAD_TIMEOUT_MS=1800000
  # 未签名的本地构建：应用标识与签名开关由仓库的本地打包逻辑使用。
  export DSH_DESKTOP_APP_ID=com.deepseek.harness
  export DSH_DESKTOP_UNSIGNED=1
  export CSC_IDENTITY_AUTO_DISCOVERY=false
  export DSH_DESKTOP_TARGET_PLATFORM=linux
  export DSH_DESKTOP_TARGET_ARCH=x64
  export DSH_DESKTOP_MACOS_SKIP_NOTARIZATION=0
  export DSH_DESKTOP_BUILD_COMMIT
  DSH_DESKTOP_BUILD_COMMIT=$(git -C "$DSH_SOURCE_DIR" rev-parse HEAD)
  export DSH_DESKTOP_BUILD_DIRTY
  if [ -z "$(git -C "$DSH_SOURCE_DIR" status --porcelain)" ]; then DSH_DESKTOP_BUILD_DIRTY=0; else DSH_DESKTOP_BUILD_DIRTY=1; fi
}

# 计算并输出文件的 sha256。
sha256_of() { sha256sum "$1" | cut -d' ' -f1; }

# 重写 dist/SHA256SUMS，覆盖 dist 下的全部产物；只用于占位的 .gitkeep 不计入。
write_checksums() {
  (cd "$DIST_DIR" && find . -maxdepth 1 -type f ! -name SHA256SUMS ! -name .gitkeep -printf '%P\0' \
    | sort -z | xargs -0 -r sha256sum > SHA256SUMS)
}
