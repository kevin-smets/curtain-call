#Requires -Modules @{ ModuleName = 'Pester'; ModuleVersion = '5.0' }

BeforeAll {
    $script:ScriptFile = Join-Path $PSScriptRoot '..\curtain-call.ps1'
    . $script:ScriptFile   # dot-sourced: loads the functions, changes nothing

    # Brussels; reference times from timeanddate.com, in UTC
    $script:BxlLat = 50.85
    $script:BxlLon = 4.35
    $script:WinPS = Join-Path ([Environment]::SystemDirectory) 'WindowsPowerShell\v1.0\powershell.exe'
    function Utc([string]$s) { [datetime]::SpecifyKind([datetime]$s, 'Utc') }
    function MinutesApart([datetime]$a, [datetime]$b) { [math]::Abs(($a.ToUniversalTime() - $b.ToUniversalTime()).TotalMinutes) }
}

Describe 'Get-SunTime' {
    It 'matches Brussels on <Date> within 3 minutes' -ForEach @(
        @{ Date = '2026-06-21'; Sunrise = '2026-06-21 03:29'; Sunset = '2026-06-21 20:00' }
        @{ Date = '2026-12-21'; Sunrise = '2026-12-21 07:44'; Sunset = '2026-12-21 15:39' }
    ) {
        $t = Get-SunTime ([datetime]$Date) $BxlLat $BxlLon
        MinutesApart $t.Sunrise (Utc $Sunrise) | Should -BeLessOrEqual 3
        MinutesApart $t.Sunset  (Utc $Sunset)  | Should -BeLessOrEqual 3
    }

    # Reference times from api.sunrise-sunset.org (local date, converted to UTC). The date passed is
    # the local calendar date, so for places east of Greenwich sunrise can fall on the UTC day before.
    It 'matches <City> (<Where>) on <Date> within 3 minutes' -ForEach @(
        @{ City = 'Sydney';   Where = 'southern hemisphere';           Date = '2026-12-21'; Lat = -33.87; Lon = 151.21
           Sunrise = '2026-12-20 18:40:39'; Sunset = '2026-12-21 09:05:22' }
        @{ City = 'Auckland'; Where = 'southern, near the date line';  Date = '2026-12-21'; Lat = -36.85; Lon = 174.76
           Sunrise = '2026-12-20 16:58:01'; Sunset = '2026-12-21 07:39:32' }
        @{ City = 'New York'; Where = 'west, sunset on next UTC day';  Date = '2026-06-21'; Lat = 40.71;  Lon = -74.01
           Sunrise = '2026-06-21 09:25:02'; Sunset = '2026-06-22 00:30:46' }
        @{ City = 'Honolulu'; Where = 'far west, near the date line';  Date = '2026-06-21'; Lat = 21.31;  Lon = -157.86
           Sunrise = '2026-06-21 15:50:24'; Sunset = '2026-06-22 05:16:19' }
    ) {
        $t = Get-SunTime ([datetime]$Date) $Lat $Lon
        MinutesApart $t.Sunrise (Utc $Sunrise) | Should -BeLessOrEqual 3
        MinutesApart $t.Sunset  (Utc $Sunset)  | Should -BeLessOrEqual 3
    }

    It 'reports polar <Polar> on <Date> instead of times (Svalbard)' -ForEach @(
        @{ Date = '2026-06-21'; Polar = 'Day' }
        @{ Date = '2026-12-21'; Polar = 'Night' }
    ) {
        $t = Get-SunTime ([datetime]$Date) 78.22 15.65
        $t.Polar | Should -Be $Polar
        $t.Sunrise | Should -BeNullOrEmpty
        $t.Sunset | Should -BeNullOrEmpty
    }

    It 'reports no polar state on an ordinary day' {
        (Get-SunTime ([datetime]'2026-06-21') $BxlLat $BxlLon).Polar | Should -BeNullOrEmpty
    }
}

