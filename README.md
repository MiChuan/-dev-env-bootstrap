# dev-env-bootstrap

跨平台**零依赖**开发环境引导：在 Windows / macOS / Linux 上从裸机安装
`git`、`cmake`、`gcc`/`g++`、`clangd`、`vim`、`nodejs`、`python`、`VSCode`，并同步编辑器配置。

- 不依赖 pixi / conda / Python / Node / pip / npm 等任何运行时
- 获取层使用平台原生能力：winget、Xcode CLT + Homebrew、发行版包管理器
- 全部工具收敛到单一前缀目录（默认 `~/dev-env`），一个 PATH 入口即可激活
- 版本下限集中声明在 `manifest/versions.env`，安装后用 `verify` 闭环校验
- 幂等：已满足版本的工具跳过；dotfiles 先备份再软链

## 快速开始

### macOS / Linux

```bash
sh scripts/bootstrap.sh --dry-run   # 预览
sh scripts/bootstrap.sh             # 安装到 ~/dev-env
. ~/dev-env/env.sh                  # 激活 PATH
```

### Windows

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\bootstrap.ps1 -DryRun
powershell -ExecutionPolicy Bypass -File .\scripts\bootstrap.ps1
. $HOME\dev-env\env.ps1
```

> Windows 脚本输出为英文，避免 PowerShell 5.1 在不同代码页下乱码；文档为中文。

## 目录结构

```
dev-env-bootstrap/
├── SKILL.md                 # Skill 定义、完整用法与故障排查
├── README.md
├── manifest/versions.env    # 版本下限 + 便携工具版本
├── scripts/
│   ├── bootstrap.sh         # macOS/Linux 引导
│   ├── bootstrap.ps1        # Windows 引导
│   ├── verify.sh            # macOS/Linux 校验
│   ├── verify.ps1           # Windows 校验
│   └── lib/common.{sh,ps1}  # 公共函数
└── dotfiles/
    ├── .gitconfig
    ├── .vimrc
    └── vscode/{settings,extensions,keybindings}.json
```

## 校验

```bash
sh scripts/verify.sh --dir ~/dev-env
```

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\verify.ps1
```

逐项打印工具与版本，任一缺失或低于下限时返回非零退出码。

## 常用参数

| bootstrap.sh | bootstrap.ps1 | 说明 |
| --- | --- | --- |
| `--dir <路径>` | `-Target <路径>` | 安装前缀 |
| `--only a,b` | `-Only a,b` | 只处理指定工具 |
| `--skip a,b` | `-Skip a,b` | 跳过指定工具 |
| `--no-dotfiles` | `-NoDotfiles` | 不同步配置 |
| `--dry-run` | `-DryRun` | 只打印计划 |

工具名：`git cmake gcc clangd node python vim vscode`。

## 自定义

- 版本下限：编辑 `manifest/versions.env`
- 便携工具升级：修改 `NODE_VERSION` / `CMAKE_VERSION`
- 国内加速：`NODEJS_MIRROR=https://npmmirror.com/mirrors/node sh scripts/bootstrap.sh`

完整说明见 `SKILL.md`。

## 许可

见 `LICENSE`。
