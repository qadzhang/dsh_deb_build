#!/bin/bash
# 安装 DeepSeek Harness 仓库的依赖。
#
# 用法：install-deps.sh [--repo 源码目录]
#
# 说明：仓库的锁文件把 xlsx 0.20.3 指向 cdn.sheetjs.com，该站点在部分网络下会超时。
# 本脚本先按锁文件原样安装；若失败且与该包有关，则用 curl 下载该包、按锁文件里的 sha512 校验，
# 再临时把锁文件里的下载地址换成本地文件完成安装，最后恢复锁文件。

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"
# pnpm 的输出经 tee 写日志，要靠 pipefail 才能拿到 pnpm 自身的返回值。
set -o pipefail

while [ $# -gt 0 ]; do
  case "$1" in
    --repo) DSH_SOURCE_DIR=$(readlink -f "$2"); shift 2 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done
require_source
use_node
mkdir -p "$CACHE_DIR"
cd "$DSH_SOURCE_DIR"

log "安装依赖（pnpm install --frozen-lockfile）"
if pnpm install --frozen-lockfile 2>&1 | tee "$CACHE_DIR/install.log"; then
  log "依赖安装完成"
  exit 0
fi

SHEETJS_URL=https://cdn.sheetjs.com/xlsx-0.20.3/xlsx-0.20.3.tgz
if ! grep -q "cdn.sheetjs.com\|ERR_PNPM.*FETCH\|fetch failed" "$CACHE_DIR/install.log"; then
  die "依赖安装失败，且与 $SHEETJS_URL 无关；请查看 $CACHE_DIR/install.log"
fi

log "安装失败，改用本地文件安装 $SHEETJS_URL"
TGZ="$CACHE_DIR/xlsx-0.20.3.tgz"
curl -fL --retry 8 --retry-all-errors --connect-timeout 20 -m 900 -o "$TGZ" "$SHEETJS_URL" \
  || die "无法下载 $SHEETJS_URL；请手动下载后放到 $TGZ 再重新运行"

INTEGRITY=$(grep -A1 "^  xlsx@$SHEETJS_URL:" pnpm-lock.yaml | grep -o 'sha512-[A-Za-z0-9+/=]*' | head -1)
ACTUAL="sha512-$(openssl dgst -sha512 -binary "$TGZ" | base64 -w0)"
[ -n "$INTEGRITY" ] && [ "$INTEGRITY" = "$ACTUAL" ] || die "$TGZ 的校验值与锁文件不符（$ACTUAL）"
log "xlsx 0.20.3 校验通过"

cp pnpm-lock.yaml "$CACHE_DIR/pnpm-lock.yaml.orig"
sed -i "s|tarball: $SHEETJS_URL|tarball: file://$TGZ|" pnpm-lock.yaml
pnpm install 2>&1 | tee -a "$CACHE_DIR/install.log"
STATUS=${PIPESTATUS[0]}
# 无论成败都恢复锁文件，仓库不留改动；备份只是过渡用的，恢复完就删掉。
cp "$CACHE_DIR/pnpm-lock.yaml.orig" pnpm-lock.yaml
rm -f "$CACHE_DIR/pnpm-lock.yaml.orig"
[ "$STATUS" = 0 ] || die "依赖安装失败；请查看 $CACHE_DIR/install.log"
log "依赖安装完成，锁文件已恢复"