Describe 'Get-ThemeState around midnight and at the poles' {
    It 'stays light through the night during the midnight sun (Svalbard, <Now> UTC)' -ForEach @(
        @{ Now = '2026-06-20 23:30' }   # used to be dark between the clamped "sunset" and UTC midnight
        @{ Now = '2026-06-21 00:30' }
        @{ Now = '2026-06-21 12:00' }
    ) {
        $s = Get-ThemeState (Utc $Now) 78.22 15.65
        $s.Light | Should -BeTrue
        $s.Polar | Should -Be 'Day'
        $s.NextRun.ToUniversalTime() | Should -BeGreaterThan (Utc $Now)
    }

    It 'stays dark all day during polar night (Svalbard)' {
        $s = Get-ThemeState (Utc '2026-12-21 12:00') 78.22 15.65
        $s.Light | Should -BeFalse
        $s.Polar | Should -Be 'Night'
        $s.NextRun.ToUniversalTime() | Should -BeGreaterThan (Utc '2026-12-21 12:00')
    }

    It 'stays light until a sunset that falls after local midnight (Nome, Alaska)' {
        # 2026-06-21 00:30 local (AKDT, UTC-8) = 08:30 UTC; the sun of 20 June sets at 01:46 local
        $s = Get-ThemeState (Utc '2026-06-21 08:30') 64.50 -165.41
        $s.Light | Should -BeTrue
        MinutesApart $s.NextRun (Utc '2026-06-21 09:47') | Should -BeLessOrEqual 3
    }

    It 'goes dark after that late sunset and schedules the next sunrise (Nome, Alaska)' {
        $s = Get-ThemeState (Utc '2026-06-21 10:00') 64.50 -165.41
        $s.Light | Should -BeFalse
        MinutesApart $s.NextRun (Utc '2026-06-21 12:19') | Should -BeLessOrEqual 3
    }
}

Describe 'Get-ThemeState' {
    It 'is dark before sunrise and schedules sunrise' {
        $s = Get-ThemeState (Utc '2026-12-21 06:00') $BxlLat $BxlLon
        $s.Light | Should -BeFalse
        MinutesApart $s.NextRun (Utc '2026-12-21 07:45') | Should -BeLessOrEqual 3
    }

    It 'is light during the day and schedules sunset' {
        $s = Get-ThemeState (Utc '2026-12-21 12:00') $BxlLat $BxlLon
        $s.Light | Should -BeTrue
        MinutesApart $s.NextRun (Utc '2026-12-21 15:40') | Should -BeLessOrEqual 3
    }

    It 'is dark after sunset and schedules tomorrow''s sunrise' {
        $s = Get-ThemeState (Utc '2026-12-21 20:00') $BxlLat $BxlLon
        $s.Light | Should -BeFalse
        MinutesApart $s.NextRun (Utc '2026-12-22 07:45') | Should -BeLessOrEqual 3
    }

    It 'schedules the next run just after the transition, not on it' {
        $s = Get-ThemeState (Utc '2026-12-21 12:00') $BxlLat $BxlLon
        $sunset = (Get-SunTime ([datetime]'2026-12-21') $BxlLat $BxlLon).Sunset
        ($s.NextRun.ToUniversalTime() - $sunset).TotalMinutes | Should -BeGreaterThan 0
    }

    It 'schedules the first sunrise after the spring DST switch from the evening before (Brussels)' {
        # 2026-03-28 20:00 CET; clocks go forward that night. Reference sunrise 2026-03-29 07:24:45 CEST
        # (api.sunrise-sunset.org) = 05:24:45 UTC; the run comes 1 minute later.
        $s = Get-ThemeState (Utc '2026-03-28 19:00') $BxlLat $BxlLon
        $s.Light | Should -BeFalse
        MinutesApart $s.NextRun (Utc '2026-03-29 05:25:45') | Should -BeLessOrEqual 3
    }

    It 'gives dark when the task catches up late after sleep (unlock at 18:59 on 2026-11-23)' {
        # The sunset run at 16:48 was missed while the PC slept; the unlock run must still pick dark
        $s = Get-ThemeState (Utc '2026-11-23 17:59') 50.84 4.59
        $s.Light | Should -BeFalse
        $s.NextRun.ToUniversalTime().Date | Should -Be (Utc '2026-11-24')
    }
}

Describe 'Set-Theme' {
    BeforeEach {
        Mock Set-ItemProperty {}
        Mock Send-ColorSetChange {}
    }

    It 'does nothing when the theme is already right' {
        Mock Get-ItemProperty { [pscustomobject]@{ AppsUseLightTheme = 0; SystemUsesLightTheme = 0 } }
        Set-Theme $false | Should -BeFalse
        Should -Invoke Set-ItemProperty -Times 0 -Exactly
        Should -Invoke Send-ColorSetChange -Times 0 -Exactly
    }

    It 'writes both values and notifies apps when the theme changes' {
        Mock Get-ItemProperty { [pscustomobject]@{ AppsUseLightTheme = 1; SystemUsesLightTheme = 1 } }
        Set-Theme $false | Should -BeTrue
        Should -Invoke Set-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'AppsUseLightTheme' -and $Value -eq 0 }
        Should -Invoke Set-ItemProperty -Times 1 -Exactly -ParameterFilter { $Name -eq 'SystemUsesLightTheme' -and $Value -eq 0 }
        Should -Invoke Send-ColorSetChange -Times 1 -Exactly
    }

    It 'also fixes a half-applied theme (apps light, system dark)' {
        Mock Get-ItemProperty { [pscustomobject]@{ AppsUseLightTheme = 1; SystemUsesLightTheme = 0 } }
        Set-Theme $false | Should -BeTrue
    }
}

