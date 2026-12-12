#!/bin/sh
# macOS / Linux 零依赖开发环境引导脚本
#
# 前置条件：操作系统自带 sh + curl（或 wget）即可，无需预先安装任何开发工具。
# 获取层：macOS = Xcode Command Line Tools + Homebrew；Linux = 发行版包管理器 + 便携归档。
#
# 用法：sh bootstrap.sh [选项]

set -u

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
SKILL_DIR=$(dirname -- "$SCRIPT_DIR")

# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

VERSIONS_FILE="$SKILL_DIR/manifest/versions.env"
[ -f "$VERSIONS_FILE" ] || die "缺少版本清单: $VERSIONS_FILE"
# shellcheck source=../manifest/versions.env
. "$VERSIONS_FILE"

ALL_TOOLS="git cmake gcc clangd node python vim vscode"
PREFIX=${DEV_ENV_DIR:-$HOME/dev-env}
DRY_RUN=0
DO_DOTFILES=1
ONLY=
SKIP=
FAILED=0
TS=$(date +%Y%m%d_%H%M%S)

usage() {
  cat <<'EOF'
用法: sh bootstrap.sh [选项]

选项:
  --dir <路径>       安装前缀，默认 ~/dev-env（也可用环境变量 DEV_ENV_DIR）
  --only <工具,...>  只处理指定工具，逗号分隔
  --skip <工具,...>  跳过指定工具，逗号分隔
  --no-dotfiles      不同步 Git/Vim/VSCode 配置
  --dry-run          只打印计划，不安装、不写文件
  -h, --help         显示本帮助

工具名: git cmake gcc clangd node python vim vscode
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dir)
      [ $# -ge 2 ] || die "--dir 需要参数"
      PREFIX=$2
      shift 2
      ;;
    --dir=*) PREFIX=${1#*=}; shift ;;
    --only)
      [ $# -ge 2 ] || die "--only 需要参数"
      ONLY=$2
      shift 2
      ;;
    --only=*) ONLY=${1#*=}; shift ;;
    --skip)
      [ $# -ge 2 ] || die "--skip 需要参数"
      SKIP=$2
      shift 2
      ;;
    --skip=*) SKIP=${1#*=}; shift ;;
    --no-dotfiles) DO_DOTFILES=0; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "未知参数: $1（用 --help 查看用法）" ;;
  esac
done

# 展开 ~ 并转成绝对路径
case "$PREFIX" in
  "~") PREFIX=$HOME ;;
  "~/"*) PREFIX="$HOME/${PREFIX#\~/}" ;;
