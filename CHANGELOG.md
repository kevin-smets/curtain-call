# Changelog

## [1.0.0] - 2026-12-09

First public release.

- Switches Windows to light mode at sunrise and dark mode at sunset, with sun times calculated locally (NOAA formula).
- Runs from Task Scheduler at logon, at unlock, daily at midnight and at each sunrise and sunset, from a copy in `%LOCALAPPDATA%\CurtainCall`.
- `-Toggle` flips light/dark until the next sunrise or sunset; `-Install -Shortcut` adds a Start menu shortcut "Curtain Call Switch Light-Dark" for it.
- `-Show` prints today's times, the theme that applies now, the next switch and the error of the last failed run.
- Without `-Lat`/`-Lon`, `-Show` and `-Toggle` use the coordinates of the installed task; `-Install` asks Windows location services.
- Coordinates are stored in the task and the shortcut rounded to 2 decimals (about 1 km).
- The task runs as the current user with limited rights, with full paths to `conhost.exe` and `powershell.exe`.
- Handles a sunset after local midnight and polar day/night.
- Rejects conflicting switches and coordinates out of range, such as `50,85` read as 5085.
- Install, uninstall and rescheduling stop with an error instead of failing silently; a failed first install leaves nothing behind.
