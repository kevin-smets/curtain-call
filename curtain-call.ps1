<#
  curtain-call.ps1 - switch Windows to light mode at sunrise and dark mode at sunset.

  Sun times are calculated locally (NOAA formula, no internet needed).
  Each run sets the correct theme and reschedules the task for the next transition,
  so nothing keeps running in the background.

  -Install    copy the script to %LOCALAPPDATA%\CurtainCall and register the scheduled task (at logon + at unlock + daily at midnight + at next sunrise/sunset)
  -Uninstall  remove the scheduled task
  -Show       only print today's times and the mode that would be set
  -Toggle     flip light/dark by hand; the choice holds until the next sunrise or sunset
  -Shortcut   with -Install: add a Start menu shortcut that runs -Toggle, with hotkey Ctrl+Alt+D.
              Explorer handles the hotkey, so nothing extra keeps running.
              -Install without -Shortcut removes the shortcut again.

  -Lat/-Lon   your coordinates (east = positive). When omitted, they are read from
              Windows location services; -Install stores them in the task.

  Dot-sourcing the script (. .\curtain-call.ps1) only loads the functions; the tests use this.
#>
[CmdletBinding(DefaultParameterSetName = 'Run')]
param(
    [Parameter(ParameterSetName = 'Run')]
    [Parameter(ParameterSetName = 'Install')]
    [Parameter(ParameterSetName = 'Show')]
    [Parameter(ParameterSetName = 'Toggle')]
    [ValidateRange(-90.0, 90.0)]   # also catches "50,85", which -File turns into 5085
    [Nullable[double]]$Lat,

    [Parameter(ParameterSetName = 'Run')]
    [Parameter(ParameterSetName = 'Install')]
    [Parameter(ParameterSetName = 'Show')]
    [Parameter(ParameterSetName = 'Toggle')]
    [ValidateRange(-180.0, 180.0)]
    [Nullable[double]]$Lon,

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
$ToggleShortcut = Join-Path ([Environment]::GetFolderPath('Programs')) 'Curtain Call - switch light-dark.lnk'
$RegPath ='HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'

# Sunrise and sunset in UTC for the given calendar date. On a day without them, Polar is
# 'Day' (the sun stays up) or 'Night' (it stays down) and both times are $null.
function Get-SunTimes([datetime]$Date, [double]$Lat, [double]$Lon) {
    $rad = [math]::PI / 180
    $g = 2 * [math]::PI / 365 * ($Date.DayOfYear - 1)
    $eqTime = 229.18 * (0.000075 + 0.001868 * [math]::Cos($g) - 0.032077 * [math]::Sin($g) `
              - 0.014615 * [math]::Cos(2 * $g) - 0.040849 * [math]::Sin(2 * $g))
    $decl = 0.006918 - 0.399912 * [math]::Cos($g) + 0.070257 * [math]::Sin($g) `
            - 0.006758 * [math]::Cos(2 * $g) + 0.000907 * [math]::Sin(2 * $g) `
            - 0.002697 * [math]::Cos(3 * $g) + 0.00148 * [math]::Sin(3 * $g)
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
        $sun = Get-SunTimes $day $Lat $Lon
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
    $r = [UIntPtr]::Zero
    [void][Win32.Msg]::SendMessageTimeout([IntPtr]0xffff, 0x1A, [UIntPtr]::Zero, 'ImmersiveColorSet', 2, 5000, [ref]$r)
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

function Get-ToggleArguments([double]$Lat, [double]$Lon, [string]$ScriptPath = $InstalledScript) {
    '{0} -Toggle' -f (Get-TaskAction $Lat $Lon $ScriptPath).Arguments
}

# Start menu shortcut that runs -Toggle; Explorer handles its hotkey, so no process keeps running.
function Install-Shortcut([double]$Lat, [double]$Lon, [string]$Path = $ToggleShortcut,
                          [string]$ScriptPath = $InstalledScript) {
    $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($Path)
    $lnk.TargetPath = Join-Path $env:windir 'System32\conhost.exe'
    $lnk.Arguments = Get-ToggleArguments $Lat $Lon $ScriptPath
    $lnk.Hotkey = 'Ctrl+Alt+D'
    $lnk.IconLocation = (Join-Path $env:windir 'System32\themecpl.dll') + ',0'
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

function Get-TaskAction([double]$Lat, [double]$Lon, [string]$ScriptPath = $InstalledScript) {
    $inv = [Globalization.CultureInfo]::InvariantCulture   # always "50.84", never "50,84"
    $cmd = '--headless powershell.exe -NoProfile -ExecutionPolicy Bypass -File "{0}" -Lat {1} -Lon {2}' -f `
           $ScriptPath, $Lat.ToString($inv), $Lon.ToString($inv)
    New-ScheduledTaskAction -Execute 'conhost.exe' -Argument $cmd
}

function Get-TaskTriggers([datetime]$NextRun) {
    # Unlock trigger: catches up after sleep/Modern Standby, where missed time triggers aren't reliably rerun
    $unlock = New-CimInstance -ClientOnly -CimClass (Get-CimClass -Namespace 'ROOT\Microsoft\Windows\TaskScheduler' `
              -ClassName MSFT_TaskSessionStateChangeTrigger) -Property @{ StateChange = 8; UserId = $env:USERNAME; Enabled = $true }
    @(
        New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
        $unlock
        New-ScheduledTaskTrigger -Daily -At '00:00'           # safety net: restarts the chain daily
        New-ScheduledTaskTrigger -Once -At $NextRun
    )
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
        $principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited
        Register-ScheduledTask -TaskName $Name -Action (Get-TaskAction $Lat $Lon $copy) -Trigger (Get-TaskTriggers $NextRun) `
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
    Set-ScheduledTask -TaskName $Name -Trigger (Get-TaskTriggers $NextRun) -ErrorAction Stop | Out-Null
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

    if ($null -eq $Lat -or $null -eq $Lon) {
        $loc = Get-WindowsLocation
        if (-not $loc) {
            throw ("Could not get your location from Windows. Enable it in Settings > Privacy & security > " +
                   "Location (including 'Let desktop apps access your location'), or pass -Lat and -Lon.")
        }
        $Lat = [math]::Round($loc.Latitude, 2)
        $Lon = [math]::Round($loc.Longitude, 2)
        Write-Host "Location from Windows: $Lat, $Lon"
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
        if ($Shortcut) { Write-Host "Ctrl+Alt+D (or Start > 'Curtain Call - switch light-dark') now toggles light/dark." }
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