esac
case "$PREFIX" in
  /*) ;;
  *) PREFIX="$(pwd)/$PREFIX" ;;
esac

# 工具筛选
selected() {
  case ",${SKIP}," in
    *",$1,"*) return 1 ;;
  esac
  if [ -z "$ONLY" ]; then
    return 0
  fi
  case ",${ONLY}," in
    *",$1,"*) return 0 ;;
    *) return 1 ;;
  esac
}

# ---------- 状态记录 ----------
REPORT=
record() {
  [ "$DRY_RUN" = "1" ] && return 0
  [ -n "$REPORT" ] || return 0
  printf '%s\t%s\t%s\n' "$1" "$2" "$3" >> "$REPORT"
}

# ---------- macOS 获取层 ----------
ensure_clt() {
  if xcode-select -p >/dev/null 2>&1; then
    return 0
  fi
  log "未检测到 Xcode Command Line Tools，开始安装"
  detail "会弹出系统安装对话框，请按提示完成；脚本最多等待 7 分钟"
  run xcode-select --install || true
  [ "$DRY_RUN" = "1" ] && return 0

  _i=0
  while [ "$_i" -lt 84 ]; do
    xcode-select -p >/dev/null 2>&1 && return 0
    sleep 5
    _i=$((_i + 1))
    if [ $((_i % 12)) -eq 0 ]; then
      log "等待 Xcode CLT 安装完成（$((_i * 5))s）..."
    fi
  done
  return 1
}

ensure_brew() {
  if [ -n "$BREW_PREFIX" ]; then
    return 0
  fi
  if have brew; then
    BREW_PREFIX=$(brew --prefix)
    return 0
  fi
  if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [ -x /usr/local/bin/brew ]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
  if have brew; then
    BREW_PREFIX=$(brew --prefix)
    return 0
  fi

  if [ "$DRY_RUN" = "1" ]; then
    detail "[dry-run] 安装 Homebrew（官方脚本）"
    return 0
  fi

  log "安装 Homebrew（macOS 无原生包管理器，作为工具获取层）"
  detail "过程中可能要求输入登录密码"
  if ! NONINTERACTIVE=1 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"; then
    warn "Homebrew 安装失败，请手动安装后重跑：https://brew.sh"
    return 1
  fi
  if [ -x /opt/homebrew/bin/brew ]; then
    eval "$(/opt/homebrew/bin/brew shellenv)"
  elif [ -x /usr/local/bin/brew ]; then
    eval "$(/usr/local/bin/brew shellenv)"
  fi
  have brew || return 1
  BREW_PREFIX=$(brew --prefix)
}

brew_install() {
  run brew install "$@"
}

brew_cask_install() { # brew_cask_install <cask>
  if [ "$DRY_RUN" != "1" ] && brew list --cask "$1" >/dev/null 2>&1; then
    detail "cask $1 已安装，尝试升级"
    run brew upgrade --cask "$1" || warn "cask $1 升级失败，继续使用现有版本"
    return 0
  fi
  run brew install --cask "$1"
}

# 在新的 gcc 版本中挑出最高版本（macOS 无 sort -V）
brew_best_gcc() { # 输出 gcc-NN 的完整路径
  _bg_prefix=${BREW_PREFIX:-$(brew --prefix)}
  _bg_best=
  for _bg_c in "$_bg_prefix"/bin/gcc-*; do
    [ -x "$_bg_c" ] || continue
    _bg_suf=${_bg_c##*/gcc-}
    case "$_bg_suf" in
      *[!0-9.]*) continue ;;
    esac
    if [ -z "$_bg_best" ] || version_ge "$_bg_suf" "${_bg_best##*/gcc-}"; then
      _bg_best=$_bg_c
    fi
  done
  [ -n "$_bg_best" ] || return 1
  printf '%s\n' "$_bg_best"
}

# ---------- Linux 包名映射 ----------
pkg_gcc() {
  case "$PM" in
    apt) pkg_install gcc g++ ;;
    dnf) pkg_install gcc gcc-c++ ;;
    pacman) pkg_install gcc ;;
    zypper) pkg_install gcc gcc-c++ ;;
    apk) pkg_install gcc g++ ;;
  esac
}

pkg_clangd() {
  case "$PM" in
    apt) pkg_install clangd || pkg_install clang-tools-extra ;;
    dnf) pkg_install clang-tools-extra || pkg_install clang ;;
    pacman) pkg_install clang ;;
    zypper) pkg_install clang-tools || pkg_install clang ;;
    apk) pkg_install clang-extra-tools || pkg_install clang ;;
  esac
}

pkg_python() {
  case "$PM" in
    apt) pkg_install python3 python3-pip python3-venv ;;
    dnf) pkg_install python3 python3-pip ;;
    pacman) pkg_install python python-pip ;;
    zypper) pkg_install python3 python3-pip ;;
    apk) pkg_install python3 py3-pip ;;
  esac
}

pkg_vim() {
  case "$PM" in
    dnf) pkg_install vim-enhanced ;;
    *) pkg_install vim ;;
  esac
}

# ---------- 便携归档 ----------
sha256_matches() { # sha256_matches <文件> <期望值>
  _sm_actual=$(sha256_of "$1" 2>/dev/null || true)
  [ -n "$_sm_actual" ] || return 0   # 无校验工具时放行
  [ "$_sm_actual" = "$2" ]
}

