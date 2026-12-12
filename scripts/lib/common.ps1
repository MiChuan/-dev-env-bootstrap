# scripts/lib/common.ps1
# Shared helpers for the Windows bootstrap/verify scripts (Windows PowerShell 5.1).
# Depends only on .NET and built-in PowerShell cmdlets; no modules required.
# Messages are ASCII-only so output renders in any console code page.

function Log {
    param([string]$Message)
    Write-Host "[bootstrap] $Message" -ForegroundColor Green
}

function Warn {
    param([string]$Message)
    Write-Host "[warn] $Message" -ForegroundColor Yellow
}

function Die {
    param([string]$Message)
    Write-Host "[error] $Message" -ForegroundColor Red
    exit 1
}

function Write-Step {
    param([string]$Message)
    Write-Host ""
    Write-Host "==> $Message" -ForegroundColor Cyan
}

function Write-Detail {
    param([string]$Message)
    Write-Host "    $Message" -ForegroundColor DarkGray
}

function Test-Command {
    param([string]$Name)
    return [bool](Get-Command -Name $Name -ErrorAction SilentlyContinue)
}

# First dotted version in the output; gcc/g++ use -dumpfullversion when available.
function Get-ToolVersion {
    param([Parameter(Mandatory = $true)][string]$Name)

    if (-not (Test-Command $Name)) { return $null }

    $text = $null
    try {
        if ($Name -eq 'gcc' -or $Name -eq 'g++') {
            $dump = & $Name -dumpfullversion 2>$null
            if ($dump) { $text = [string]$dump }
        }
        if (-not $text) {
            $out = & $Name --version 2>$null
            if ($out) { $text = [string]($out | Select-Object -First 1) }
        }
    }
    catch {
        return $null
    }

    if (-not $text) { return $null }
    $match = [regex]::Match($text, '\d+(\.\d+)+')
    if ($match.Success) { return $match.Value }
    return $null
}

# A >= B, segment by segment; missing segments count as 0.
function Test-VersionGe {
    param(
        [string]$Actual,
        [string]$Minimum
    )

    if (-not $Actual -or -not $Minimum) { return $false }

    $a = $Actual.Split('.')
    $b = $Minimum.Split('.')
    $count = [Math]::Max($a.Length, $b.Length)

    for ($i = 0; $i -lt $count; $i++) {
        $x = 0
        $y = 0
        if ($i -lt $a.Length) { [void][int]::TryParse($a[$i], [ref]$x) }
        if ($i -lt $b.Length) { [void][int]::TryParse($b[$i], [ref]$y) }
        if ($x -gt $y) { return $true }
        if ($x -lt $y) { return $false }
    }
    return $true
}

# Parse KEY=VALUE lines (comments and quotes tolerated).
function Load-Versions {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Version manifest not found: $Path"
    }

    $result = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        if ($line -match '^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$') {
            $key = $matches[1]
            $value = $matches[2]
            $comment = $value.IndexOf('#')
            if ($comment -ge 0) { $value = $value.Substring(0, $comment) }
            $value = $value.Trim().Trim('"').Trim("'")
            if ($value) { $result[$key] = $value }
        }
    }
    return $result
}

# Re-read PATH from the registry: freshly installed tools are invisible to open shells.
function Update-SessionPath {
    $parts = @()
    # Keep the current session order first: prepended tool dirs must win over
    # older registry entries (e.g. a different VSCode fork earlier in PATH).
    if ($env:Path) { $parts += $env:Path.Split(';') }
    foreach ($scope in @('Machine', 'User')) {
        $raw = [Environment]::GetEnvironmentVariable('Path', $scope)
        if ($raw) { $parts += $raw.Split(';') }
    }

    $seen = @{}
    $list = New-Object System.Collections.Generic.List[string]
    foreach ($part in $parts) {
        if (-not $part) { continue }
        $key = $part.ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            $list.Add($part)
        }
    }
    $env:Path = ($list -join ';')
}

function Add-SessionPathEntry {
    param([string]$Directory)
    if (-not $Directory) { return }
    if (-not (Test-Path -LiteralPath $Directory)) { return }
    $env:Path = "$Directory;$env:Path"
}

# Symlink first, then hardlink, then copy. Existing files are backed up first.
function BackupAndLink {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Dest,
        [Parameter(Mandatory = $true)][string]$Timestamp
    )

    $parent = Split-Path -Parent $Dest
    if ($parent -and -not (Test-Path -LiteralPath $parent)) {
        New-Item -ItemType Directory -Path $parent -Force | Out-Null
    }

    if (Test-Path -LiteralPath $Dest) {
        $item = Get-Item -LiteralPath $Dest -Force
        if ($item.LinkType -eq 'SymbolicLink' -and (@($item.Target) -contains $Source)) {
            Write-Detail "Already linked, skipping: $Dest"
            return
        }
        $backup = "$Dest.bak.$Timestamp"
        Move-Item -LiteralPath $Dest -Destination $backup -Force
        Warn "Backed up: $Dest -> $backup"
    }

    try {
        New-Item -ItemType SymbolicLink -Path $Dest -Target $Source -Force | Out-Null
        return
    }
    catch {
        Warn "Symlink failed (needs Developer Mode or admin); trying hardlink"
    }

    try {
        New-Item -ItemType HardLink -Path $Dest -Target $Source -Force | Out-Null
        return
    }
    catch {
        Copy-Item -LiteralPath $Source -Destination $Dest -Force
        Warn "Fell back to a copy (re-sync after editing dotfiles): $Dest"
    }
}
