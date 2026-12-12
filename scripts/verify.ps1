<#
.SYNOPSIS
    Verify the Windows toolchain against the minimum versions in manifest/versions.env.

.DESCRIPTION
    Exit code 0 = everything ready; 1 = something is missing or too old.
    Output is ASCII-only so it renders in any console code page.

.EXAMPLE
    powershell -ExecutionPolicy Bypass -File .\verify.ps1
#>
param(
    [string]$Target = "$env:USERPROFILE\dev-env"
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

$env:Path = "$Target\bin;$env:Path"
Update-SessionPath

function Check-Tool {
    param(
        [string]$Label,
        [string]$Minimum,
        [string[]]$Candidates
    )

    $foundButUnparsed = $false
    foreach ($name in $Candidates) {
        if (-not (Test-Command $name)) { continue }
        $version = Get-ToolVersion $name
        if (-not $version) {
            # Store placeholder or broken shim: try the next candidate
            $foundButUnparsed = $true
            continue
        }
        if (Test-VersionGe $version $Minimum) {
            return [pscustomobject]@{ Label = $Label; Minimum = $Minimum; Actual = $version; Status = "OK"; Ok = $true }
        }
        return [pscustomobject]@{ Label = $Label; Minimum = $Minimum; Actual = $version; Status = "TOO OLD"; Ok = $false }
    }

    if ($foundButUnparsed) {
        return [pscustomobject]@{ Label = $Label; Minimum = $Minimum; Actual = "unparsed"; Status = "ERROR"; Ok = $false }
    }
    return [pscustomobject]@{ Label = $Label; Minimum = $Minimum; Actual = "-"; Status = "MISSING"; Ok = $false }
}

$checks = @(
    @{ Label = "git";    Min = "GIT_MIN";    Cmd = @("git") },
    @{ Label = "cmake";  Min = "CMAKE_MIN";  Cmd = @("cmake") },
    @{ Label = "gcc";    Min = "GCC_MIN";    Cmd = @("gcc") },
    @{ Label = "g++";    Min = "GCC_MIN";    Cmd = @("g++") },
    @{ Label = "clangd"; Min = "CLANGD_MIN"; Cmd = @("clangd") },
    @{ Label = "vim";    Min = "VIM_MIN";    Cmd = @("vim") },
    @{ Label = "node";   Min = "NODE_MIN";   Cmd = @("node") },
    @{ Label = "python"; Min = "PYTHON_MIN"; Cmd = @("python", "py") },
    @{ Label = "code";   Min = "VSCODE_MIN"; Cmd = @("code") }
)

Write-Host ""
Write-Host "Developer environment check - Windows $env:PROCESSOR_ARCHITECTURE" -ForegroundColor White
Write-Host "Prefix: $Target"
Write-Host ""
Write-Host ("{0,-10} {1,-13} {2,-13} {3}" -f "TOOL", "REQUIRED", "ACTUAL", "STATUS")
Write-Host ("{0,-10} {1,-13} {2,-13} {3}" -f "----------", "-------------", "-------------", "------")

$failed = 0
$missing = @()

foreach ($check in $checks) {
    $minimum = $Versions[$check.Min]
    $row = Check-Tool -Label $check.Label -Minimum $minimum -Candidates $check.Cmd

    if ($row.Ok) {
        Write-Host ("{0,-10} {1,-13} {2,-13} {3}" -f $row.Label, ">= $minimum", $row.Actual, $row.Status)
    }
    else {
        Write-Host ("{0,-10} {1,-13} {2,-13} {3}" -f $row.Label, ">= $minimum", $row.Actual, $row.Status) -ForegroundColor Yellow
        $failed++
        $missing += $row.Label
    }
}

Write-Host ""
if ($failed -eq 0) {
    Write-Host "Result: all tools ready" -ForegroundColor Green
    exit 0
}

Write-Host ("Result: {0} item(s) not ready: {1}" -f $failed, ($missing -join ", ")) -ForegroundColor Yellow
Write-Host "Next steps:"
Write-Host ("  - Re-run bootstrap: powershell -ExecutionPolicy Bypass -File `"{0}\bootstrap.ps1`" -Target `"{1}`"" -f $ScriptDir, $Target)
Write-Host ("  - Or read {0}\bootstrap-report.txt" -f $Target)
exit 1
