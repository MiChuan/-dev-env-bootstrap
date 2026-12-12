---
name: dev-env-bootstrap
description: 跨平台零依赖开发环境搭建 —— 在 Windows/macOS/Linux 上从裸机一键安装 git、cmake、gcc/g++、clangd、vim、nodejs、python、VSCode，并同步 dotfiles。当用户要求搭建/安装/初始化开发环境、bootstrap 开发机、重装或迁移开发环境、跨平台统一工具链时使用。
version: "2.0.0"
author: "CodeBuddy AI"
created: "2026-12-05"
updated: "2026-12-12"
---

# Dev Env Bootstrap Skill

从一台**没有任何开发工具**的裸机，在 Windows / macOS / Linux 上搭建出可重复、可校验的开发环境。

核心设计：**平台原生获取层 + 统一前缀 + 单一版本清单 + 校验闭环**，不依赖 pixi、conda、Python、Node 或任何包管理器预装。

## 「零依赖」的确切含义

| 平台 | 运行引导脚本只需要 | 工具获取层 |
| --- | --- | --- |
| Windows | Windows PowerShell 5.1+、winget（Win11 内置） | winget |
| macOS | `/bin/sh`、`curl`、Xcode Command Line Tools | Xcode CLT + Homebrew（脚本自动安装） |
| Linux | `/bin/sh`、`curl` 或 `wget`、发行版包管理器、sudo | apt / dnf / pacman / zypper / apk |

不需要额外安装 Git、Python、Node、pixi、pip、npm 或任何第三方运行时；系统自带的 winget、发行版包管理器与 Xcode CLT 除外；macOS 的 Homebrew 由脚本自行安装。

安装结果全部落在单一前缀目录（默认 `~/dev-env`），只需把一个 `bin` 目录加入 PATH，卸载即删除目录。

## 快速开始

### macOS / Linux

```bash
# 预览计划（不产生任何修改）
sh <skill-directory>/scripts/bootstrap.sh --dry-run

# 正式安装
sh <skill-directory>/scripts/bootstrap.sh
```

### Windows

```powershell
# 预览计划
powershell -ExecutionPolicy Bypass -File <skill-directory>\scripts\bootstrap.ps1 -DryRun

# 正式安装
powershell -ExecutionPolicy Bypass -File <skill-directory>\scripts\bootstrap.ps1
```

> `<skill-directory>` 指本 `SKILL.md` 所在目录，不是用户项目目录。
> Windows 脚本输出为英文：PowerShell 5.1 的控制台输出受系统代码页影响，英文可避免任意终端下的乱码；文档为中文。

`--only` / `-Only` 只影响工具安装，dotfiles 同步仍需用 `--no-dotfiles` 单独关闭。

## 参数

`bootstrap.sh`：

| 参数 | 说明 |
| --- | --- |
| `--dir <路径>` | 安装前缀，默认 `~/dev-env`（也可用 `DEV_ENV_DIR`） |
| `--only git,cmake` | 只处理指定工具 |
| `--skip vim,vscode` | 跳过指定工具 |
| `--no-dotfiles` | 不同步 Git/Vim/VSCode 配置 |
| `--dry-run` | 只打印计划，不安装、不写文件 |
| `--help` | 帮助 |

`bootstrap.ps1`：`-Target`、`-Only`、`-Skip`、`-NoDotfiles`、`-DryRun`、`-Help`，含义相同。

工具名统一为：`git cmake gcc clangd node python vim vscode`（`gcc` 同时覆盖 `g++`）。

## 工具矩阵

版本下限集中声明在 `manifest/versions.env`，安装时优先取平台原生源的最新稳定版，低于下限才升级。

