# dataden: Windows-side setup. Run from Ubuntu with:  dataden windows
# Installs (per user, no admin needed): VS Code if missing, the VS Code WSL extension,
# JetBrainsMono Nerd Font (icons in prompt and `ls`) selected in Windows Terminal and the VS Code terminal,
# Ubuntu as the Windows Terminal default (so Explorer's "Open in Terminal" opens Ubuntu there),
# and a default %USERPROFILE%\.wslconfig if you have none.
# Safe to re-run.
param(
    [string]$Distro,
    [switch]$SkipVSCode,
    [switch]$SkipFont,
    [switch]$SkipWslConfig
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'   # makes Invoke-WebRequest much faster

function Step($msg) { Write-Host "`n==> $msg" -ForegroundColor Cyan }
function Ok($msg)   { Write-Host "    + $msg" -ForegroundColor Green }
function Warn($msg) { Write-Host "    ! $msg" -ForegroundColor Yellow }

$FontFamily = 'JetBrainsMono Nerd Font'
. (Join-Path $PSScriptRoot 'settings-helpers.ps1')

# --- VS Code + WSL extension -------------------------------------------------------
if (-not $SkipVSCode) {
    Step 'VS Code'
    $code = Join-Path $env:LOCALAPPDATA 'Programs\Microsoft VS Code\bin\code.cmd'
    if (-not (Test-Path $code)) {
        $found = Get-Command code.cmd -ErrorAction SilentlyContinue
        if ($found) { $code = $found.Source }
    }
    if (-not (Test-Path $code)) {
        if (Get-Command winget -ErrorAction SilentlyContinue) {
            Write-Host '    Installing VS Code with winget...'
            winget install --id Microsoft.VisualStudioCode --exact --scope user --silent `
                --accept-source-agreements --accept-package-agreements | Out-Null
        } else {
            Warn 'winget not available: install VS Code from https://code.visualstudio.com and re-run.'
        }
    }
    if (Test-Path $code) {
        & $code --install-extension ms-vscode-remote.remote-wsl --force | Out-Null
        Ok 'VS Code + WSL extension'
    }
}

# --- Windows Terminal ---------------------------------------------------------
if (-not (Get-WindowsTerminalSettingsPaths) -and -not (Get-Command wt.exe -ErrorAction SilentlyContinue)) {
    Step 'Windows Terminal'
    if (Get-Command winget -ErrorAction SilentlyContinue) {
        winget install --id Microsoft.WindowsTerminal --exact --silent `
            --accept-source-agreements --accept-package-agreements | Out-Null
        Ok 'installed (open it once, then run: dataden windows)'
    } else {
        Warn 'winget not available: install Windows Terminal from the Microsoft Store.'
    }
}

# --- Nerd Font ------------------------------------------------------------------
if (-not $SkipFont) {
    Step $FontFamily
    $fontDir = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    $already = @(Get-ChildItem $fontDir -Filter 'JetBrainsMonoNerdFont-*.ttf' -ErrorAction SilentlyContinue)
    if ($already.Count -gt 0) {
        Ok 'already installed'
    } else {
        $zip = Join-Path $env:TEMP 'JetBrainsMono-NerdFont.zip'
        $dir = Join-Path $env:TEMP 'JetBrainsMono-NerdFont'
        Invoke-WebRequest -Uri 'https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip' -OutFile $zip
        Expand-Archive -Path $zip -DestinationPath $dir -Force
        $files = @(Get-ChildItem $dir -Filter 'JetBrainsMonoNerdFont-*.ttf')
        if ($files.Count -eq 0) { throw 'No JetBrainsMonoNerdFont-*.ttf files in the download.' }
        New-Item -ItemType Directory -Force -Path $fontDir | Out-Null
        $reg = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
        foreach ($f in $files) {
            $target = Join-Path $fontDir $f.Name
            Copy-Item $f.FullName $target -Force
            New-ItemProperty -Path $reg -Name "$($f.BaseName) (TrueType)" -Value $target -PropertyType String -Force | Out-Null
        }
        Remove-Item $zip, $dir -Recurse -Force -ErrorAction SilentlyContinue
        Ok "installed $($files.Count) font files (for your user)"
    }
}

# --- .wslconfig -------------------------------------------------------------------
if (-not $SkipWslConfig) {
    Step '.wslconfig'
    $wslconfig = Join-Path $env:USERPROFILE '.wslconfig'
    if (Test-Path $wslconfig) {
        Ok "kept your existing $wslconfig"
    } else {
        Copy-Item (Join-Path $PSScriptRoot 'wslconfig.example') $wslconfig
        Ok "created $wslconfig (applies after: wsl --shutdown)"
    }
}

# --- Use the font in Windows Terminal and VS Code ----------------------------------------
if (-not $SkipFont) {
    Step "Terminal font: $FontFamily"
    $manual = @()
    $wtFiles = @(Get-WindowsTerminalSettingsPaths)
    if ($wtFiles.Count -eq 0) {
        Warn 'Windows Terminal settings not found (open Windows Terminal once, then re-run dataden windows)'
    }
    foreach ($f in $wtFiles) {
        switch (Set-WindowsTerminalFont $f $FontFamily) {
            'set'  { Ok 'Windows Terminal: font set for all profiles (backup saved next to settings.json)' }
            'kept' { Ok 'Windows Terminal: kept the font you already chose' }
            default { $manual += "Windows Terminal: Settings > Defaults > Appearance > Font face > $FontFamily" }
        }
    }
    $vscodeSettings = Join-Path $env:APPDATA 'Code\User\settings.json'
    switch (Set-VSCodeTerminalFont $vscodeSettings $FontFamily) {
        'set'  { Ok 'VS Code: terminal font set' }
        'kept' { Ok 'VS Code: kept the terminal font you already chose' }
        default { $manual += "VS Code: Ctrl+, > search 'terminal font' > Terminal > Integrated: Font Family > $FontFamily" }
    }
    if ($manual.Count -gt 0) {
        Step 'One manual step (your settings file has comments the script will not touch)'
        $manual | ForEach-Object { Write-Host "    - $_" }
    }
    Write-Host "`n    Close and reopen Windows Terminal and VS Code to see the icons."
}

# --- Usage tracking off: VS Code (and its Red Hat extensions), PowerShell 7 -----------------
Step 'Usage tracking off'
$vsTracking = @{ 'telemetry.telemetryLevel' = 'off'; 'redhat.telemetry.enabled' = $false }
switch (Set-VSCodeSettingsIfMissing (Join-Path $env:APPDATA 'Code\User\settings.json') $vsTracking) {
    'set'    { Ok 'VS Code: telemetry off' }
    'kept'   { Ok 'VS Code: kept your telemetry settings' }
    default  { Warn "VS Code: set it by hand: Ctrl+, > search 'telemetry' > Telemetry Level > off" }
}
[Environment]::SetEnvironmentVariable('POWERSHELL_TELEMETRY_OPTOUT', '1', 'User')
Ok 'PowerShell 7: telemetry off'

# --- Ubuntu as the Windows Terminal default -----------------------------------------------
if ($Distro) {
    Step "Windows Terminal: $Distro as the default"
    foreach ($f in @(Get-WindowsTerminalSettingsPaths)) {
        switch (Set-WindowsTerminalDefaultProfile $f $Distro) {
            'set'      { Ok "new tabs, and right-click a folder > Open in Terminal, now open $Distro" }
            'kept'     { Ok 'kept your default profile' }
            'notfound' { Warn "no $Distro profile yet: open Windows Terminal once, then run: dataden windows" }
            default    { Warn "set it by hand: Settings > Startup > Default profile > $Distro" }
        }
    }
}
