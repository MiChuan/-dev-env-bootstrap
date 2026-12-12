<#
.SYNOPSIS
    Windows zero-dependency dev environment bootstrap (PowerShell 5.1+, winget only).

.DESCRIPTION
    Installs git, cmake, gcc/g++, clangd, vim, node, python and VSCode via winget,
    syncs dotfiles, then generates env.ps1 / versions.lock and runs verification.
    All output is ASCII-only so it renders in any console code page.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\bootstrap.ps1

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\bootstrap.ps1 -DryRun -Target D:\dev-env
#>
param(
    [string]$Target = "$env:USERPROFILE\dev-env",
    [switch]$DryRun,
    [switch]$NoDotfiles,
    [string[]]$Only = @(),
    [string[]]$Skip = @(),
    [switch]$Help
)

$ErrorActionPreference = "Stop"

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$SkillDir = Split-Path -Parent $ScriptDir

. (Join-Path $ScriptDir "lib\common.ps1")

$VersionsFile = Join-Path $SkillDir "manifest\versions.env"
if (-not (Test-Path -LiteralPath $VersionsFile)) {
    Die "Missing version manifest: $VersionsFile"
}
$Versions = Load-Versions $VersionsFile

$Timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$ReportPath = Join-Path $Target "bootstrap-report.txt"
$script:Results = @()
$script:EnvDirs = @()
$script:HaveWinget = Test-Command "winget"

if ($Help) {
    @'
Usage: powershell -ExecutionPolicy Bypass -File bootstrap.ps1 [options]

Options:
  -Target <path>       Install prefix, default %USERPROFILE%\dev-env
  -Only <a,b>          Only handle the listed tools
  -Skip <a,b>          Skip the listed tools
  -NoDotfiles          Do not sync Git/Vim/VSCode configuration
  -DryRun              Print the plan without changing anything
  -Help                Show this help

Tools: git cmake gcc clangd node python vim vscode
'@ | Write-Host
    exit 0
}

# ---------- Tool specs: winget IDs are tried in order ----------
$ToolSpecs = @(
    @{ Name = "git";    Command = "git";    Ids = @("Git.Git");                                Min = "GIT_MIN" },
    @{ Name = "cmake";  Command = "cmake";  Ids = @("Kitware.CMake");                          Min = "CMAKE_MIN" },
    @{ Name = "gcc";    Command = "gcc";    Ids = @("BrechtSanders.WinLibs.POSIX.UCRT");       Min = "GCC_MIN" },
    @{ Name = "clangd"; Command = "clangd"; Ids = @("LLVM.LLVM");                              Min = "CLANGD_MIN" },
    @{ Name = "vim";    Command = "vim";    Ids = @("vim.vim");                                Min = "VIM_MIN" },
    @{ Name = "node";   Command = "node";   Ids = @("OpenJS.NodeJS.LTS");                      Min = "NODE_MIN" },
    @{ Name = "python"; Command = "python"; Ids = @("Python.Python.3.14", "Python.Python.3.13"); Min = "PYTHON_MIN" },
    @{ Name = "vscode"; Command = "code";   Ids = @("Microsoft.VisualStudioCode");             Min = "VSCODE_MIN" }
)

# ---------- Reporting ----------
function Record-Tool {
    param(
        [string]$Tool,
        [string]$Status,
        [string]$Version
    )
    $script:Results += [pscustomobject]@{
        Tool    = $Tool
        Status  = $Status
        Version = $Version
    }
    if (-not $DryRun) {
        Add-Content -LiteralPath $ReportPath -Value ("{0}`t{1}`t{2}" -f $Tool, $Status, $Version) -Encoding UTF8
    }
}

function Test-Selected {
    param([string]$Name)
    if ($Skip -and ($Skip -contains $Name)) { return $false }
    if (-not $Only -or $Only.Count -eq 0) { return $true }
    return ($Only -contains $Name)
}

# Common install locations; winget silent installs are invisible to the current session.
function Add-KnownPaths {
    $candidates = @()
    $candidates += (Join-Path $env:LOCALAPPDATA "Microsoft\WinGet\Links")
    $candidates += (Join-Path $env:ProgramFiles "Git\cmd")
    $candidates += (Join-Path $env:ProgramFiles "CMake\bin")
    $candidates += (Join-Path $env:ProgramFiles "nodejs")
    $candidates += (Join-Path $env:ProgramFiles "LLVM\bin")
    $candidates += (Join-Path $env:LOCALAPPDATA "Programs\Microsoft VS Code\bin")

    $pyRoot = Join-Path $env:LOCALAPPDATA "Programs\Python"
    if (Test-Path -LiteralPath $pyRoot) {
        $pyDir = Get-ChildItem -LiteralPath $pyRoot -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            Select-Object -First 1
        if ($pyDir) {
            $candidates += $pyDir.FullName
            $candidates += (Join-Path $pyDir.FullName "Scripts")
        }
    }

    foreach ($dir in $candidates) {
        if (-not $dir) { continue }
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        Add-SessionPathEntry $dir
        if (-not ($script:EnvDirs -contains $dir)) {
            $script:EnvDirs += $dir
        }
    }
}