| 工具 | 下限 | Windows（winget） | macOS | Linux |
| --- | --- | --- | --- | --- |
| git | 2.30 | `Git.Git` | Xcode CLT 自带 | 发行版 `git` |
| cmake | 3.20 | `Kitware.CMake` | Homebrew `cmake` | 发行版；低于下限时用便携版 4.4.4 |
| gcc / g++ | 11 | `BrechtSanders.WinLibs.POSIX.UCRT`（MinGW-w64） | Homebrew `gcc`，链接为 `gcc`/`g++` | 发行版 `gcc` `g++` |
| clangd | 14 | `LLVM.LLVM` | Homebrew `llvm`（keg-only，链接到前缀） | `clangd` / `clang-tools-extra` |
| vim | 8.2 | `vim.vim` | 系统 vim，过旧则 Homebrew | 发行版 `vim` |
| node | 20 | `OpenJS.NodeJS.LTS`（26.x） | 官方 tar.gz 26.15.0 | 官方 tar.gz 26.15.0 |
| python | 3.10 | `Python.Python.3.14`（Store 占位符时生成 `python.cmd`） | Homebrew `python` | `python3` + pip + venv |
| vscode | 1.80 | `Microsoft.VisualStudioCode` | Homebrew cask + CLI 链接 | 官方 tar.gz + 桌面入口 |

版本策略：
- **跨平台一致**：Node、CMake 使用固定版本的官方归档（Windows 侧由 winget 取同一大版本）。
- **平台原生**：Git、GCC、Vim、Python 使用各平台最新稳定版，只保证下限；`verify` 通过后再把实际版本写入 `versions.lock`。

## 目录结构

```
dev-env-bootstrap/
├── SKILL.md
├── README.md
├── manifest/
│   └── versions.env            # 版本下限与便携版本（唯一事实来源）
├── scripts/
│   ├── bootstrap.sh            # macOS/Linux 引导
│   ├── bootstrap.ps1           # Windows 引导
│   ├── verify.sh               # macOS/Linux 校验
│   ├── verify.ps1              # Windows 校验
│   └── lib/
│       ├── common.sh           # 公共函数：版本比较、平台探测、包管理、软链
│       └── common.ps1
└── dotfiles/
    ├── .gitconfig
    ├── .vimrc
    └── vscode/
        ├── settings.json       # 跨平台，无绝对路径
        ├── extensions.json
        └── keybindings.json
```

安装后的前缀（以 `~/dev-env` 为例）：

```
dev-env/
├── bin/                  # 便携工具与 shim（node、cmake、code、gcc、clangd…）
├── toolchain/            # 解压后的便携归档
├── env.sh | env.ps1      # 一行激活 PATH
├── versions.lock         # 本次安装的实际版本
└── bootstrap-report.txt  # 每个工具的安装结果
```

## 激活 PATH

```bash
# macOS / Linux
. ~/dev-env/env.sh
```

```powershell
# Windows PowerShell
. $HOME\dev-env\env.ps1
```

持久化：把上面这条命令加入 shell 启动文件（macOS `~/.zshrc`、Linux `~/.bashrc`、Windows `$PROFILE`）。脚本**不会**自动改写这些文件。

> 从 Dock / 桌面图标启动 VSCode 时，GUI 进程不继承 shell 的 PATH，clangd 扩展可能找不到 `clangd`。
> 解决：从已激活的终端执行 `code .` 启动，或在 VSCode 设置中显式填写 `clangd.path`。

## dotfiles

| 模板 | macOS/Linux | Windows |
| --- | --- | --- |
| `.gitconfig` | `~/.gitconfig` | `~/.gitconfig` |
| `.vimrc` | `~/.vimrc` | `~/_vimrc`（Vim 在 Windows 的首选路径） |
| `vscode/settings.json` | `…/Code/User/settings.json` | `%APPDATA%\Code\User\settings.json` |
| `vscode/keybindings.json` | 同上 | 同上 |

- 已存在的目标文件先备份为 `*.bak.<时间戳>`，再建软链。
- Windows 软链失败时自动退化为**硬链接**，再失败则复制（并提示重新同步）。
- 已经是正确软链时直接跳过，脚本可重复运行。
- 不需要配置同步时加 `--no-dotfiles`。

## 校验

```bash
sh <skill-directory>/scripts/verify.sh --dir ~/dev-env
```

```powershell
powershell -ExecutionPolicy Bypass -File <skill-directory>\scripts\verify.ps1 -Target $HOME\dev-env
```

输出逐项版本表格；任一工具缺失或低于下限时以非零码退出，并给出下一步命令。`bootstrap` 结束时会自动调用对应的校验脚本。

## 自定义

