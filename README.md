# curtain-call

Switches Windows to light mode at sunrise and dark mode at sunset. A single PowerShell script calculates sunrise and sunset locally (NOAA formula, no internet needed) and runs from Task Scheduler. It runs at logon, when you unlock the PC, daily at midnight, and at each sunrise/sunset, and reschedules itself every time it runs. Nothing keeps running in the background, unless you install the optional hotkey.

## Requirements

- Windows 11 (uses `conhost --headless` to run without a visible window)
- Windows PowerShell 5.1 (built in)
- No admin rights needed
- For the Win+C hotkey only: AutoHotkey v2 (`winget install AutoHotkey.AutoHotkey`)
- For the tests only: Pester 5 or newer (`Install-Module Pester -Scope CurrentUser -SkipPublisherCheck`)

## Commands

Install the scheduled task and apply the right theme now. Your location is read from Windows location services (Settings > Privacy & security > Location, including desktop apps) and stored in the task:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Install
```

Same, but with your own coordinates (east = positive longitude), if location services are off:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Lat 50.85 -Lon 4.35 -Install
```

Install with Win+C to toggle light/dark by hand. AutoHotkey then stays running and starts with Windows. Installing again without `-Hotkey` removes the binding:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Install -Hotkey
```

Toggle light/dark once; your choice holds until the next sunrise or sunset:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Toggle
```

Show today's sunrise, sunset and next switch without changing anything:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Show
```

Remove the scheduled task:

```
powershell -NoProfile -ExecutionPolicy Bypass -File .\curtain-call.ps1 -Uninstall
```

Run the tests (they change nothing on your system):

```
powershell -NoProfile -Command "Invoke-Pester -Path .\tests -Output Detailed"
```

`-Install` copies the script to `%LOCALAPPDATA%\CurtainCall` and the task runs that copy, so it keeps working if the folder or drive with the repo is gone. After changing the script, run `-Install` again to update the copy. `-Uninstall` removes the task, the copy and the hotkey.