function Test-WingetInstalled {
    param([string]$Id)
    & winget list --id $Id -e --accept-source-agreements | Out-Null
    return ($LASTEXITCODE -eq 0)
}

function Invoke-WingetInstall {
    param([string]$Id)
    if (Test-WingetInstalled $Id) {
        Write-Detail "Package $Id already installed; trying upgrade"
        & winget upgrade --id $Id -e --silent --disable-interactivity `
            --accept-source-agreements --accept-package-agreements | Out-Host
    }
    else {
        & winget install --id $Id -e --silent --disable-interactivity `
            --accept-source-agreements --accept-package-agreements | Out-Host
    }
    return ($LASTEXITCODE -eq 0)
}

function Get-FirstVersion {
    param([string[]]$Candidates)
    foreach ($name in $Candidates) {
        if (Test-Command $name) {
            $version = Get-ToolVersion $name
            if ($version) { return $version }
        }
    }
    return $null
}

function Install-Tool {
    param($Spec)

    $minimum = $Versions[$Spec.Min]
    $candidates = @($Spec.Command)
    if ($Spec.Name -eq "python") { $candidates += "py" }

    $current = Get-FirstVersion $candidates
    if ($current -and (Test-VersionGe $current $minimum)) {
        Write-Detail "$($Spec.Name) $current already satisfied (>= $minimum)"
        Record-Tool $Spec.Name "skip" $current
        return $true
    }

    Write-Step "Installing $($Spec.Name)"

    if ($DryRun) {
        Write-Detail "[dry-run] winget install --id $($Spec.Ids[0]) -e --silent"
        Record-Tool $Spec.Name "ok" "dry-run"
        return $true
    }

    if (-not $script:HaveWinget) {
        Warn "winget not found; cannot install $($Spec.Name). Install App Installer and re-run."
        Record-Tool $Spec.Name "fail" "-"
        return $false
    }

    $installed = $false
    foreach ($id in $Spec.Ids) {
        if (Invoke-WingetInstall $id) {
            $installed = $true
            break
        }
        Write-Detail "Package $id failed; trying next candidate"
    }

    Update-SessionPath
    Add-KnownPaths

    $newVersion = Get-FirstVersion $candidates

    if (-not $installed -and -not $newVersion) {
        Record-Tool $Spec.Name "fail" "-"
        return $false
    }

    if ($newVersion) {
        if (Test-VersionGe $newVersion $minimum) {
            Log "$($Spec.Name) $newVersion ready"
            Record-Tool $Spec.Name "ok" $newVersion
            return $true
        }
        Warn "$($Spec.Name) $newVersion is still below $minimum"
        Record-Tool $Spec.Name "fail" $newVersion
        return $false
    }

    Warn "$($Spec.Name) installed but not visible in this session; reopen the terminal"
    Record-Tool $Spec.Name "ok" "pending-reload"
    return $true
}

# The Microsoft Store 'python' placeholder shadows the real interpreter; py is reliable.
function Ensure-PythonShim {
    if ((Test-Command "python") -and (Get-ToolVersion "python")) { return }
    if (-not (Test-Command "py")) { return }

    $binDir = Join-Path $Target "bin"
    if ($DryRun) {
        Write-Detail "[dry-run] create $binDir\python.cmd (python -> py)"
        return
    }

    New-Item -ItemType Directory -Path $binDir -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $binDir "python.cmd") -Value @("@echo off", "py %*") -Encoding ASCII
    Add-SessionPathEntry $binDir
    if (-not ($script:EnvDirs -contains $binDir)) {
        $script:EnvDirs += $binDir
    }
    Write-Detail "Created python.cmd shim (python -> py)"
}

# ---------- dotfiles ----------
function Sync-Dotfiles {
    Write-Step "Syncing dotfiles (existing files are backed up as *.bak.$Timestamp)"
    $pairs = @(
        @{ Src = (Join-Path $SkillDir "dotfiles\.gitconfig");              Dst = (Join-Path $env:USERPROFILE ".gitconfig") },
        @{ Src = (Join-Path $SkillDir "dotfiles\.vimrc");                  Dst = (Join-Path $env:USERPROFILE "_vimrc") },
        @{ Src = (Join-Path $SkillDir "dotfiles\vscode\settings.json");    Dst = (Join-Path $env:APPDATA "Code\User\settings.json") },
        @{ Src = (Join-Path $SkillDir "dotfiles\vscode\keybindings.json"); Dst = (Join-Path $env:APPDATA "Code\User\keybindings.json") }
    )

    foreach ($pair in $pairs) {
        if (-not (Test-Path -LiteralPath $pair.Src)) {
            Warn "Missing template: $($pair.Src)"
            continue
        }
        if ($DryRun) {
            Write-Detail "[dry-run] link $($pair.Src) -> $($pair.Dst)"
            continue
        }
        BackupAndLink -Source $pair.Src -Dest $pair.Dst -Timestamp $Timestamp
    }
}

