#!/bin/sh
# 校验开发工具链是否达到 manifest/versions.env 中声明的版本下限
#
# 用法：sh verify.sh [--dir <前缀>]
# 退出码：0 = 全部就绪；1 = 存在缺失或版本过低

set -u

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SKILL_DIR=$(dirname -- "$SCRIPT_DIR")

# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

VERSIONS_FILE="$SKILL_DIR/manifest/versions.env"
[ -f "$VERSIONS_FILE" ] || die "缺少版本清单: $VERSIONS_FILE"
# shellcheck source=../manifest/versions.env
. "$VERSIONS_FILE"

PREFIX=${DEV_ENV_DIR:-$HOME/dev-env}
while [ $# -gt 0 ]; do
  case "$1" in
    --dir)
      [ $# -ge 2 ] || die "--dir 需要参数"
      PREFIX=$2
      shift 2
      ;;
    --dir=*) PREFIX=${1#*=}; shift ;;
    -h|--help)
      printf '用法: sh verify.sh [--dir <前缀>]\n'
      exit 0
      ;;
    *) die "未知参数: $1" ;;
  esac
done

case "$PREFIX" in
  "~") PREFIX=$HOME ;;
  "~/"*) PREFIX="$HOME/${PREFIX#\~/}" ;;
esac

PATH="$PREFIX/bin:$PATH"
export PATH

FAILED=0
MISSING=

check_tool() { # check_tool <名称> <下限> <候选命令...>
  _ct_name=$1
  _ct_min=$2
  shift 2

  _ct_found_broken=0
  for _ct_c in "$@"; do
    have "$_ct_c" || continue

    _ct_v=$(tool_version "$_ct_c" 2>/dev/null || true)
    if [ -z "$_ct_v" ]; then
      # 占位符或损坏的 shim：继续尝试下一个候选
      _ct_found_broken=1
      continue
    fi

    if version_ge "$_ct_v" "$_ct_min"; then
      printf '%-10s %-13s %-13s %s\n' "$_ct_name" ">= $_ct_min" "$_ct_v" "OK"
      return 0
    fi

    printf '%-10s %-13s %-13s %s\n' "$_ct_name" ">= $_ct_min" "$_ct_v" "版本过低"
    MISSING="$MISSING $_ct_name"
    FAILED=$((FAILED + 1))
    return 1
  done

  if [ "$_ct_found_broken" = "1" ]; then
    printf '%-10s %-13s %-13s %s\n' "$_ct_name" ">= $_ct_min" "无法解析" "异常"
  else
    printf '%-10s %-13s %-13s %s\n' "$_ct_name" ">= $_ct_min" "-" "缺失"
  fi
  MISSING="$MISSING $_ct_name"
  FAILED=$((FAILED + 1))
  return 1
}

printf '\n开发环境校验 · %s %s\n' "$(uname -s)" "$(uname -m)"
printf '前缀: %s\n\n' "$PREFIX"
printf '%-10s %-13s %-13s %s\n' "TOOL" "REQUIRED" "ACTUAL" "STATUS"
printf '%-10s %-13s %-13s %s\n' "----------" "-------------" "-------------" "------"

check_tool git    "$GIT_MIN"    git
check_tool cmake  "$CMAKE_MIN"  cmake
check_tool gcc    "$GCC_MIN"    gcc
check_tool g++    "$GCC_MIN"    g++
check_tool clangd "$CLANGD_MIN" clangd
check_tool vim    "$VIM_MIN"    vim
check_tool node   "$NODE_MIN"   node
check_tool python "$PYTHON_MIN" python3 python
check_tool code   "$VSCODE_MIN" code

printf '\n'
if [ "$FAILED" -eq 0 ]; then
  printf '结果: 全部就绪\n'
  exit 0
fi

printf '结果: %s 项未就绪:%s\n' "$FAILED" "$MISSING"
printf '处理建议:\n'
printf '  - 重新执行引导脚本: sh %s/bootstrap.sh --dir "%s"\n' "$SCRIPT_DIR" "$PREFIX"
printf '  - 或查看 %s/bootstrap-report.txt\n' "$PREFIX"
exit 1