install_node_portable() {
  _v=$NODE_VERSION
  _os_tag=linux
  [ "$OS" = macos ] && _os_tag=darwin
  case "$ARCH" in
    x86_64|amd64) _arch_tag=x64 ;;
    aarch64|arm64) _arch_tag=arm64 ;;
    *) warn "Node 便携包不支持当前架构: $ARCH"; return 1 ;;
  esac

  _name="node-v$_v-$_os_tag-$_arch_tag"
  _dir="$PREFIX/toolchain/$_name"
  _dist=${NODEJS_MIRROR:-https://nodejs.org/dist}
  _url="$_dist/v$_v/$_name.tar.gz"

  if [ "$DRY_RUN" = "1" ]; then
    detail "[dry-run] 下载 $_url"
    detail "[dry-run] 解压到 $_dir 并链接 node/npm/npx"
    return 0
  fi

  mkdir -p "$PREFIX/toolchain" "$PREFIX/bin"
  if [ ! -x "$_dir/bin/node" ]; then
    _tmp=$(mktemp "${TMPDIR:-/tmp}/node.XXXXXX")
    if ! download "$_url" "$_tmp"; then
      rm -f "$_tmp"
      warn "Node 下载失败: $_url"
      return 1
    fi

    # Node 官方发布同时提供 SHASUMS256.txt，能取到就强制校验
    _sums=$(mktemp "${TMPDIR:-/tmp}/nodesums.XXXXXX")
    _expect=
    if download "$_dist/v$_v/SHASUMS256.txt" "$_sums" 2>/dev/null; then
      _expect=$(awk -v f="$_name.tar.gz" '$2 == f {print $1}' "$_sums" | head -n 1)
    fi
    rm -f "$_sums"
    if [ -n "$_expect" ]; then
      if ! sha256_matches "$_tmp" "$_expect"; then
        rm -f "$_tmp"
        warn "Node 校验和不匹配，已中止"
        return 1
      fi
      detail "SHA-256 校验通过"
    else
      warn "未取到 Node 校验和，跳过校验"
    fi

    _tmpd=$(mktemp -d "${TMPDIR:-/tmp}/nodeext.XXXXXX")
    if ! tar -xzf "$_tmp" -C "$_tmpd"; then
      rm -rf "$_tmpd" "$_tmp"
      warn "Node 解压失败"
      return 1
    fi
    rm -rf "$_dir"
    mv "$_tmpd/$_name" "$_dir"
    rm -rf "$_tmpd" "$_tmp"
  fi

  for _nb in node npm npx corepack; do
    [ -e "$_dir/bin/$_nb" ] && link_bin "$_nb" "$_dir/bin/$_nb"
  done
}

install_cmake_portable() {
  _v=$CMAKE_VERSION
  if [ "$OS" = macos ]; then
    _tag=macos-universal
  else
    case "$ARCH" in
      x86_64|amd64) _tag=linux-x86_64 ;;
      aarch64|arm64) _tag=linux-aarch64 ;;
      *) warn "CMake 便携包不支持当前架构: $ARCH"; return 1 ;;
    esac
  fi

  _name="cmake-$_v-$_tag"
  _dir="$PREFIX/toolchain/cmake-$_v"
  _url="https://github.com/Kitware/CMake/releases/download/v$_v/$_name.tar.gz"

  if [ "$DRY_RUN" = "1" ]; then
    detail "[dry-run] 下载 $_url"
    detail "[dry-run] 解压到 $_dir 并链接 cmake/ctest/cpack"
    return 0
  fi

  mkdir -p "$PREFIX/toolchain" "$PREFIX/bin"
  if [ ! -x "$_dir/bin/cmake" ]; then
    _tmp=$(mktemp "${TMPDIR:-/tmp}/cmake.XXXXXX")
    if ! download "$_url" "$_tmp"; then
      rm -f "$_tmp"
      warn "CMake 下载失败: $_url"
      return 1
    fi
    _tmpd=$(mktemp -d "${TMPDIR:-/tmp}/cmakeext.XXXXXX")
    if ! tar -xzf "$_tmp" -C "$_tmpd"; then
      rm -rf "$_tmpd" "$_tmp"
      warn "CMake 解压失败"
      return 1
    fi
    _src=$(find "$_tmpd" -mindepth 1 -maxdepth 1 -type d | head -n 1)
    rm -rf "$_dir"
    mv "$_src" "$_dir"
    rm -rf "$_tmpd" "$_tmp"
  fi

  link_bin cmake "$_dir/bin/cmake"
  [ -x "$_dir/bin/ctest" ] && link_bin ctest "$_dir/bin/ctest"
  [ -x "$_dir/bin/cpack" ] && link_bin cpack "$_dir/bin/cpack"
}

