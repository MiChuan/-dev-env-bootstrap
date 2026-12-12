#!/bin/sh
# scripts/lib/common.sh
# macOS / Linux 引导脚本的公共函数：日志、版本比较、平台探测、包管理、下载、软链。
# 仅依赖 POSIX sh 与系统自带命令（awk/grep/tar/curl|wget），不引入第三方运行时。
# 本文件由 bootstrap.sh 与 verify.sh source，不单独执行。

# ---------- 输出 ----------
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  _c_reset=$(printf '\033[0m')
  _c_ok=$(printf '\033[1;32m')
  _c_warn=$(printf '\033[1;33m')
  _c_err=$(printf '\033[1;31m')
  _c_step=$(printf '\033[1;36m')
else
  _c_reset=
  _c_ok=
  _c_warn=
  _c_err=
  _c_step=
fi

log()  { printf '%s[bootstrap]%s %s\n' "$_c_ok" "$_c_reset" "$*"; }
warn() { printf '%s[warn]%s %s\n' "$_c_warn" "$_c_reset" "$*" >&2; }
die()  { printf '%s[error]%s %s\n' "$_c_err" "$_c_reset" "$*" >&2; exit 1; }
step() { printf '\n%s==> %s%s\n' "$_c_step" "$*" "$_c_reset"; }
detail() { printf '    %s\n' "$*"; }

have() { command -v "$1" >/dev/null 2>&1; }

# 统一的命令执行出口：dry-run 时只打印，不产生副作用
run() {
  if [ "${DRY_RUN:-0}" = "1" ]; then
    printf '    [dry-run] %s\n' "$*"
    return 0
  fi
  "$@"
}

# ---------- 版本 ----------
# 从任意版本文本中提取第一个点分版本号（2.56.1 / 26.15.0 / 9.2 ...）
first_version() {
  grep -o -E '[0-9]+(\.[0-9]+)+' | head -n 1
}

# tool_version <命令名>：输出干净的版本号，失败返回非零
tool_version() {
  _tv_out=
  case "$1" in
    gcc|g++|cc|c++)
      _tv_out=$("$1" -dumpfullversion 2>/dev/null) || _tv_out=
      if [ -z "$_tv_out" ]; then
        _tv_out=$("$1" --version 2>/dev/null | head -n 1)
      fi
      ;;
    *)
      _tv_out=$("$1" --version 2>/dev/null | head -n 1)
      ;;
  esac
  [ -n "$_tv_out" ] || return 1
  _tv_ver=$(printf '%s\n' "$_tv_out" | first_version)
  [ -n "$_tv_ver" ] || return 1
  printf '%s\n' "$_tv_ver"
}

# version_ge A B：A >= B 返回 0。用 awk 实现，macOS/Linux 通用，无需 sort -V。
version_ge() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, A, "."); m = split(b, B, ".")
    max = (n > m ? n : m)
    for (i = 1; i <= max; i++) {
      x = (i <= n ? A[i] + 0 : 0)
      y = (i <= m ? B[i] + 0 : 0)
      if (x > y) exit 0
      if (x < y) exit 1
    }
    exit 0
  }'
}

# ---------- 平台探测 ----------
detect_platform() {
  _uname_s=$(uname -s)
  ARCH=$(uname -m)
  case "$_uname_s" in
    Darwin) OS=macos ;;
    Linux)  OS=linux ;;
    *) die "不支持的操作系统: $_uname_s（本脚本支持 macOS 与 Linux；Windows 请用 bootstrap.ps1）" ;;
  esac

  PM=
  DISTRO=
  if [ "$OS" = linux ]; then
    if have apt-get; then PM=apt
    elif have dnf; then PM=dnf
    elif have pacman; then PM=pacman
    elif have zypper; then PM=zypper
    elif have apk; then PM=apk
    else die "未找到受支持的包管理器（apt/dnf/pacman/zypper/apk）"
    fi
    if [ -r /etc/os-release ]; then
      DISTRO=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-${ID:-unknown}}")
    fi
  fi

  SUDO=
  if [ "$(id -u)" -ne 0 ]; then
    have sudo || die "需要 root 权限安装系统包，但未找到 sudo"
    SUDO=sudo
  fi

  PKG_UPDATED=0
  BREW_PREFIX=
}

# apt 需要先 update；其余包管理器可直接安装
pkg_update_once() {
  [ "$PKG_UPDATED" = "1" ] && return 0
  case "$PM" in
    apt) run $SUDO apt-get update -y ;;
    apk) ;;
    *) ;;
  esac
  PKG_UPDATED=1
}

# pkg_install <包名...>
pkg_install() {
  case "$PM" in
    apt)     run $SUDO apt-get install -y --no-install-recommends "$@" ;;
    dnf)     run $SUDO dnf install -y "$@" ;;
    pacman)  run $SUDO pacman -S --noconfirm --needed "$@" ;;
    zypper)  run $SUDO zypper --non-interactive install "$@" ;;
    apk)     run $SUDO apk add --no-cache "$@" ;;
    *)       die "未知包管理器" ;;
  esac
}

# ---------- 下载 ----------
download() { # download <url> <目标文件>
  if have curl; then
    run curl -fsSL --retry 3 --connect-timeout 20 -o "$2" "$1"
  elif have wget; then
    run wget -q --show-progress --tries=3 -O "$2" "$1"
  else
    die "需要 curl 或 wget 才能下载"
  fi
}

sha256_of() {
  if have sha256sum; then
    sha256sum "$1" | awk '{print $1}'
  elif have shasum; then
    shasum -a 256 "$1" | awk '{print $1}'
  else
    return 1
  fi
}

# ---------- 前缀与软链 ----------
# 把可执行文件暴露到 <prefix>/bin，用户只需把一个目录加入 PATH
link_bin() { # link_bin <名称> <目标>
  run mkdir -p "$PREFIX/bin"
  if ! run ln -sfn "$2" "$PREFIX/bin/$1"; then
    warn "创建链接失败: $PREFIX/bin/$1 -> $2"
    return 1
  fi
}

# 备份已存在的配置后建立软链；已经是正确软链时直接跳过（幂等）
backup_and_link() { # backup_and_link <源> <目标>
  _src=$1
  _dst=$2
  run mkdir -p "$(dirname "$_dst")"

  if [ -L "$_dst" ]; then
    _cur=$(readlink "$_dst" 2>/dev/null || true)
    if [ "$_cur" = "$_src" ]; then
      detail "已链接，跳过: $_dst"
      return 0
    fi
  fi

  if [ -e "$_dst" ] || [ -L "$_dst" ]; then
    if [ "${DRY_RUN:-0}" = "1" ]; then
      printf '    [dry-run] 备份 %s -> %s.bak.%s\n' "$_dst" "$_dst" "$TS"
    else
      mv "$_dst" "$_dst.bak.$TS"
      warn "已备份原文件: $_dst -> $_dst.bak.$TS"
    fi
  fi

  if ! run ln -s "$_src" "$_dst"; then
    warn "创建软链失败: $_dst -> $_src"
    return 1
  fi
}

# 安装完成后刷新 shell 的命令路径缓存
refresh_shell() {
  hash -r 2>/dev/null || true
}

# dry-run 专用：安装动作只打印，不做安装后校验，避免误报失败
dry_run_done() { # dry_run_done <工具>
  [ "${DRY_RUN:-0}" = "1" ] || return 1
  record "$1" ok "dry-run"
  detail "$1: dry-run 计划完成"
  return 0
}