Describe 'Get-TaskTrigger' {
    BeforeAll {
        $script:next = (Get-Date).AddHours(3)
        $script:triggers = Get-TaskTrigger $next
        $script:types = $triggers | ForEach-Object { $_.CimClass.CimClassName }
    }

    It 'runs at logon of the current user, named with computer or domain' {
        $logon = $triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskLogonTrigger' }
        $logon | Should -HaveCount 1
        $logon.UserId | Should -Be ([Security.Principal.WindowsIdentity]::GetCurrent().Name)
    }

    It 'runs at session unlock for the current user (catch-up after sleep)' {
        $unlock = $triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskSessionStateChangeTrigger' }
        $unlock | Should -HaveCount 1
        $unlock.StateChange | Should -Be 8   # TASK_SESSION_UNLOCK
        $unlock.UserId | Should -Be ([Security.Principal.WindowsIdentity]::GetCurrent().Name)
    }

    It 'runs daily at midnight as a safety net' {
        $daily = $triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskDailyTrigger' }
        ([datetime]$daily.StartBoundary).TimeOfDay | Should -Be ([timespan]::Zero)
    }

    It 'runs once at the next transition' {
        $once = $triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskTimeTrigger' }
        MinutesApart ([datetime]$once.StartBoundary) $next | Should -BeLessThan 1
    }

    It 'stores the next transition as an absolute time, so a DST switch before it does not move it' {
        $once = $triggers | Where-Object { $_.CimClass.CimClassName -eq 'MSFT_TaskTimeTrigger' }
        $once.StartBoundary | Should -Match '(Z|[+-]\d\d:\d\d)$'
    }
}

Describe 'Get-TaskAction' {
    It 'runs the copy in %LOCALAPPDATA%, not the repo' {
        $a = Get-TaskAction 50.84 4.59
        $a.Arguments | Should -BeLike "*`"$env:LOCALAPPDATA\CurtainCall\curtain-call.ps1`"*"
    }

    It 'runs headless through conhost' {
        $a = Get-TaskAction 50.84 4.59
        $a.Execute | Should -Be (Join-Path ([Environment]::SystemDirectory) 'conhost.exe')
        $a.Arguments | Should -BeLike "--headless `"$WinPS`" *"
    }

    It 'stores coordinates rounded to 2 decimals (about 1 km), for privacy' {
        (Get-TaskAction 50.846789 -4.351234).Arguments | Should -BeLike '*-Lat 50.85 -Lon -4.35'
    }

    It 'writes coordinates with a dot, also under a comma-decimal culture' {
        $old = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = 'nl-BE'
            (Get-TaskAction 50.84 -4.59).Arguments | Should -BeLike '*-Lat 50.84 -Lon -4.59'
        } finally {
            [Threading.Thread]::CurrentThread.CurrentCulture = $old
        }
    }
}

Describe 'Toggle' {
    BeforeEach {
        Mock Set-Theme { $true }
        $script:file = Join-Path $TestDrive 'sub\override.json'
        Remove-Item $file -ErrorAction SilentlyContinue
        $script:noon = Utc '2026-12-21 12:00'
        $script:day = Get-ThemeState $noon $BxlLat $BxlLon
    }

    It 'flips light to dark and keeps that until sunset' {
        Mock Get-ItemProperty { [pscustomobject]@{ AppsUseLightTheme = 1 } }
        Switch-Theme $day $file | Should -BeFalse
        Should -Invoke Set-Theme -Times 1 -Exactly -ParameterFilter { $Light -eq $false }
        Get-Override $noon $file | Should -BeFalse
        Get-Override (Utc '2026-12-21 15:00') $file | Should -BeFalse
        Get-Override $day.NextRun $file | Should -BeNullOrEmpty
    }

    It 'forgets the override when toggling back to what the sun says' {
        Mock Get-ItemProperty { [pscustomobject]@{ AppsUseLightTheme = 1 } }
        [void](Switch-Theme $day $file)
        Mock Get-ItemProperty { [pscustomobject]@{ AppsUseLightTheme = 0 } }
        Switch-Theme $day $file | Should -BeTrue
        Test-Path $file | Should -BeFalse
    }

    It 'ignores a damaged override file' {
        New-Item -ItemType Directory (Split-Path $file) -Force | Out-Null
        Set-Content $file 'not json'
        Get-Override $noon $file | Should -BeNullOrEmpty
    }
}