write_vscode_desktop_entry() {
  [ "$DRY_RUN" = "1" ] && return 0
  _dir="$PREFIX/toolchain/vscode"
  _entry_dir="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  mkdir -p "$_entry_dir"
  {
    printf '[Desktop Entry]\n'
    printf 'Type=Application\n'
    printf 'Name=Visual Studio Code\n'
    printf 'Comment=Code Editing. Redefined.\n'
    printf 'Exec="%s" --unity-launch %%F\n' "$_dir/bin/code"
    if [ -f "$_dir/resources/app/resources/linux/code.png" ]; then
      printf 'Icon=%s\n' "$_dir/resources/app/resources/linux/code.png"
    fi
    printf 'Terminal=false\n'
    printf 'Categories=Development;IDE;\n'
    printf 'StartupWMClass=Code\n'
  } > "$_entry_dir/code-dev-env.desktop"
}

install_vscode_portable() {
  if [ -r /etc/alpine-release ]; then
    warn "Alpine 基于 musl，VSCode 官方 Linux 包不可用，请手动安装或使用 VS Code Web"
    return 1
  fi
  case "$ARCH" in
    x86_64|amd64) _tag=linux-x64 ;;
    aarch64|arm64) _tag=linux-arm64 ;;
    armv7l|armhf) _tag=linux-armhf ;;
    *) warn "VSCode 便携包不支持当前架构: $ARCH"; return 1 ;;
  esac

  _url="https://update.code.visualstudio.com/latest/$_tag/stable"
  _dir="$PREFIX/toolchain/vscode"

  if [ "$DRY_RUN" = "1" ]; then
    detail "[dry-run] 下载 $_url"
    detail "[dry-run] 解压到 $_dir 并链接 code"
    return 0
  fi

  mkdir -p "$PREFIX/toolchain" "$PREFIX/bin"
  _tmp=$(mktemp "${TMPDIR:-/tmp}/vscode.XXXXXX")
  if ! download "$_url" "$_tmp"; then
    rm -f "$_tmp"
    warn "VSCode 下载失败: $_url"
    return 1
  fi
  _tmpd=$(mktemp -d "${TMPDIR:-/tmp}/vscodeext.XXXXXX")
  if ! tar -xzf "$_tmp" -C "$_tmpd"; then
    rm -rf "$_tmpd" "$_tmp"
    warn "VSCode 解压失败"
    return 1
  fi
  _src=$(find "$_tmpd" -mindepth 1 -maxdepth 1 -type d | head -n 1)
  rm -rf "$_dir"
  mv "$_src" "$_dir"
  rm -rf "$_tmpd" "$_tmp"
  link_bin code "$_dir/bin/code"
  write_vscode_desktop_entry
}

# ---------- 各工具 ----------
do_git() {
  _v=$(tool_version git 2>/dev/null || true)
  if have git && [ -n "$_v" ] && version_ge "$_v" "$GIT_MIN"; then
    detail "git $_v 已满足（>= $GIT_MIN）"
    record git skip "$_v"
    return 0
  fi

  step "安装 git"
  if [ "$OS" = macos ]; then
    ensure_clt || { record git fail "-"; warn "Xcode CLT 未就绪，git 未安装"; return 1; }
  else
    pkg_update_once
    pkg_install git || { record git fail "-"; warn "git 安装失败"; return 1; }
  fi

  if dry_run_done git; then return 0; fi

  refresh_shell
  _v=$(tool_version git 2>/dev/null || true)
  if [ -n "$_v" ]; then
    log "git $_v 就绪"
    record git ok "$_v"
    return 0
  fi
  record git fail "-"
  warn "git 安装后仍不可用"
  return 1
}

do_cmake() {
  _v=$(tool_version cmake 2>/dev/null || true)
  if have cmake && [ -n "$_v" ] && version_ge "$_v" "$CMAKE_MIN"; then
    detail "cmake $_v 已满足（>= $CMAKE_MIN）"
    record cmake skip "$_v"
    return 0
  fi

  step "安装 cmake"
  if [ "$OS" = macos ]; then
    ensure_brew && brew_install cmake
  else
    pkg_update_once
    pkg_install cmake
  fi

  if [ "$DRY_RUN" = "1" ]; then
    detail "[dry-run] 若系统 cmake 仍低于 $CMAKE_MIN，将安装便携版 $CMAKE_VERSION"
    record cmake ok "dry-run"
    detail "cmake: dry-run 计划完成"
    return 0
  fi

  refresh_shell

  _v=$(tool_version cmake 2>/dev/null || true)
  if [ -n "$_v" ] && version_ge "$_v" "$CMAKE_MIN"; then
    log "cmake $_v 就绪"
    record cmake ok "$_v"
    return 0
  fi

  warn "系统 cmake 版本过低或安装失败，改用便携版 $CMAKE_VERSION"
  if install_cmake_portable; then
    refresh_shell
    _v=$(tool_version cmake 2>/dev/null || true)
    if [ -n "$_v" ]; then
      log "cmake $_v 就绪（便携版）"
      record cmake ok "$_v"
      return 0
    fi
  fi
  record cmake fail "${_v:--}"
  return 1
}

