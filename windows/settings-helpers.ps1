# Helpers to set the terminal font in Windows Terminal and VS Code settings.
# Rules: never override a font the user already chose, keep a backup before writing,
# and give up (return 'manual') if the file can't be parsed safely.
# Works in Windows PowerShell 5.1 (what `dataden windows` runs) and PowerShell 7.

function Read-JsonLoose([string]$Path) {
    $raw = [IO.File]::ReadAllText($Path)
    $clean = [regex]::Replace($raw, '(?m)^\s*//.*$', '')        # whole-line // comments
    $clean = [regex]::Replace($clean, ',(\s*[}\]])', '$1')     # trailing commas
    return ($clean | ConvertFrom-Json)
}

function Write-JsonWithBackup([string]$Path, $Object) {
    if (Test-Path $Path) {
        Copy-Item $Path ("$Path.dataden-backup-" + (Get-Date -Format 'yyyyMMddHHmmss')) -Force
    }
    $json = $Object | ConvertTo-Json -Depth 64
    [IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding $false))
}

function Get-Prop($Object, [string]$Name) {
    $p = $Object.PSObject.Properties[$Name]
    if ($p) { return ,$p.Value } else { return $null }   # "," stops PowerShell unwrapping 1-item arrays
}

# Returns 'set', 'kept' (user already has a font) or 'manual' (couldn't edit safely).
function Set-WindowsTerminalFont([string]$Path, [string]$Face) {
    try { $s = Read-JsonLoose $Path } catch { return 'manual' }
    $profiles = Get-Prop $s 'profiles'
    if ($null -eq $profiles -or $profiles -is [array]) { return 'manual' }   # old settings format
    $defaults = Get-Prop $profiles 'defaults'
    if ($null -eq $defaults) {
        $defaults = [pscustomobject]@{}
        $profiles | Add-Member -NotePropertyName defaults -NotePropertyValue $defaults
    }
    $font = Get-Prop $defaults 'font'
    if ($font -and (Get-Prop $font 'face')) { return 'kept' }
    if ((Get-Prop $defaults 'fontFace')) { return 'kept' }                    # legacy key
    if ($null -eq $font) {
        $font = [pscustomobject]@{}
        $defaults | Add-Member -NotePropertyName font -NotePropertyValue $font
    }
    $font | Add-Member -NotePropertyName face -NotePropertyValue $Face -Force
    Write-JsonWithBackup $Path $s
    return 'set'
}

# Sets VS Code user settings that the user hasn't set yet. $Settings: hashtable of key -> value.
# Returns 'set' (something written), 'kept' (all already set) or 'manual'.
function Set-VSCodeSettingsIfMissing([string]$Path, [hashtable]$Settings) {
    if (-not (Test-Path $Path)) {
        New-Item -ItemType Directory -Force -Path (Split-Path $Path) | Out-Null
        Write-JsonWithBackup $Path ([pscustomobject]$Settings)
        return 'set'
    }
    try { $s = Read-JsonLoose $Path } catch { return 'manual' }
    if ($null -eq $s) { $s = [pscustomobject]@{} }                          # empty file
    $changed = $false
    foreach ($key in $Settings.Keys) {
        if ($null -ne $s.PSObject.Properties[$key]) { continue }           # the user's own value wins
        $s | Add-Member -NotePropertyName $key -NotePropertyValue $Settings[$key] -Force
        $changed = $true
    }
    if (-not $changed) { return 'kept' }
    Write-JsonWithBackup $Path $s
    return 'set'
}

function Set-VSCodeTerminalFont([string]$Path, [string]$Face) {
    return Set-VSCodeSettingsIfMissing $Path @{ 'terminal.integrated.fontFamily' = $Face }
}

# All Windows Terminal settings files present (Store, Preview, unpackaged installs).
function Get-WindowsTerminalSettingsPaths {
    @(
        "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState\settings.json",
        "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminalPreview_8wekyb3d8bbwe\LocalState\settings.json",
        "$env:LOCALAPPDATA\Microsoft\Windows Terminal\settings.json"
    ) | Where-Object { Test-Path $_ }
}

# Built-in Windows shells: only these (or no choice at all) are replaced by Ubuntu as the default.
$WindowsShellGuids = @(
    '{61c54bbd-c2c6-5271-96e7-009a87ff44bf}',   # Windows PowerShell
    '{0caa0dad-35be-5f56-a8ff-afceeeaa6101}',   # Command Prompt
    '{574e775e-4f2a-5b96-ac1e-a2962a402336}'    # PowerShell 7
)

# Makes the profile of WSL distribution $Distro the Windows Terminal default, so new tabs and
# Explorer's "Open in Terminal" open Ubuntu. Returns 'set', 'kept' (already the default, or the
# user picked another non-Windows profile), 'notfound' (no profile for $Distro yet) or 'manual'.
function Set-WindowsTerminalDefaultProfile([string]$Path, [string]$Distro) {
    try { $s = Read-JsonLoose $Path } catch { return 'manual' }
    $profiles = Get-Prop $s 'profiles'
    if ($null -eq $profiles -or $profiles -is [array]) { return 'manual' }
    $want = ($Distro -replace '[^A-Za-z0-9]', '').ToLower()             # "Ubuntu-24.04" -> "ubuntu2404"
    $list = Get-Prop $profiles 'list'                                   # piping enumerates the profiles
    if ($null -eq $list) { return 'notfound' }
    $match = $list | Where-Object {
        $name = ((Get-Prop $_ 'name') -replace '[^A-Za-z0-9]', '').ToLower()   # "Ubuntu 24.04 LTS" -> "ubuntu2404lts"
        $name.StartsWith($want) -and -not (Get-Prop $_ 'hidden')
    } | Select-Object -First 1
    if (-not $match) { return 'notfound' }
    $guid = Get-Prop $match 'guid'
    if (-not $guid) { return 'manual' }
    $current = Get-Prop $s 'defaultProfile'
    if ($current -eq $guid) { return 'kept' }
    if ($current -and $WindowsShellGuids -notcontains $current) { return 'kept' }
    $s | Add-Member -NotePropertyName defaultProfile -NotePropertyValue $guid -Force
    Write-JsonWithBackup $Path $s
    return 'set'
}
