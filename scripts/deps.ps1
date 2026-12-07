# Installs everything TraceOverlay needs on Windows: the Python venv, FFmpeg,
# the Visual Studio C++ toolchain + Windows SDK, Developer Mode and Flutter.
# Safe to re-run: every step checks first and only installs what is missing.
#
#   powershell -ExecutionPolicy Bypass -File scripts\deps.ps1 [-PythonOnly]

param([switch]$PythonOnly)

$ErrorActionPreference = 'Continue'   # native tools report via exit codes, checked below
$Root = Split-Path -Parent $PSScriptRoot
Set-Location $Root

$VenvPy = Join-Path $Root '.venv\Scripts\python.exe'
$FlutterHome = Join-Path $env:USERPROFILE 'develop\flutter'
# Newest first. 3.14 is left out: zstd (needed by asammdf) has no prebuilt
# Windows wheel for it and would have to be compiled.
$PythonVersions = @('3.13', '3.12', '3.11')
# What `flutter build windows` needs from Visual Studio.
$VsComponents = @(
    'Microsoft.VisualStudio.Component.VC.Tools.x86.x64',
    'Microsoft.VisualStudio.Component.VC.CMake.Project',
    'Microsoft.VisualStudio.Component.Windows11SDK.26100'
)

function Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Ok($msg)   { Write-Host "    $msg" -ForegroundColor Green }
function Warn($msg) { Write-Host "    $msg" -ForegroundColor Yellow }
function Fail($msg) { Write-Host "`nERROR: $msg" -ForegroundColor Red; exit 1 }
function Have($cmd) { [bool](Get-Command $cmd -ErrorAction SilentlyContinue) }

function Update-SessionPath {
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = "$machine;$user;$env:Path"
}

function Install-Winget($id, $extra = @()) {
    if (-not (Have winget)) { Fail "winget is missing. Install 'App Installer' from the Microsoft Store and re-run." }
    & winget install -e --id $id --accept-source-agreements --accept-package-agreements @extra
    Update-SessionPath
}

# --- Python ------------------------------------------------------------------

function Find-Python {
    if (-not (Have py)) { return $null }
    foreach ($v in $PythonVersions) {
        & py "-$v" -c "import sys" 2>$null
        if ($LASTEXITCODE -eq 0) { return $v }
    }
    return $null
}

function Install-Requirements {
    & $VenvPy -m pip install --disable-pip-version-check -r requirements-dev.txt
    return ($LASTEXITCODE -eq 0)
}

function Test-Venv {
    if (-not (Test-Path $VenvPy)) { return $false }
    & $VenvPy -c "import numpy, asammdf, cv2, pytest" 2>$null
    return ($LASTEXITCODE -eq 0)
}

Step 'Python environment (.venv)'
$venvReady = $false
if (Test-Path $VenvPy) {
    if ((Install-Requirements) -and (Test-Venv)) {
        $venvReady = $true
    } else {
        Warn '.venv is broken, recreating it'
        Remove-Item -Recurse -Force .venv
    }
}
if (-not $venvReady) {
    $ver = Find-Python
    if (-not $ver) {
        Warn "no Python $($PythonVersions -join '/') found, installing Python 3.13"
        if (Have py) { & py install 3.13 }
        $ver = Find-Python
        if (-not $ver) { Install-Winget 'Python.Python.3.13' @('--scope', 'user'); $ver = Find-Python }
        if (-not $ver) { Fail 'could not install Python 3.13' }
    }
    & py "-$ver" -m venv .venv
    if (-not (Install-Requirements) -or -not (Test-Venv)) { Fail 'installing the Python requirements failed (see above)' }
}
Ok "ready ($(& $VenvPy --version))"

if ($PythonOnly) { exit 0 }

# --- FFmpeg (video export) ---------------------------------------------------

Step 'FFmpeg'
if (Have ffmpeg) { Ok 'found' } else {
    Install-Winget 'Gyan.FFmpeg'
    if (Have ffmpeg) { Ok 'installed' } else { Warn 'installed, but only visible in a new terminal' }
}

# --- Visual Studio C++ toolchain + Windows SDK -------------------------------

Step 'Visual Studio C++ toolchain + Windows SDK'
$vsInstallerDir = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer"
$vswhere = Join-Path $vsInstallerDir 'vswhere.exe'

function Get-VsPath($requires = @()) {
    if (-not (Test-Path $vswhere)) { return $null }
    $a = @('-latest', '-products', '*', '-property', 'installationPath')
    if ($requires) { $a += @('-requires') + $requires }
    return (& $vswhere @a | Select-Object -First 1)
}