do_gcc() {
  _v=$(tool_version gcc 2>/dev/null || true)
  if have gcc && have g++ && [ -n "$_v" ] && version_ge "$_v" "$GCC_MIN"; then
    detail "gcc/g++ $_v 已满足（>= $GCC_MIN）"
    record gcc skip "$_v"
    return 0
  fi

  step "安装 gcc / g++"
  if [ "$OS" = macos ]; then
    ensure_brew || { record gcc fail "-"; return 1; }
    brew_install gcc
    refresh_shell
    _gcc=$(brew_best_gcc 2>/dev/null || true)
    if [ -n "$_gcc" ]; then
      _suf=${_gcc##*/gcc-}
      _gxx="$BREW_PREFIX/bin/g++-$_suf"
      link_bin gcc "$_gcc"
      if [ -x "$_gxx" ]; then
        link_bin g++ "$_gxx"
      else
        warn "未找到 g++-$_suf，g++ 保持缺失"
      fi
      detail "已把 Homebrew gcc-$_suf 链接为 gcc/g++"
    else
      warn "Homebrew 未提供版本化 gcc，退化为 clang 别名（非 GNU GCC）"
      if have cc; then link_bin gcc "$(command -v cc)"; fi
      if have c++; then link_bin g++ "$(command -v c++)"; fi
    fi
  else
    pkg_update_once
    pkg_gcc
  fi

  if dry_run_done gcc; then return 0; fi

  refresh_shell
  _v=$(tool_version gcc 2>/dev/null || true)
  if [ -n "$_v" ]; then
    log "gcc $_v 就绪"
    record gcc ok "$_v"
    return 0
  fi
  record gcc fail "-"
  warn "gcc 安装后仍不可用"
  return 1
}

do_clangd() {
  _v=$(tool_version clangd 2>/dev/null || true)
  if have clangd && [ -n "$_v" ] && version_ge "$_v" "$CLANGD_MIN"; then
    detail "clangd $_v 已满足（>= $CLANGD_MIN）"
    record clangd skip "$_v"
    return 0
  fi

  step "安装 clangd"
  if [ "$OS" = macos ]; then
    if ensure_brew; then
      brew_install llvm
      _llvm=$(brew --prefix llvm 2>/dev/null || true)
      if [ -n "$_llvm" ] && [ -x "$_llvm/bin/clangd" ]; then
        link_bin clangd "$_llvm/bin/clangd"
        detail "已链接 $_llvm/bin/clangd"
      fi
    fi
  else
    pkg_update_once
    pkg_clangd
  fi

  if dry_run_done clangd; then return 0; fi

  refresh_shell
  _v=$(tool_version clangd 2>/dev/null || true)
  if [ -n "$_v" ]; then
    log "clangd $_v 就绪"
    record clangd ok "$_v"
    return 0
  fi
  record clangd fail "-"
  warn "clangd 安装后仍不可用（Linux 可追加 clang-tools-extra）"
  return 1
}

do_node() {
  _v=$(tool_version node 2>/dev/null || true)
  if have node && [ -n "$_v" ] && version_ge "$_v" "$NODE_MIN"; then
    detail "node $_v 已满足（>= $NODE_MIN）"
    record node skip "$_v"
    return 0
  fi

  step "安装 node $NODE_VERSION（便携版，跨平台版本一致）"
  if ! install_node_portable; then
    record node fail "-"
    return 1
  fi

  if dry_run_done node; then return 0; fi

  refresh_shell
  _v=$(tool_version node 2>/dev/null || true)
  if [ -n "$_v" ]; then
    log "node $_v 就绪"
    record node ok "$_v"
    return 0
  fi
  record node fail "-"
  return 1
}

# 选出可用的 python 解释器（跳过损坏的 shim / 占位符）
pick_python() {
  _pp_cmd=
  _pp_ver=
  for _pp_c in python3 python; do
    have "$_pp_c" || continue
    _pp_v=$(tool_version "$_pp_c" 2>/dev/null || true)
    if [ -n "$_pp_v" ]; then
      _pp_cmd=$_pp_c
      _pp_ver=$_pp_v
      break
    fi
  done
}

do_python() {
  pick_python
  if [ -n "$_pp_ver" ] && version_ge "$_pp_ver" "$PYTHON_MIN"; then
    detail "python $_pp_ver 已满足（>= $PYTHON_MIN）"
    record python skip "$_pp_ver"
    return 0
  fi

  step "安装 python"
  if [ "$OS" = macos ]; then
    if ensure_brew; then
      brew_install python
      _bp=$BREW_PREFIX
      [ -x "$_bp/bin/python3" ] && link_bin python3 "$_bp/bin/python3"
      [ -x "$_bp/bin/pip3" ] && link_bin pip3 "$_bp/bin/pip3"
    fi
  else
    pkg_update_once
    pkg_python
  fi

  if dry_run_done python; then return 0; fi

  refresh_shell
  # 统一提供 python 命令（仅当系统没有时）
  if ! have python && have python3; then
    _v3=$(tool_version python3 2>/dev/null || true)
    [ -n "$_v3" ] && link_bin python "$(command -v python3)"
  fi

  pick_python
  if [ -n "$_pp_ver" ]; then
    log "python $_pp_ver 就绪"
    record python ok "$_pp_ver"
    return 0
  fi
  record python fail "-"
  warn "python 安装后仍不可用"
  return 1
}

do_vim() {
  _v=$(tool_version vim 2>/dev/null || true)
  if have vim && [ -n "$_v" ] && version_ge "$_v" "$VIM_MIN"; then
    detail "vim $_v 已满足（>= $VIM_MIN）"
    record vim skip "$_v"
    return 0
  fi

  step "安装 vim"
  if [ "$OS" = macos ]; then
    if ! ensure_brew || ! brew_install vim; then
      record vim fail "-"
      return 1
    fi
  else
    pkg_update_once
    pkg_vim
  fi

  if dry_run_done vim; then return 0; fi

  refresh_shell
  _v=$(tool_version vim 2>/dev/null || true)
  if [ -n "$_v" ]; then
    log "vim $_v 就绪"
    record vim ok "$_v"
    return 0
  fi
  record vim fail "-"
  return 1
}

do_vscode() {
  _v=$(tool_version code 2>/dev/null || true)
  if have code && [ -n "$_v" ] && version_ge "$_v" "$VSCODE_MIN"; then
    detail "VSCode $_v 已满足（>= $VSCODE_MIN）"
    record vscode skip "$_v"
    return 0
  fi

  step "安装 Visual Studio Code"
  if [ "$OS" = macos ]; then
    if ensure_brew; then
      brew_cask_install visual-studio-code
      _cli="/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code"
      if [ -x "$_cli" ]; then
        link_bin code "$_cli"
      fi
    fi
  else
    install_vscode_portable || { record vscode fail "-"; return 1; }
  fi

  if dry_run_done vscode; then return 0; fi

  refresh_shell
  _v=$(tool_version code 2>/dev/null || true)
  if [ -n "$_v" ]; then
    log "VSCode $_v 就绪"
    record vscode ok "$_v"
    return 0
  fi
  record vscode fail "-"
  warn "code 命令不可用，请重开终端或手动执行 VSCode 的 'Shell Command: Install code command in PATH'"
  return 1
}

# ---------- dotfiles ----------
vscode_user_dir() {
  if [ "$OS" = macos ]; then
    printf '%s\n' "$HOME/Library/Application Support/Code/User"
  else
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/Code/User"
  fi
}

sync_dotfiles() {
  step "同步 dotfiles（已存在的文件会备份为 *.bak.$TS）"
  backup_and_link "$SKILL_DIR/dotfiles/.gitconfig" "$HOME/.gitconfig"
  backup_and_link "$SKILL_DIR/dotfiles/.vimrc" "$HOME/.vimrc"

  _vd=$(vscode_user_dir)
  backup_and_link "$SKILL_DIR/dotfiles/vscode/settings.json" "$_vd/settings.json"
  backup_and_link "$SKILL_DIR/dotfiles/vscode/keybindings.json" "$_vd/keybindings.json"
}

vscode_recommendations() {
  _ext_file="$SKILL_DIR/dotfiles/vscode/extensions.json"
  [ -f "$_ext_file" ] || return 0
  awk '
    /"recommendations"/ { inlist = 1; next }
    inlist && /\]/ { exit }
    inlist {
      gsub(/[",]/, "")
      gsub(/^[ \t]+|[ \t]+$/, "")
      if ($0 != "") print
    }
  ' "$_ext_file"
}

install_vscode_extensions() {
  have code || return 0
  _installed=$(code --list-extensions 2>/dev/null || true)
  for _ext in $(vscode_recommendations); do
    case "$_installed" in
      *"$_ext"*) detail "扩展已安装: $_ext" ;;
      *)
        if [ "$DRY_RUN" = "1" ]; then
          run code --install-extension "$_ext" --force
        else
          code --install-extension "$_ext" --force >/dev/null 2>&1 || warn "扩展安装失败: $_ext"
        fi
        ;;
    esac
  done
}

