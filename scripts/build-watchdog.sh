#!/bin/bash
# 跑一次完整构建，同时盯着内存：可用内存见底并且开始大量使用交换空间时中止构建，避免整机卡死。
#
# 用法：build-watchdog.sh [日志文件] [可用内存下限 MB] [交换占用上限 MB]
#
# 日志文件默认是 cache/build-<日期时间>.log，内存记录另存为同名加 .watch 的文件。
# 可用内存低于下限、并且交换占用超过上限，两个条件同时成立才中止；默认 400 和 4000。
# 桌面上长期运行的程序会占着一部分交换空间（换出以后不主动换回），这部分不算构建的压力，
# 所以上限要按构建开始前已经占用的交换空间往上加。
#
# 内存小的机器先降低构建的并行度再运行本脚本，例如：
#   DSH_GATE_CONCURRENCY=1 DSH_NODE_MAX_OLD_SPACE=4096 scripts/build-watchdog.sh "" 200 7000

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

LOG=${1:-}
AVAIL_MIN=${2:-400}
SWAP_MAX=${3:-4000}
[ -n "$LOG" ] || LOG="$CACHE_DIR/build-$(date +%Y%m%d-%H%M).log"
mkdir -p "$(dirname "$LOG")"
cd "$PROJECT_DIR" || die "无法进入 $PROJECT_DIR"

echo "build start $(date +%T)" > "$LOG"
setsid bash -c '"$1" >> "$2" 2>&1; echo "exit=$?" >> "$2"; echo "build end $(date +%T)" >> "$2"' \
  _ "$PROJECT_DIR/scripts/build-all.sh" "$LOG" &
BUILD=$!
min_avail=999999
max_swap=0
stopped=""
tick=0
while kill -0 "$BUILD" 2>/dev/null; do
  read -r avail swap < <(awk '/^MemAvailable/ {a=int($2/1024)} /^SwapTotal/ {t=$2} /^SwapFree/ {f=$2} END {print a, int((t-f)/1024)}' /proc/meminfo)
  [ "$avail" -lt "$min_avail" ] && min_avail=$avail
  [ "$swap" -gt "$max_swap" ] && max_swap=$swap
  tick=$((tick + 1))
  # 每分钟往 .watch 文件记一行，事后可以画出构建期间的内存曲线。
  if [ $((tick % 12)) -eq 0 ]; then
    echo "[$(date +%T)] 可用内存 ${avail} MB，已用交换 ${swap} MB" >> "$LOG.watch"
  fi
  if [ "$avail" -lt "$AVAIL_MIN" ] && [ "$swap" -gt "$SWAP_MAX" ]; then
    echo "WATCHDOG: 可用内存 ${avail} MB、交换 ${swap} MB，中止构建 $(date +%T)" >> "$LOG"
    kill -TERM -- "-$BUILD" 2>/dev/null
    stopped="yes"
    break
  fi
  sleep 5
done
wait "$BUILD" 2>/dev/null
echo "watchdog: 最低可用内存 ${min_avail} MB，最多使用交换 ${max_swap} MB${stopped:+，已中止构建}" >> "$LOG"
tail -n 6 "$LOG"
if [ -n "$stopped" ]; then exit 1; fi
# 构建自己的退出码写在日志的 exit= 行里。
code=$(sed -n 's/^exit=//p' "$LOG" | tail -n 1)
[ -n "$code" ] || die "日志里没有构建的退出码，构建可能没有正常结束：$LOG"
[ "$code" = 0 ] || die "构建失败（退出码 $code），详见 $LOG"
