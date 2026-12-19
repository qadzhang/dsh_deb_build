#!/bin/bash
# 扫描一棵目录树里的全部 ELF 文件，报告各自需要的最高 GLIBC / GLIBCXX / CXXABI 符号版本，
# 并列出超过指定 glibc 版本的文件。用来判断包能否在某个基础系统（例如 UOS V20 的 glibc 2.28）上加载。
#
# 用法：scan-elf-versions.sh <目录> [glibc 上限] [明细文件]
#   目录：      AppImage 解压后的目录，或 .desktop-build/targets/linux-x64/unsigned-artifacts/linux-unpacked
#   glibc 上限：默认 2.28（Debian 10，即 UOS V20 的基座）
#   明细文件：  可选。每个文件一行：glibc、glibcxx、cxxabi、相对路径，以制表符分隔
#
# 需要 binutils 的 objdump。符号版本只说明能否加载，不代表功能一定正常。

set -uo pipefail

ROOT=${1:?用法: scan-elf-versions.sh <目录> [glibc 上限] [明细文件]}
LIMIT=${2:-2.28}
DETAIL=${3:-}

highest() {
  # $1 = 文件，$2 = 版本族前缀（GLIBC、GLIBCXX、CXXABI）
  objdump -T "$1" 2>/dev/null | grep -oE "\b$2_[0-9]+(\.[0-9]+)*" | sed "s/^$2_//" | sort -uV | tail -1
}

above() {
  # 两个点分数字比较；$1 大于 $2 时返回 0。
  [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ] && [ "$1" != "$2" ]
}

[ -n "$DETAIL" ] && : > "$DETAIL"
total=0
over=()
while IFS= read -r -d '' file; do
  [ "$(head -c 4 "$file" 2>/dev/null)" = $'\x7fELF' ] || continue
  total=$((total + 1))
  glibc=$(highest "$file" GLIBC)
  glibcxx=$(highest "$file" GLIBCXX)
  cxxabi=$(highest "$file" CXXABI)
  [ -n "$DETAIL" ] && printf '%s\t%s\t%s\t%s\n' "${glibc:-none}" "${glibcxx:-none}" "${cxxabi:-none}" "${file#"$ROOT"/}" >> "$DETAIL"
  if [ -n "$glibc" ] && above "$glibc" "$LIMIT"; then
    over+=("$(printf '%-10s GLIBCXX_%-10s %s' "GLIBC_$glibc" "${glibcxx:-none}" "${file#"$ROOT"/}")")
  fi
done < <(find "$ROOT" -type f -print0)

echo "扫描了 ${total#0} 个 ELF 文件，glibc 上限设为 $LIMIT"
if [ ${#over[@]} -eq 0 ]; then
  echo "全部文件的 glibc 需求都不超过 $LIMIT"
else
  echo "以下 ${#over[@]} 个文件需要更高的 glibc，在上限为 $LIMIT 的系统上无法加载："
  printf '  %s\n' "${over[@]}"
  exit 1
fi