function Test-WinSdk {
    [bool](Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\Include\*\ucrt\stdio.h" -ErrorAction SilentlyContinue)
}

function Test-VsToolchain {
    (Get-VsPath $VsComponents[0..1]) -and (Test-WinSdk)
}

if (Test-VsToolchain) { Ok "found ($(Get-VsPath))" }
else {
    $vsPath = Get-VsPath
    if ($vsPath) {
        Warn "adding C++ tools + Windows SDK to $vsPath (confirm the admin prompt)"
        $a = @('modify', '--installPath', "`"$vsPath`"", '--passive', '--norestart')
        foreach ($c in $VsComponents) { $a += @('--add', $c) }
        try {
            $p = Start-Process (Join-Path $vsInstallerDir 'setup.exe') -ArgumentList $a -Verb RunAs -Wait -PassThru -ErrorAction Stop
            if ($p.ExitCode -notin 0, 3010) { Warn "Visual Studio Installer exited with $($p.ExitCode)" }
        } catch { Warn "admin prompt was cancelled or failed: $($_.Exception.Message)" }
    } else {
        Warn 'installing Visual Studio Build Tools (confirm the admin prompt)'
        $override = '--passive --wait --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended ' +
                    (($VsComponents | ForEach-Object { "--add $_" }) -join ' ')
        Install-Winget 'Microsoft.VisualStudio.2022.BuildTools' @('--override', $override)
    }
    if (Test-VsToolchain) { Ok 'installed' } else { Warn 'still incomplete; check the Visual Studio Installer (a reboot may be needed)' }
}

# --- Developer Mode (Flutter plugins need symlinks) --------------------------

Step 'Developer Mode'
$devKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
if ((Get-ItemProperty $devKey -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1) { Ok 'enabled' }
else {
    Warn 'enabling Developer Mode (confirm the admin prompt)'
    $regArgs = 'add "HKLM\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock" /v AllowDevelopmentWithoutDevLicense /t REG_DWORD /d 1 /f'
    try { Start-Process reg.exe -ArgumentList $regArgs -Verb RunAs -Wait -WindowStyle Hidden -ErrorAction Stop }
    catch { Warn "admin prompt was cancelled or failed: $($_.Exception.Message)" }
    if ((Get-ItemProperty $devKey -ErrorAction SilentlyContinue).AllowDevelopmentWithoutDevLicense -eq 1) { Ok 'enabled' }
    else {
        Start-Process 'ms-settings:developers'
        Fail 'Developer Mode is off, so Flutter cannot build plugins. Turn it on in the Settings window that just opened, then re-run make deps.'
    }
}

# --- Flutter SDK -------------------------------------------------------------

Step 'Flutter SDK'
$flutter = (Get-Command flutter -ErrorAction SilentlyContinue).Source
if ($flutter) { Ok "found ($flutter)" }
else {
    $flutterBin = Join-Path $FlutterHome 'bin'
    if (-not (Test-Path (Join-Path $flutterBin 'flutter.bat'))) {
        if (-not (Have git)) { Install-Winget 'Git.Git' }
        Warn "cloning Flutter (stable) into $FlutterHome"
        New-Item -ItemType Directory -Force (Split-Path $FlutterHome) | Out-Null
        & git clone -b stable https://github.com/flutter/flutter.git $FlutterHome
        if ($LASTEXITCODE -ne 0) { Fail 'cloning Flutter failed' }
    }
    $userPath = [Environment]::GetEnvironmentVariable('Path', 'User')
    if (-not $userPath) { $userPath = '' }
    if (($userPath -split ';') -notcontains $flutterBin) {
        [Environment]::SetEnvironmentVariable('Path', ($userPath.TrimEnd(';') + ";$flutterBin").TrimStart(';'), 'User')
        Ok "added $flutterBin to your user PATH (takes effect in new terminals)"
    }
    $env:Path = "$flutterBin;$env:Path"
    $flutter = Join-Path $flutterBin 'flutter.bat'
}

Step 'Flutter packages'
Push-Location app
& $flutter pub get
$pubOk = ($LASTEXITCODE -eq 0)
Pop-Location
if (-not $pubOk) { Fail 'flutter pub get failed' }

Step 'flutter doctor'
& $flutter doctor

Write-Host "`nDone. Start the app with: make run" -ForegroundColor Green
