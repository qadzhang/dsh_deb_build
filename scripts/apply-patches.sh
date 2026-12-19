#!/bin/bash
# 把 patches/ 下的补丁应用到 DeepSeek Harness 源码树（只改工作区，不暂存、不提交）。
#
# 补丁按文件名顺序应用，可重复执行：已应用的补丁会跳过。源码相对补丁基线有改动、但改的不是同一处时，
# 自动改用三方合并；有冲突时停下并说明。
#
# 用法：apply-patches.sh [--repo 源码目录] [--reverse] [--without-default-plugins]
#   --reverse                  撤销全部补丁
#   --without-default-plugins  跳过 0002（默认插件与插件市场索引）

source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

REVERSE=0
WITH_DEFAULT_PLUGINS=1
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) DSH_SOURCE_DIR=$(readlink -f "$2"); shift 2 ;;
    --reverse) REVERSE=1; shift ;;
    --without-default-plugins) WITH_DEFAULT_PLUGINS=0; shift ;;
    -h|--help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "未知参数：$1" ;;
  esac
done
require_source

# 上一次应用或撤销留下冲突时，不在这个基础上继续：再合并一遍会把冲突标记套起来。
conflicted=$(git -C "$DSH_SOURCE_DIR" diff --name-only --diff-filter=U)
[ -z "$conflicted" ] || die "源码里有上次合并留下的冲突：$conflicted。先处理这些文件里的冲突标记，对每个文件执行 git add，再执行 git reset。"

PATCHES=()
for patch in "$PROJECT_DIR"/patches/*.patch; do
  [ "$WITH_DEFAULT_PLUGINS" = 0 ] && [[ "$(basename "$patch")" == 0002-* ]] && continue
  PATCHES+=("$patch")
done

# 补丁涉及的文件路径。
patch_files() { git -C "$DSH_SOURCE_DIR" apply --numstat "$1" | cut -f3; }

# 用三方合并应用一个补丁（带 -R 时是撤销）。
#
# git apply -3 隐含 --index，要求涉及的文件与索引一致；而补丁只改工作区，所以先把已有的那些文件临时放进
# 索引，结束后再退出来，合并结果只留在工作区。
#
# 返回：0 = 已合并，改动在工作区；1 = 有冲突，已停下，暂存区保持合并后的样子；2 = 无法合并，没有改动任何
#       文件；3 = 只合并了一部分，已合并的文件在暂存区。
merge_patch() {
  local patch=$1; shift
  local files=() existing=() file before after
  mapfile -t files < <(patch_files "$patch")
  for file in "${files[@]}"; do [ -e "$DSH_SOURCE_DIR/$file" ] && existing+=("$file"); done
  [ ${#existing[@]} -eq 0 ] || git -C "$DSH_SOURCE_DIR" add -- "${existing[@]}"
  before=$(git -C "$DSH_SOURCE_DIR" write-tree)
  if git -C "$DSH_SOURCE_DIR" apply -3 "$@" "$patch" >/dev/null 2>&1; then
    [ ${#files[@]} -eq 0 ] || git -C "$DSH_SOURCE_DIR" reset -q -- "${files[@]}"
    return 0
  fi
  # 有冲突时 git apply -3 以非零状态退出：能合并的文件已合并并进入暂存区，冲突的文件里留下标记。
  [ -z "$(git -C "$DSH_SOURCE_DIR" diff --name-only --diff-filter=U)" ] || return 1
  after=$(git -C "$DSH_SOURCE_DIR" write-tree)
  if [ "$before" = "$after" ]; then
    [ ${#files[@]} -eq 0 ] || git -C "$DSH_SOURCE_DIR" reset -q -- "${files[@]}"
    return 2
  fi
  return 3
}

if [ "$REVERSE" = 1 ]; then
  # 撤销时按相反顺序。
  for (( i=${#PATCHES[@]}-1; i>=0; i-- )); do
    patch=${PATCHES[i]}
    name=$(basename "$patch")
    if git -C "$DSH_SOURCE_DIR" apply --check -R "$patch" 2>/dev/null; then
      git -C "$DSH_SOURCE_DIR" apply -R "$patch" && log "已撤销 $name"
    else
      merge_patch "$patch" -R
      case $? in
        0) log "已通过三方合并撤销 $name（源码里另外的改动保留）" ;;
        1) die "$name 撤销时有冲突：冲突标记（<<<<<<<）留在文件里。处理后对每个冲突文件执行 git add，再执行 git reset。" ;;
        *) log "未应用，跳过 $name" ;;
      esac
    fi
  done
  exit 0
fi

for patch in "${PATCHES[@]}"; do
  name=$(basename "$patch")
  if git -C "$DSH_SOURCE_DIR" apply --check -R "$patch" 2>/dev/null; then
    log "已应用，跳过 $name"
  elif git -C "$DSH_SOURCE_DIR" apply --check "$patch" 2>/dev/null; then
    git -C "$DSH_SOURCE_DIR" apply "$patch" && log "已应用 $name"
  else
    # 源码相对补丁基线有改动，直接应用不上：改用三方合并。
    merge_patch "$patch"
    case $? in
      0) log "已通过三方合并应用 $name（源码相对补丁基线有改动，合并无冲突）" ;;
      1) die "$name 与当前源码有冲突：冲突标记（<<<<<<<）留在文件里，能合并的文件已合并并进入暂存区。处理后对每个冲突文件执行 git add，再执行 git reset，然后运行 scripts/make-patches.sh 重新生成补丁。" ;;
      2) die "$name 无法应用：源码与补丁基线不一致，三方合并也要改同一处，或者浅克隆缺少补丁的基线提交（请完整克隆后重试）。没有改动任何文件。" ;;
      *) die "$name 只合并了一部分：已合并的文件在暂存区，多半是浅克隆缺少部分补丁的基线提交。核对后执行 git reset 放弃，或者完整克隆后重试。" ;;
    esac
  fi
done
log "补丁处理完成：$DSH_SOURCE_DIR（改动只在工作区，未暂存、未提交）"