# ---------- 汇总产物 ----------
write_env_file() {
  if [ "$DRY_RUN" = "1" ]; then
    detail "[dry-run] 生成 $PREFIX/env.sh"
    return 0
  fi
  mkdir -p "$PREFIX"
  {
    printf '#!/bin/sh\n'
    printf '# 由 dev-env-bootstrap 生成：把工具链加入 PATH\n'
    printf '_dev_env_prefix=%s\n' "'$PREFIX'"
    printf 'case ":$PATH:" in\n'
    printf '  *":$_dev_env_prefix/bin:"*) ;;\n'
    printf '  *) PATH="$_dev_env_prefix/bin:$PATH" ;;\n'
    printf 'esac\n'
    printf 'export PATH\n'
  } > "$PREFIX/env.sh"
  chmod +x "$PREFIX/env.sh" 2>/dev/null || true
}

write_versions_lock() {
  [ "$DRY_RUN" = "1" ] && return 0
  [ -n "$REPORT" ] || return 0
  {
    printf '# dev-env-bootstrap %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ' 2>/dev/null || date)"
    printf '# platform: %s %s\n' "$OS" "$ARCH"
    printf '# tool\tversion\tstatus\n'
    awk -F'\t' '{printf "%s\t%s\t%s\n", $1, $3, $2}' "$REPORT"
  } > "$PREFIX/versions.lock"
}