Describe 'Toggle shortcut' {
    It 'runs -Toggle on the installed copy, headless' {
        Get-ToggleArgument 50.84 4.59 |
            Should -BeLike "--headless `"$WinPS`" *`"$env:LOCALAPPDATA\CurtainCall\curtain-call.ps1`" -Lat 50.84 -Lon 4.59 -Toggle"
    }

    It 'lives in the Start menu of the current user, not in Startup' {
        Split-Path $ToggleShortcut | Should -Be ([Environment]::GetFolderPath('Programs'))
    }

    It 'is called "Curtain Call Switch Light-Dark"' {
        Split-Path $ToggleShortcut -Leaf | Should -BeExactly 'Curtain Call Switch Light-Dark.lnk'
    }

    It 'writes a shortcut to conhost without a hotkey' {
        $path = Join-Path $TestDrive 'toggle.lnk'
        Install-Shortcut 50.84 4.59 $path
        $lnk = (New-Object -ComObject WScript.Shell).CreateShortcut($path)
        $lnk.TargetPath | Should -Be (Join-Path ([Environment]::SystemDirectory) 'conhost.exe')
        $lnk.Arguments | Should -Be (Get-ToggleArgument 50.84 4.59)
        $lnk.Hotkey | Should -BeNullOrEmpty
        Remove-Shortcut $path
        Test-Path $path | Should -BeFalse
    }
}

