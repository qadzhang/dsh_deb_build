#!/bin/bash
# 只读检查运行中的 DeepSeek Harness 是否在系统托盘注册了图标，并打印托盘菜单项。
#
# 用法：verify-tray.sh [主进程PID]
#   不带参数时自动查找主进程（可执行文件位于 AppImage 挂载目录或 /opt/deepseek-harness）。
#
# 只通过 D-Bus 查询，不发送任何鼠标键盘输入，不截屏。
# 适用于 XDG 系统托盘协议（StatusNotifierItem）的桌面环境，例如 KDE、UOS 桌面。

set -u
# 图形会话里这个变量通常已经设好；没有时按当前用户的运行时目录推算。
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path:${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/bus}"
command -v busctl >/dev/null 2>&1 || { echo "需要 busctl" >&2; exit 2; }

find_pids() {
  local pid exe
  for pid in /proc/[0-9]*; do
    exe=$(readlink "$pid/exe" 2>/dev/null) || continue
    case "$exe" in
      /tmp/.mount_*/deepseek-harness|/opt/deepseek-harness/deepseek-harness) echo "${pid#/proc/}" ;;
    esac
  done
}

if [ $# -ge 1 ]; then PIDS=("$1"); else mapfile -t PIDS < <(find_pids); fi
[ ${#PIDS[@]} -gt 0 ] || { echo "没有找到运行中的 DeepSeek Harness"; exit 1; }

status=0
for pid in "${PIDS[@]}"; do
  name="org.freedesktop.StatusNotifierItem-$pid-1"
  echo "== 进程 $pid"
  if ! busctl --user list --no-pager 2>/dev/null | awk '{print $1}' | grep -qx "$name"; then
    echo "   没有托盘项（$name）"
    status=1
    continue
  fi
  echo "   托盘项：$name"
  for property in Category Status ItemIsMenu; do
    printf '   %s=' "$property"
    busctl --user get-property "$name" /StatusNotifierItem org.kde.StatusNotifierItem "$property" 2>&1 | head -1
  done
  printf '   ToolTip='
  busctl --user get-property "$name" /StatusNotifierItem org.kde.StatusNotifierItem ToolTip 2>&1 | head -1
  # GetLayout 的第二个参数是 -1（不限深度）；写法为 "@as []" 的是空的属性名数组。
  layout=$(gdbus call --session --dest "$name" --object-path /com/canonical/dbusmenu \
    --method com.canonical.dbusmenu.GetLayout -- 0 -1 "@as []" 2>&1)
  echo "   菜单项："
  printf '%s' "$layout" | grep -o "'label': <'[^']*'>" | sed "s/'label': <'//; s/'>$//" | sed 's/^/      /'
done
exit $status