print_hint() {
  log "工具链位于: $PREFIX"
  detail "激活 PATH:  . \"$PREFIX/env.sh\""
  if [ "$OS" = macos ]; then
    detail "持久生效:    echo 'source \"$PREFIX/env.sh\"' >> ~/.zshrc"
  else
    detail "持久生效:    echo 'source \"$PREFIX/env.sh\"' >> ~/.bashrc"
  fi
  if [ "$DO_DOTFILES" = "1" ]; then
    detail "配置文件已软链到用户目录（原文件已备份）"
  fi
}

# ---------- 主流程 ----------
detect_platform
log "平台: $OS ($ARCH)${PM:+ / 包管理器: $PM}${DISTRO:+ / 发行版: $DISTRO}"
if [ "$DRY_RUN" = "1" ]; then
  log "目标前缀: $PREFIX（dry-run：不会做任何修改）"
else
  log "目标前缀: $PREFIX"
fi

if [ "$DRY_RUN" != "1" ]; then
  mkdir -p "$PREFIX" "$PREFIX/bin" "$PREFIX/toolchain"
  REPORT="$PREFIX/bootstrap-report.txt"
  : > "$REPORT"
fi

PATH="$PREFIX/bin:$PATH"
export PATH

for _tool in $ALL_TOOLS; do
  if selected "$_tool"; then
    "do_$_tool" || FAILED=$((FAILED + 1))
  else
    detail "跳过 $_tool（未选中）"
  fi
done

if [ "$DO_DOTFILES" = "1" ]; then
  sync_dotfiles
  if selected vscode; then
    install_vscode_extensions
  fi
else
  detail "已按 --no-dotfiles 跳过配置同步"
fi

write_env_file
write_versions_lock

if [ "$DRY_RUN" = "1" ]; then
  log "dry-run 完成，未做任何修改"
  exit 0
fi

print_hint

step "环境校验"
if sh "$SCRIPT_DIR/verify.sh" --dir "$PREFIX"; then
  log "全部工具就绪"
else
  warn "存在未就绪的工具，见上方表格与 $REPORT"
  FAILED=$((FAILED + 1))
fi

[ "$FAILED" -eq 0 ] || exit 1
exit 0
