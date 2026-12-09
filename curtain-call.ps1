<#
.SYNOPSIS
    Switches Windows to light mode at sunrise and to dark mode at sunset.

.DESCRIPTION
    Sun times are calculated locally (NOAA formula, no internet needed). Each run sets the
    right theme and reschedules the task for the next transition, so nothing keeps running
    in the background. Without a switch the script does one such run; the scheduled task
    runs it at logon, at unlock, daily at midnight and at each sunrise and sunset.

    If a run of the task fails, its error is kept in %LOCALAPPDATA%\CurtainCall\last-error.txt
    and -Show prints it.

    Dot-sourcing the script (. .\curtain-call.ps1) only loads its functions; the tests use this.

.PARAMETER Lat
    Your latitude in degrees, -90 to 90 (north = positive). Use a decimal point, not a comma.
    When -Lat or -Lon is omitted, both are read from Windows location services.

.PARAMETER Lon
    Your longitude in degrees, -180 to 180 (east = positive). Use a decimal point, not a comma.

.PARAMETER Install
    Copies the script to %LOCALAPPDATA%\CurtainCall, registers the scheduled task on that copy
    with your coordinates, and sets the right theme now. Run it again after changing the script.

.PARAMETER Shortcut
    With -Install: adds a Start menu shortcut "Curtain Call Switch Light-Dark" that runs -Toggle.
    -Install without -Shortcut removes the shortcut again.

.PARAMETER Uninstall
    Removes the scheduled task, the copy in %LOCALAPPDATA%\CurtainCall and the shortcut.

.PARAMETER Show
    Prints today's sunrise and sunset, the theme that applies now and the next switch,
    without changing anything.

.PARAMETER Toggle
    Flips light/dark by hand. The choice holds until the next sunrise or sunset.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Install

    Installs with the location from Windows location services.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Lat 50.85 -Lon 4.35 -Install -Shortcut

    Installs with your own coordinates and adds the Start menu shortcut that toggles light/dark.

.EXAMPLE
    powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Show

    Shows today's times and the next switch.

.NOTES
    Version : 1.0.0
    Requires Windows 11 and Windows PowerShell 5.1. No admin rights needed.

.LINK
    https://github.com/kevin-smets/curtain-call
#>
[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(ParameterSetName = 'Run')]
    [Parameter(ParameterSetName = 'Install')]
    [Parameter(ParameterSetName = 'Show')]
    [Parameter(ParameterSetName = 'Toggle')]
    [ValidateRange(-90.0, 90.0)]   # also catches "50,85", which -File turns into 5085
    [double]$Lat,

    [Parameter(ParameterSetName = 'Run')]
    [Parameter(ParameterSetName = 'Install')]
    [Parameter(ParameterSetName = 'Show')]
    [Parameter(ParameterSetName = 'Toggle')]
    [ValidateRange(-180.0, 180.0)]
    [double]$Lon,

    [Parameter(ParameterSetName = 'Install', Mandatory)]
    [switch]$Install,

    [Parameter(ParameterSetName = 'Install')]
    [switch]$Shortcut,

    [Parameter(ParameterSetName = 'Uninstall', Mandatory)]
    [switch]$Uninstall,

    [Parameter(ParameterSetName = 'Show', Mandatory)]
    [switch]$Show,

    [Parameter(ParameterSetName = 'Toggle', Mandatory)]
    [switch]$Toggle
)

$TaskName = 'CurtainCall'
$InstallDir = Join-Path $env:LOCALAPPDATA 'CurtainCall'   # copy lives here so the task survives the repo drive unmounting
$InstalledScript = Join-Path $InstallDir 'curtain-call.ps1'
$OverrideFile = Join-Path $InstallDir 'override.json'     # manual choice made with -Toggle
$ToggleShortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Curtain Call Switch Light-Dark.lnk'
$RegPath = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'
# Full paths, so the task and the shortcut never depend on the search path
$Conhost = Join-Path ([Environment]::SystemDirectory) 'conhost.exe'
$WindowsPowerShell = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'

