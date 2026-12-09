<p align="center"><img src="assets/icon.svg" alt="curtain-call icon" width="200"></p>

# curtain-call

Switches Windows to light mode at sunrise and dark mode at sunset. A single PowerShell script calculates sunrise and sunset locally (NOAA formula, no internet needed) and runs from Task Scheduler. It runs at logon, when you unlock the PC, daily at midnight, and at each sunrise/sunset, and reschedules itself every time it runs. Nothing keeps running in the background.

## Requirements

- Windows 11 (uses `conhost --headless` to run without a visible window)
- Windows PowerShell 5.1 (built in)
- No admin rights needed
- For the tests only: Pester 5 or newer (`Install-Module Pester -Scope CurrentUser -SkipPublisherCheck`)
- For the code analysis only: PSScriptAnalyzer (`Install-Module PSScriptAnalyzer -Scope CurrentUser`)

## Commands

The commands use `-ExecutionPolicy Bypass`, so a script from a downloaded zip runs as is. If you run it without Bypass, unblock it first with `Unblock-File .\curtain-call.ps1`.

Install the scheduled task and apply the right theme now. Your location is read from Windows location services (Settings > Privacy & security > Location, including desktop apps) and stored in the task:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Install
```

Same, but with your own coordinates (decimal point, not comma; east = positive longitude), if location services are off:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Lat 50.85 -Lon 4.35 -Install
```

Install with a Start menu shortcut "Curtain Call Switch Light-Dark" that toggles light/dark. Installing again without `-Shortcut` removes it:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Install -Shortcut
```

Toggle light/dark once; your choice holds until the next sunrise or sunset. Without `-Lat`/`-Lon` this and `-Show` use the coordinates of the installed task, or else your location from Windows:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Toggle
```

Show today's sunrise, sunset and next switch without changing anything, plus the error of the last failed task run, if any:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Show
```

Remove the scheduled task, the copy in `%LOCALAPPDATA%\CurtainCall` and the shortcut:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Uninstall
```

Show all options:

```
Get-Help .\curtain-call.ps1 -Full
```

Run the tests (they change nothing on your system):

```
powershell -NoProfile -Command "Invoke-Pester -Path .\tests -Output Detailed"
```

Check the code with PSScriptAnalyzer (rules and the reasons for the excluded ones are in `PSScriptAnalyzerSettings.psd1`):

```
Invoke-ScriptAnalyzer -Path .\curtain-call.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
```

`-Install` copies the script to `%LOCALAPPDATA%\CurtainCall` and the task runs that copy, so it keeps working if the folder or drive with the repo is gone. After changing the script, run `-Install` again to update the copy. `-Uninstall` removes the task, the copy and the shortcut.