function Install-VSCodeExtensions {
    $extFile = Join-Path $SkillDir "dotfiles\vscode\extensions.json"
    if (-not (Test-Path -LiteralPath $extFile)) { return }
    if (-not (Test-Command "code")) { return }

    $installed = @()
    if (-not $DryRun) {
        $installed = & code --list-extensions
    }

    $recommendations = (Get-Content -LiteralPath $extFile -Raw | ConvertFrom-Json).recommendations
    foreach ($ext in $recommendations) {
        if ($installed -contains $ext) {
            Write-Detail "Extension already installed: $ext"
            continue
        }
        if ($DryRun) {
            Write-Detail "[dry-run] code --install-extension $ext"
            continue
        }
        & code --install-extension $ext --force | Out-Null
        if ($LASTEXITCODE -ne 0) { Warn "Failed to install extension: $ext" }
    }
}

# ---------- Generated files ----------
function Write-EnvFile {
    if ($DryRun) {
        Write-Detail "[dry-run] create $(Join-Path $Target 'env.ps1')"
        return
    }

    $lines = @(
        '# Generated by dev-env-bootstrap. Activate with:  . "<prefix>\env.ps1"',
        '$__machine = [Environment]::GetEnvironmentVariable("Path", "Machine")',
        '$__user = [Environment]::GetEnvironmentVariable("Path", "User")',
        '$env:Path = "$__machine;$__user"',
        '$__extra = @('
    )
    foreach ($dir in $script:EnvDirs) {
        $escaped = $dir -replace "'", "''"
        $lines += "    '$escaped'"
    }
    $lines += ')'
    $lines += 'foreach ($__p in $__extra) { if ((Test-Path -LiteralPath $__p) -and ($env:Path -notlike "*$__p*")) { $env:Path = "$__p;$env:Path" } }'
    $lines += 'Remove-Variable __machine, __user, __extra, __p -ErrorAction SilentlyContinue'

    Set-Content -LiteralPath (Join-Path $Target "env.ps1") -Value $lines -Encoding UTF8
}

function Write-VersionsLock {
    if ($DryRun) { return }
    $lines = @(
        ("# dev-env-bootstrap {0}" -f (Get-Date -Format "o")),
        ("# platform: windows {0}" -f $env:PROCESSOR_ARCHITECTURE),
        "# tool`tversion`tstatus"
    )
    foreach ($row in $script:Results) {
        $lines += ("{0}`t{1}`t{2}" -f $row.Tool, $row.Version, $row.Status)
    }
    Set-Content -LiteralPath (Join-Path $Target "versions.lock") -Value $lines -Encoding UTF8
}

# ---------- Main ----------
if ($DryRun) {
    Log "Target: $Target (dry run: no changes will be made)"
}
else {
    if (-not (Test-Path -LiteralPath $Target)) {
        New-Item -ItemType Directory -Path $Target -Force | Out-Null
    }
    Set-Content -LiteralPath $ReportPath -Value "" -Encoding UTF8
    Log "Target: $Target"
}

Log "Platform: Windows $env:PROCESSOR_ARCHITECTURE"
if (-not $script:HaveWinget) {
    Warn "winget not found: missing tools cannot be installed (Windows 11 ships it; Windows 10 needs App Installer)"
}

Update-SessionPath
Add-KnownPaths

$failed = 0
foreach ($spec in $ToolSpecs) {
    if (-not (Test-Selected $spec.Name)) {
        Write-Detail "Skip $($spec.Name) (not selected)"
        continue
    }
    if (-not (Install-Tool $spec)) {
        $failed++
    }
    if ($spec.Name -eq "python") {
        Ensure-PythonShim
    }
    if ($spec.Name -eq "gcc" -and -not $DryRun) {
        $gxx = Get-ToolVersion "g++"
        if (-not $gxx) {
            Warn "g++ not available (WinLibs normally ships it; reopen the terminal and retry)"
            $failed++
        }
        else {
            Write-Detail "g++ $gxx ready"
        }
    }
}

if ($NoDotfiles) {
    Write-Detail "Skipping dotfiles (-NoDotfiles)"
}
else {
    Sync-Dotfiles
}

if ((Test-Selected "vscode") -and (Test-Command "code")) {
    Install-VSCodeExtensions
}

Write-EnvFile
Write-VersionsLock

if ($DryRun) {
    Log "Dry run finished; nothing was changed"
    exit 0
}

Log "Toolchain prefix: $Target"
Write-Detail "Activate PATH: . `"$Target\env.ps1`""
Write-Detail "Persist:       add the same line to `$PROFILE"
Write-Detail "Report:        $ReportPath"

Write-Step "Verifying environment"
$verify = Join-Path $ScriptDir "verify.ps1"
& powershell -NoProfile -ExecutionPolicy Bypass -File $verify -Target $Target
if ($LASTEXITCODE -ne 0) {
    if ($failed -gt 0) {
        Warn "$failed tool(s) failed during installation; see $ReportPath"
    }
    else {
        Warn "Verification failed; see the table above and $ReportPath"
    }
    exit 1
}

Log "All tools are ready"
exit 0