# Sunrise and sunset in UTC for the given calendar date. On a day without them, Polar is
# 'Day' (the sun stays up) or 'Night' (it stays down) and both times are $null.
function Get-SunTime([datetime]$Date, [double]$Lat, [double]$Lon) {
    $rad = [math]::PI / 180
    $g = 2 * [math]::PI / 365 * ($Date.DayOfYear - 1)
    $eqTime = 229.18 * (0.000075 + 0.001868 * [math]::Cos($g) - 0.032077 * [math]::Sin($g) `
              - 0.014615 * [math]::Cos(2 * $g) - 0.040849 * [math]::Sin(2 * $g))
    $decl = 0.006918 - 0.399912 * [math]::Cos($g) + 0.070257 * [math]::Sin($g) `
            - 0.006758 * [math]::Cos(2 * $g) + 0.000907 * [math]::Sin(2 * $g) `
            - 0.002697 * [math]::Cos(3 * $g) + 0.00148 * [math]::Sin(3 * $g)
    # 90.833 degrees: the sun's upper edge on the horizon, corrected for atmospheric refraction
    $cosHa = [math]::Cos(90.833 * $rad) / ([math]::Cos($Lat * $rad) * [math]::Cos($decl)) `
             - [math]::Tan($Lat * $rad) * [math]::Tan($decl)
    if ($cosHa -lt -1) { return [pscustomobject]@{ Sunrise = $null; Sunset = $null; Polar = 'Day' } }
    if ($cosHa -gt 1)  { return [pscustomobject]@{ Sunrise = $null; Sunset = $null; Polar = 'Night' } }
    $ha = [math]::Acos($cosHa) / $rad

    $utcMidnight = [datetime]::SpecifyKind($Date.Date, 'Utc')
    [pscustomobject]@{
        Sunrise = $utcMidnight.AddMinutes(720 - 4 * ($Lon + $ha) - $eqTime)
        Sunset  = $utcMidnight.AddMinutes(720 - 4 * ($Lon - $ha) - $eqTime)
        Polar   = $null
    }
}

# Which theme applies at $Now, and when the next transition run should happen (local time).
# Looks at yesterday, today and tomorrow: a sunset can fall after local midnight (far north,
# or far west in a time zone), and a polar day or night has no transition at all.
function Get-ThemeState([datetime]$Now, [double]$Lat, [double]$Lon) {
    $nowUtc = $Now.ToUniversalTime()
    $events = foreach ($offset in -1, 0, 1) {
        $day = $Now.Date.AddDays($offset)
        $sun = Get-SunTime $day $Lat $Lon
        if ($offset -eq 0) { $today = $sun }
        if ($sun.Polar) {
            # no transition that day: its state holds from its local midnight on
            [pscustomobject]@{ At = $day.ToUniversalTime(); Light = $sun.Polar -eq 'Day' }
        } else {
            [pscustomobject]@{ At = $sun.Sunrise; Light = $true }
            [pscustomobject]@{ At = $sun.Sunset;  Light = $false }
        }
    }
    $events = @($events | Sort-Object At)
    $past   = @($events | Where-Object { $_.At -le $nowUtc })
    $future = @($events | Where-Object { $_.At -gt $nowUtc })   # never empty: tomorrow is always ahead
    $light  = if ($past) { $past[-1].Light } else { -not $events[0].Light }
    # Next run at the next change of theme; during a polar day or night, at the next local midnight
    $change = @($future | Where-Object { $_.Light -ne $light })
    $next   = if ($change) { $change[0].At } else { $future[0].At }

    [pscustomobject]@{
        Light   = $light
        Polar   = $today.Polar
        Sunrise = $(if ($today.Sunrise) { $today.Sunrise.ToLocalTime() })
        Sunset  = $(if ($today.Sunset)  { $today.Sunset.ToLocalTime() })
        NextRun = $next.AddMinutes(1).ToLocalTime()   # small margin so the run lands after the transition
    }
}

# Returns $true when the registry was changed, $false when the theme was already right.
function Set-Theme([bool]$Light) {
    $v = [int]$Light
    $cur = Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue
    if ($cur.AppsUseLightTheme -eq $v -and $cur.SystemUsesLightTheme -eq $v) { return $false }
    Set-ItemProperty -Path $RegPath -Name AppsUseLightTheme    -Value $v -Type DWord
    Set-ItemProperty -Path $RegPath -Name SystemUsesLightTheme -Value $v -Type DWord
    Send-ColorSetChange
    $true
}

# Tell running apps the color setting changed
function Send-ColorSetChange {
    if (-not ('Win32.Msg' -as [type])) {
        Add-Type -Namespace Win32 -Name Msg -MemberDefinition @'
[DllImport("user32.dll", CharSet = CharSet.Unicode)]
public static extern System.IntPtr SendMessageTimeout(System.IntPtr hWnd, uint Msg, System.UIntPtr wParam,
    string lParam, uint fuFlags, uint uTimeout, out System.UIntPtr lpdwResult);
'@
    }
    $HWND_BROADCAST   = [IntPtr]0xffff   # every top-level window
    $WM_SETTINGCHANGE = 0x1A
    $SMTO_ABORTIFHUNG = 2                # don't wait for windows that don't respond
    $r = [UIntPtr]::Zero
    [void][Win32.Msg]::SendMessageTimeout($HWND_BROADCAST, $WM_SETTINGCHANGE, [UIntPtr]::Zero, 'ImmersiveColorSet',
                                          $SMTO_ABORTIFHUNG, 5000, [ref]$r)
}

# The theme chosen with -Toggle ($true = light), or $null when there is none or it has expired.
function Get-Override([datetime]$Now, [string]$Path = $OverrideFile) {
    if (-not (Test-Path $Path)) { return $null }
    try { $o = Get-Content -Path $Path -Raw | ConvertFrom-Json } catch { return $null }
    if ($Now.ToUniversalTime().Ticks -ge [long]$o.UntilUtcTicks) { return $null }
    [bool]$o.Light
}

# Flip the current theme. A choice that differs from the sun is remembered until the next transition.
# Returns the new theme ($true = light).
function Switch-Theme($State, [string]$Path = $OverrideFile) {
    $light = (Get-ItemProperty -Path $RegPath -ErrorAction SilentlyContinue).AppsUseLightTheme -eq 0
    if ($light -eq $State.Light) {
        Remove-Item -Path $Path -Force -ErrorAction SilentlyContinue
    } else {
        New-Item -ItemType Directory -Path (Split-Path $Path) -Force | Out-Null
        $until = $State.NextRun.ToUniversalTime().AddMinutes(-1)   # NextRun carries a 1 minute margin
        @{ Light = $light; UntilUtcTicks = $until.Ticks } | ConvertTo-Json | Set-Content -Path $Path
    }
    [void](Set-Theme $light)
    $light
}

function Get-ToggleArgument([double]$Lat, [double]$Lon, [string]$ScriptPath = $InstalledScript) {
    '{0} -Toggle' -f (Get-TaskAction $Lat $Lon $ScriptPath).Arguments
}

# Start menu shortcut that runs -Toggle.
function Install-Shortcut([double]$Lat, [double]$Lon, [string]$Path = $ToggleShortcut,
                          [string]$ScriptPath = $InstalledScript) {
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
    $lnk.TargetPath = $Conhost
    $lnk.Arguments = Get-ToggleArgument $Lat $Lon $ScriptPath
    $lnk.IconLocation = (Join-Path ([Environment]::SystemDirectory) 'themecpl.dll') + ',0'
    $lnk.Description = 'Switch Windows between light and dark until the next sunrise or sunset'
    $lnk.Save()
}

function Remove-Shortcut([string]$Path = $ToggleShortcut) {
    Remove-Item -Path $Path -Force -ErrorAction SilentlyContinue
}

function Get-WindowsLocation([int]$TimeoutSeconds = 15) {
    Add-Type -AssemblyName System.Device
    $w = New-Object System.Device.Location.GeoCoordinateWatcher
    try {
        if (-not $w.TryStart($true, [TimeSpan]::FromSeconds($TimeoutSeconds))) { return $null }
        $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
        while ($w.Position.Location.IsUnknown -and (Get-Date) -lt $deadline) { Start-Sleep -Milliseconds 250 }
        if ($w.Position.Location.IsUnknown) { return $null }
        $w.Position.Location
    } finally {
        $w.Stop(); $w.Dispose()
    }
}

# The coordinates are stored in the task and the shortcut, rounded to 2 decimals (about 1 km):
# precise enough for sun times (0.01 degree of longitude is 2.4 seconds), no more precise than needed.
function Get-TaskAction([double]$Lat, [double]$Lon, [string]$ScriptPath = $InstalledScript) {
    $inv = [Globalization.CultureInfo]::InvariantCulture   # always "50.84", never "50,84"
    $round = { param($v) [math]::Round($v, 2, [MidpointRounding]::AwayFromZero).ToString($inv) }
    $cmd = '--headless "{0}" -NoProfile -ExecutionPolicy Bypass -File "{1}" -Lat {2} -Lon {3}' -f `
           $WindowsPowerShell, $ScriptPath, (& $round $Lat), (& $round $Lon)
    New-ScheduledTaskAction -Execute $Conhost -Argument $cmd
}

# COMPUTER\user or DOMAIN\user: a bare user name can match the wrong account on a domain PC.
function Get-CurrentUser {
    [Security.Principal.WindowsIdentity]::GetCurrent().Name
}

function Get-TaskTrigger([datetime]$NextRun) {
    $user = Get-CurrentUser
    $TASK_SESSION_UNLOCK = 8
    # Unlock trigger: catches up after sleep/Modern Standby, where missed time triggers aren't reliably rerun
    $unlock = New-CimInstance -ClientOnly -CimClass (Get-CimClass -Namespace 'ROOT\Microsoft\Windows\TaskScheduler' `
              -ClassName MSFT_TaskSessionStateChangeTrigger) `
              -Property @{ StateChange = $TASK_SESSION_UNLOCK; UserId = $user; Enabled = $true }
    @(
        New-ScheduledTaskTrigger -AtLogOn -User $user
        $unlock
        New-ScheduledTaskTrigger -Daily -At '00:00'           # safety net: restarts the chain daily
        New-ScheduledTaskTrigger -Once -At $NextRun
    )
}

# The coordinates stored in the installed task, so -Show and -Toggle don't have to ask Windows again.
# Returns $null when the task isn't installed or carries no coordinates.
function Get-InstalledLocation([string]$Name = $TaskName) {
    $task = Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue
    if (-not $task) { return $null }
    $m = [regex]::Match(@($task.Actions)[0].Arguments, '-Lat (-?[\d.]+) -Lon (-?[\d.]+)')
    if (-not $m.Success) { return $null }
    $inv = [Globalization.CultureInfo]::InvariantCulture
    [pscustomobject]@{
        Latitude  = [double]::Parse($m.Groups[1].Value, $inv)
        Longitude = [double]::Parse($m.Groups[2].Value, $inv)
    }
}

function Test-TaskInstalled([string]$Name = $TaskName) {
    [bool](Get-ScheduledTask -TaskName $Name -ErrorAction SilentlyContinue)
}

# Copy the script to $Dir and register the task on that copy; optionally add the toggle shortcut.
# Throws on failure. When no task ends up registered, the copy and the shortcut are removed again,
# so a failed first install leaves nothing behind and a failed reinstall keeps the old task working.
function Install-CurtainCall([double]$Lat, [double]$Lon, [datetime]$NextRun, [switch]$Shortcut,
                             [string]$Dir = $InstallDir, [string]$LinkPath = $ToggleShortcut, [string]$Name = $TaskName) {
    $copy = Join-Path $Dir 'curtain-call.ps1'
    try {
        New-Item -ItemType Directory -Path $Dir -Force -ErrorAction Stop | Out-Null
        if ($PSCommandPath -ne $copy) { Copy-Item -Path $PSCommandPath -Destination $copy -Force -ErrorAction Stop }
        $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries `
                    -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        $principal = New-ScheduledTaskPrincipal -UserId (Get-CurrentUser) -LogonType Interactive -RunLevel Limited
        Register-ScheduledTask -TaskName $Name -Action (Get-TaskAction $Lat $Lon $copy) -Trigger (Get-TaskTrigger $NextRun) `
            -Settings $settings -Principal $principal -Force -ErrorAction Stop | Out-Null
        Remove-Shortcut $LinkPath
        if ($Shortcut) { Install-Shortcut $Lat $Lon $LinkPath $copy }
    } catch {
        if (-not (Test-TaskInstalled $Name)) {
            Remove-Shortcut $LinkPath
            Remove-Item -Path $Dir -Recurse -Force -ErrorAction SilentlyContinue
        }
        throw
    }
}

# Removes whatever is there and returns a description of each thing removed. Throws on failure.
function Uninstall-CurtainCall([string]$Dir = $InstallDir, [string]$LinkPath = $ToggleShortcut, [string]$Name = $TaskName) {
    if (Test-Path $LinkPath) { Remove-Item -Path $LinkPath -Force -ErrorAction Stop; "shortcut $LinkPath" }
    if (Test-TaskInstalled $Name) { Unregister-ScheduledTask -TaskName $Name -Confirm:$false -ErrorAction Stop; "task '$Name'" }
    if (Test-Path $Dir) { Remove-Item -Path $Dir -Recurse -Force -ErrorAction Stop; "folder $Dir" }
}

# Point the task's one-off trigger at the next transition (the other triggers are rebuilt unchanged).
# Skipped when the task isn't installed, e.g. when the script is run by hand from the repo.
function Update-TaskTrigger([datetime]$NextRun, [string]$Name = $TaskName) {
    if (-not (Test-TaskInstalled $Name)) { return }
    Set-ScheduledTask -TaskName $Name -Trigger (Get-TaskTrigger $NextRun) -ErrorAction Stop | Out-Null
}

# The task runs headless, so the error of a failed run is kept in a file that -Show prints.
# Only written when the script is installed; a successful run removes it.
function Save-LastError([string]$Message, [string]$Dir = $InstallDir) {
    if (-not (Test-Path $Dir)) { return }
    '{0:yyyy-MM-dd HH:mm}  {1}' -f (Get-Date), $Message |
        Set-Content -Path (Join-Path $Dir 'last-error.txt') -ErrorAction SilentlyContinue
}

function Get-LastError([string]$Dir = $InstallDir) {
    $text = Get-Content -Path (Join-Path $Dir 'last-error.txt') -Raw -ErrorAction SilentlyContinue
    if ($text) { $text.Trim() }
}

function Clear-LastError([string]$Dir = $InstallDir) {
    Remove-Item -Path (Join-Path $Dir 'last-error.txt') -Force -ErrorAction SilentlyContinue
}

if ($MyInvocation.InvocationName -eq '.') { return }   # dot-sourced: functions only

$ErrorActionPreference = 'Stop'   # a failed step stops the run instead of reporting success
try {
    if ($Uninstall) {
        $removed = @(Uninstall-CurtainCall)
        if ($removed) { $removed | ForEach-Object { Write-Host "Removed $_" } } else { Write-Host 'Nothing to remove.' }
        return
    }

    if (-not ($PSBoundParameters.ContainsKey('Lat') -and $PSBoundParameters.ContainsKey('Lon'))) {
        # -Install always asks Windows, so a reinstall picks up a new location; the rest reuse the task's
        $loc = if (-not $Install) { Get-InstalledLocation }
        if ($loc) {
            $Lat = $loc.Latitude
            $Lon = $loc.Longitude
        } else {
            $loc = Get-WindowsLocation
            if (-not $loc) {
                throw ("Could not get your location from Windows. Enable it in Settings > Privacy & security > " +
                       "Location (including 'Let desktop apps access your location'), or pass -Lat and -Lon.")
            }
            $Lat = [math]::Round($loc.Latitude, 2)
            $Lon = [math]::Round($loc.Longitude, 2)
            Write-Host "Location from Windows: $Lat, $Lon"
        }
    }

    $now   = Get-Date
    $state = Get-ThemeState $now $Lat $Lon

    if ($Toggle) {
        $light = Switch-Theme $state
        Write-Host ("Theme now {0}." -f $(if ($light) { 'light' } else { 'dark' }))
        return
    }

    $override = Get-Override $now
    $light = if ($null -ne $override) { $override } else { $state.Light }
    $mode  = if ($light) { 'light' } else { 'dark' }

    if ($Show) {
        if ($state.Polar) {
            "Sun     : stays {0} all day" -f $(if ($state.Polar -eq 'Day') { 'up' } else { 'down' })
        } else {
            "Sunrise : {0:HH:mm}" -f $state.Sunrise
            "Sunset  : {0:HH:mm}" -f $state.Sunset
        }
        "Now     : $mode$(if ($null -ne $override) { ' (toggled by hand)' })"
        "Next    : {0:ddd HH:mm}" -f $state.NextRun
        $lastError = Get-LastError
        if ($lastError) { "Error   : $lastError" }
        return
    }

    [void](Set-Theme $light)

    if ($Install) {
        Install-CurtainCall $Lat $Lon $state.NextRun -Shortcut:$Shortcut
        if ($Shortcut) { Write-Host "Start > 'Curtain Call Switch Light-Dark' now toggles light/dark." }
        Write-Host ("Installed. Theme now {0}, next switch {1:ddd HH:mm}." -f $mode, $state.NextRun)
    } else {
        Update-TaskTrigger $state.NextRun
    }
    Clear-LastError
} catch {
    Save-LastError $_.Exception.Message
    Write-Error -ErrorRecord $_ -ErrorAction Continue
    exit 1
}