1. **调整版本下限**：编辑 `manifest/versions.env` 中的 `*_MIN`，两个平台脚本与两个校验脚本同时生效。
2. **升级便携工具**：修改 `NODE_VERSION` / `CMAKE_VERSION` 后重跑引导脚本。
3. **加速 Node 下载**：设置镜像后再运行，例如
   ```bash
   NODEJS_MIRROR=https://npmmirror.com/mirrors/node sh scripts/bootstrap.sh
   ```
4. **追加工具**：在 `bootstrap.sh` 增加 `do_<tool>()`、在 `bootstrap.ps1` 的 `$ToolSpecs` 增加一行、在 `verify.*` 增加一行检查，保持三个平台一致。

## 故障排查

| 现象 | 原因 | 处理 |
| --- | --- | --- |
| Windows 提示找不到 winget | Win10 未安装 App Installer | 从 Microsoft Store 安装 App Installer，或改用 Win11 |
| winget 安装时弹出 UAC | 部分包只提供机器级安装 | 允许提权，或在管理员终端重跑 |
| Windows 软链失败 | 未开启开发者模式 / 无管理员权限 | 脚本自动降级为硬链接或复制；也可开启「开发者模式」 |
| macOS 等待 Xcode CLT 超时 | 系统安装窗口未完成 | 完成安装后重跑脚本（脚本幂等） |
| Homebrew 安装要求输入密码 | 首次创建 `/opt/homebrew` | 在交互终端中执行，或手动安装 Homebrew 后重跑 |
| macOS 上 `gcc` 不是 GNU GCC | 回退到了 clang 别名 | 查看脚本输出；确认 `brew install gcc` 成功后重跑 |
| Windows 的 gcc 与 MSVC 不兼容 | MinGW-w64 使用不同 ABI | 需要 MSVC 时另行安装 Visual Studio Build Tools |
| VSCode 扩展找不到 clangd | GUI 未继承 PATH | 从终端 `code .` 启动，或设置 `clangd.path` |
| Linux 上 node 不是发行版版本 | 使用了便携 Node | 正常行为；`env.sh` 已把前缀 `bin` 置于 PATH 前 |
| Alpine 无法安装 VSCode | musl 不兼容官方 glibc 构建 | 手动安装或使用 VS Code Web |
| 国内下载慢 | 官方源较远 | 使用 `NODEJS_MIRROR`；Linux 可换发行版镜像源 |

## 设计说明（相对旧方案的变化）

旧方案用 pixi + conda-forge 统一托管工具链，存在实际问题：

1. 需要额外的引导二进制与 `pixi shell`，工具只在特定 shell 内可见，脱离 shell 就找不到编译器；
2. Windows 上 conda 的 `c-compiler` 是 mingw-w64，ABI 与 MSVC 不一致，调试体验也与原生工具链不同；
3. VSCode 仍需单独安装，并未真正「一键」；
4. 首次安装要拉取完整的 conda 环境，体积和耗时都偏大；
5. 追求精确锁定的收益在 git/gcc/vim 这类强平台差异的工具上有限。

新方案改为「平台原生获取层」，只对 Node、CMake 使用固定版本的官方归档来保证跨平台一致，并把所有可移植工具收敛到单一前缀目录；安装、激活、校验三条链路互补，任何一步失败都能从 `bootstrap-report.txt` 与 `versions.lock` 定位。

## 安全与权限

- 只从操作系统包管理器或厂商官方地址获取软件；Node 归档会对照官方 `SHASUMS256.txt` 校验 SHA-256。
- 需要提权的场景仅限：Linux 包管理器、Homebrew 安装、Xcode CLT 安装。
- 不修改系统级 PATH，不写入 shell rc；dotfiles 采用「备份 + 软链」，可随时回滚。
- 所有安装步骤幂等：已满足版本下限的工具直接跳过，不会反复安装或覆盖配置。

## 已知限制

- 不提供 MSVC 编译器（Windows 上是 MinGW-w64）。
- Linux 上的 VSCode 为便携安装，不参与系统级自动更新。
- 版本以「下限 + 实际记录」管理，不提供逐字节一致的锁定环境；需要强隔离时建议配合容器。