Describe 'Install and uninstall' {
    # Every Task Scheduler cmdlet is mocked; the unique task name is a second safety net
    # so a broken mock can never touch the real 'CurtainCall' task.
    BeforeAll {
        $script:testTask = 'CurtainCall-Pester-' + [guid]::NewGuid()
        $script:next = (Get-Date).AddHours(3)
    }

    BeforeEach {
        $script:dir = Join-Path $TestDrive 'CurtainCall'
        $script:copy = Join-Path $dir 'curtain-call.ps1'
        $script:lnk = Join-Path $TestDrive 'toggle.lnk'
        Remove-Item $dir, $lnk -Recurse -Force -ErrorAction SilentlyContinue
        Mock Register-ScheduledTask {}
        Mock Unregister-ScheduledTask {}
        Mock Set-ScheduledTask {}
        Mock Get-ScheduledTask {}   # no task installed
    }

    It 'copies the script and registers the task on the copy' {
        Install-CurtainCall 50.84 4.59 $next -Dir $dir -LinkPath $lnk -Name $testTask
        Test-Path $copy | Should -BeTrue
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
            $TaskName -eq $testTask -and $Action.Arguments -like "*`"$copy`"*" }
    }

    It 'runs the task as the current user, with limited rights' {
        Install-CurtainCall 50.84 4.59 $next -Dir $dir -LinkPath $lnk -Name $testTask
        Should -Invoke Register-ScheduledTask -Times 1 -Exactly -ParameterFilter {
            $Principal.UserId -eq [Security.Principal.WindowsIdentity]::GetCurrent().Name -and
            $Principal.RunLevel -eq 'Limited' -and $Principal.LogonType -eq 'Interactive' }
    }

    It 'fails loudly when the task cannot be registered' {
        Mock Register-ScheduledTask { Write-Error 'Access is denied.' }
        { Install-CurtainCall 50.84 4.59 $next -Dir $dir -LinkPath $lnk -Name $testTask } |
            Should -Throw '*Access is denied*'
    }

    It 'leaves no copy or shortcut behind when a fresh install fails' {
        Mock Register-ScheduledTask { Write-Error 'Access is denied.' }
        { Install-CurtainCall 50.84 4.59 $next -Shortcut -Dir $dir -LinkPath $lnk -Name $testTask } | Should -Throw
        Test-Path $dir | Should -BeFalse
        Test-Path $lnk | Should -BeFalse
    }

    It 'keeps an existing installation when reinstalling fails' {
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $testTask } }
        Mock Register-ScheduledTask { Write-Error 'Access is denied.' }
        New-Item -ItemType Directory $dir | Out-Null
        Set-Content $copy 'old copy'
        { Install-CurtainCall 50.84 4.59 $next -Dir $dir -LinkPath $lnk -Name $testTask } | Should -Throw
        Test-Path $copy | Should -BeTrue
    }

    It 'removes the task, the folder and the shortcut, and says so' {
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $testTask } }
        New-Item -ItemType Directory $dir | Out-Null
        Set-Content $copy 'copy'
        Set-Content $lnk 'link'
        $removed = Uninstall-CurtainCall -Dir $dir -LinkPath $lnk -Name $testTask
        Should -Invoke Unregister-ScheduledTask -Times 1 -Exactly -ParameterFilter { $TaskName -eq $testTask }
        Test-Path $dir | Should -BeFalse
        Test-Path $lnk | Should -BeFalse
        $removed | Should -HaveCount 3
    }

    It 'reports only what was there to remove' {
        $removed = Uninstall-CurtainCall -Dir $dir -LinkPath $lnk -Name $testTask
        $removed | Should -BeNullOrEmpty
        Should -Invoke Unregister-ScheduledTask -Times 0 -Exactly
    }

    It 'fails loudly when the task cannot be removed' {
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $testTask } }
        Mock Unregister-ScheduledTask { Write-Error 'Access is denied.' }
        { Uninstall-CurtainCall -Dir $dir -LinkPath $lnk -Name $testTask } | Should -Throw '*Access is denied*'
    }

    It 'fails loudly when a task run cannot reschedule itself' {
        Mock Get-ScheduledTask { [pscustomobject]@{ TaskName = $testTask } }
        Mock Set-ScheduledTask { Write-Error 'Access is denied.' }
        { Update-TaskTrigger $next $testTask } | Should -Throw '*Access is denied*'
    }

    It 'does not try to reschedule when no task is installed (manual run)' {
        Update-TaskTrigger $next $testTask
        Should -Invoke Set-ScheduledTask -Times 0 -Exactly
    }
}

Describe 'Get-InstalledLocation' {
    BeforeEach {
        $script:testTask = 'CurtainCall-Pester-' + [guid]::NewGuid()
    }

    It 'reads the coordinates from the installed task' {
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @(Get-TaskAction 50.84 -4.59) } }
        $loc = Get-InstalledLocation $testTask
        $loc.Latitude | Should -Be 50.84
        $loc.Longitude | Should -Be -4.59
    }

    It 'reads them with a dot, also under a comma-decimal culture' {
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @(Get-TaskAction 50.84 4.59) } }
        $old = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = 'nl-BE'
            (Get-InstalledLocation $testTask).Latitude | Should -Be 50.84
        } finally {
            [Threading.Thread]::CurrentThread.CurrentCulture = $old
        }
    }

    It 'returns nothing when no task is installed' {
        Mock Get-ScheduledTask {}
        Get-InstalledLocation $testTask | Should -BeNullOrEmpty
    }

    It 'returns nothing when the task has no coordinates' {
        Mock Get-ScheduledTask { [pscustomobject]@{ Actions = @([pscustomobject]@{ Arguments = '-File x.ps1' }) } }
        Get-InstalledLocation $testTask | Should -BeNullOrEmpty
    }
}

Describe 'Last error' {
    It 'keeps the error of a run in the install folder, for -Show' {
        $dir = Join-Path $TestDrive 'installed'
        New-Item -ItemType Directory $dir | Out-Null
        Save-LastError 'Access is denied.' $dir
        Get-LastError $dir | Should -BeLike '*Access is denied.'
        Clear-LastError $dir
        Get-LastError $dir | Should -BeNullOrEmpty
    }

    It 'writes nothing when the script is not installed' {
        $dir = Join-Path $TestDrive 'not-installed'
        Save-LastError 'Access is denied.' $dir
        Test-Path $dir | Should -BeFalse
    }
}

Describe 'Parameters' {
    # Reads the script's parameter metadata only; nothing runs
    It 'does not accept -<A> together with -<B>' -ForEach @(
        @{ A = 'Install';   B = 'Uninstall' }
        @{ A = 'Install';   B = 'Toggle' }
        @{ A = 'Install';   B = 'Show' }
        @{ A = 'Uninstall'; B = 'Show' }
        @{ A = 'Uninstall'; B = 'Toggle' }
        @{ A = 'Show';      B = 'Toggle' }
        @{ A = 'Shortcut';  B = 'Toggle' }
        @{ A = 'Shortcut';  B = 'Show' }
        @{ A = 'Shortcut';  B = 'Uninstall' }
    ) {
        (Get-Command $ScriptFile).ParameterSets |
            Where-Object { $_.Parameters.Name -contains $A -and $_.Parameters.Name -contains $B } |
            Should -BeNullOrEmpty
    }

    # Before validation existed these ran -Show, which changes nothing
    It 'rejects -Lat <Lat> -Lon <Lon>' -ForEach @(
        @{ Lat = 90.5;  Lon = 4.35 }
        @{ Lat = -91;   Lon = 4.35 }
        @{ Lat = 50.85; Lon = 180.5 }
        @{ Lat = 50.85; Lon = -181 }
    ) {
        { & $ScriptFile -Show -Lat $Lat -Lon $Lon } | Should -Throw
    }

    It 'rejects comma decimals passed through -File (50,85 would become 5085)' {
        # Under 'Stop' (as in GitHub Actions) Windows PowerShell turns the child's stderr into a terminating
        # error before $LASTEXITCODE can be checked; here the error text is just captured output.
        $ErrorActionPreference = 'Continue'
        $out = powershell.exe -NoProfile -NonInteractive -File (Resolve-Path $ScriptFile) -Show -Lat '50,85' -Lon '4,35' 2>&1
        $LASTEXITCODE | Should -Not -Be 0 -Because ($out | Out-String)
    }

    It 'accepts -Shortcut only together with -Install' {
        $sets = (Get-Command $ScriptFile).ParameterSets | Where-Object { $_.Parameters.Name -contains 'Shortcut' }
        $sets | ForEach-Object { $_.Parameters.Name | Should -Contain 'Install' }
    }
}

Describe 'Help and version' {
    It 'shows a synopsis with Get-Help' {
        (Get-Help $ScriptFile).Synopsis | Should -BeLike '*sunrise*sunset*'
    }

    It 'documents -<_>' -ForEach 'Lat', 'Lon', 'Install', 'Shortcut', 'Uninstall', 'Show', 'Toggle' {
        (Get-Help $ScriptFile -Parameter $_).Description | Out-String | Should -Not -BeNullOrEmpty
    }

    It 'shows -Lat and -Lon as plain doubles in the syntax' {
        $syntax = (Get-Help $ScriptFile).Syntax | Out-String
        $syntax | Should -Not -Match 'Nullable'
        $syntax | Should -Match '-Lat <[Dd]ouble>'
    }

    It 'has examples' {
        (Get-Help $ScriptFile).Examples.Example.Code | Should -Not -BeNullOrEmpty
    }

    It 'states a version that has an entry in CHANGELOG.md' {
        (Get-Content $ScriptFile -Raw) -match 'Version\s*:\s*(\d+\.\d+\.\d+)' | Should -BeTrue
        $version = $Matches[1]
        Get-Content (Join-Path $PSScriptRoot '..\CHANGELOG.md') -Raw | Should -Match "## \[$([regex]::Escape($version))\]"
    }
}

Describe 'Script file' {
    It 'parses without errors in this PowerShell' {
        $errors = $null
        [void][Management.Automation.Language.Parser]::ParseFile((Resolve-Path $ScriptFile), [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
    }

}

# Reads the bytes on disk, so these also work outside a git checkout (e.g. from the release zip)
Describe 'File <Name>' -ForEach @(
    @{ Name = 'curtain-call.ps1' }
    @{ Name = 'tests\curtain-call.Tests.ps1' }
) {
    BeforeAll {
        $script:bytes = [IO.File]::ReadAllBytes((Join-Path $PSScriptRoot "..\$Name"))
    }

    It 'has CRLF line endings only' {
        $lf = 0; $bareLf = 0
        for ($i = 0; $i -lt $bytes.Length; $i++) {
            if ($bytes[$i] -eq 10) { $lf++; if ($i -eq 0 -or $bytes[$i - 1] -ne 13) { $bareLf++ } }
        }
        $lf | Should -BeGreaterThan 0
        $bareLf | Should -Be 0 -Because 'a bare LF means the CRLF from .gitattributes was lost'
    }

    It 'is plain ASCII (Windows PowerShell 5.1 reads a file without BOM as ANSI)' {
        $first = [Array]::FindIndex($bytes, [Predicate[byte]] { param($b) $b -gt 127 })
        $first | Should -Be -1 -Because "byte $first is not ASCII"
    }
}
