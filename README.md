<p align="center"><img src="assets/icon.svg" alt="curtain-call icon" width="200"></p>

# curtain-call

**Light mode when the sun comes up, dark mode when it goes down: automatically, and with nothing running in the background.**

curtain-call is a single PowerShell script that wakes up only at the moments it needs to (sunrise, sunset, logon, unlock and midnight), switches the theme, schedules its next run in Task Scheduler and exits again. No service, no tray icon, no updater.

- **Extremely lightweight:** zero background processes, zero idle CPU, zero memory in use between switches.
- **Works offline:** sunrise and sunset are calculated locally with the NOAA formula. No internet, no account, no telemetry.
- **Set and forget:** one command to install, one to remove. No admin rights needed.

## Requirements

- Windows 11 (uses `conhost --headless` to run without a visible window)
- Windows PowerShell 5.1 (built in)
- No admin rights needed

## Basic commands

Run these from the folder with `curtain-call.ps1`. They use `-ExecutionPolicy Bypass`, so a script from a downloaded zip runs as is.

### Install

Sets up automatic switching and applies the right theme right away. Your location is read from Windows location services (Settings > Privacy & security > Location, including desktop apps):

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Install
```

If location services are off, give your coordinates yourself instead (decimal point, not comma; east = positive longitude):

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Lat 50.85 -Lon 4.35 -Install
```

The install copies the script to `%LOCALAPPDATA%\CurtainCall`, so you can delete the downloaded folder afterwards. To update, run the install command again from the new version.

### Uninstall

Removes everything curtain-call installed: the scheduled task, the copy in `%LOCALAPPDATA%\CurtainCall` and the Start menu shortcut, if any. Your current theme stays as it is:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Uninstall
```

## Advanced commands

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

Show all options:

```
Get-Help .\curtain-call.ps1 -Full
```

Run the tests (they change nothing on your system; needs Pester 5 or newer: `Install-Module Pester -Scope CurrentUser -SkipPublisherCheck`):

```
powershell -NoProfile -Command "Invoke-Pester -Path .\tests -Output Detailed"
```

Check the code with PSScriptAnalyzer (needs `Install-Module PSScriptAnalyzer -Scope CurrentUser`):

```
Invoke-ScriptAnalyzer -Path .\curtain-call.ps1 -Settings .\PSScriptAnalyzerSettings.psd1
```

If you run the script without `-ExecutionPolicy Bypass`, unblock it first with `Unblock-File .\curtain-call.ps1`.
