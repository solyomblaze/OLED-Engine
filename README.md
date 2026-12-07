![OLED Engine](assets/github_cover.png)

# OLED Engine (solyomblaze fork)

Multi-monitor OLED burn-in protection for Windows: per-category idle dimming and #000000 blackout, custom dimming zones, taskbar/browser dimming, HDR/SDR profile switching, pixel refresh tracking, and game automation.

Fork of [dxrksin/OLED-Engine](https://github.com/dxrksin/OLED-Engine) (MIT). This fork is built from source only; it never downloads the upstream release exe.

## Run

1. Install [AutoHotkey v2](https://www.autohotkey.com/).
2. Run `OLED Engine.ahk` (or compile it with Ahk2Exe; the files in `scripts\` are included automatically).

OLED Engine is portable. On first run it creates `config`, `logs`, and `backups` folders next to the script. Your settings live in `config`. To move the app, move the whole folder.

## Updating

`git pull` in this folder. To pull upstream changes: `git fetch upstream` and review before merging.

## Game automation (optional)

Automatic G-Sync switching needs:

- [NVIDIA Profile Inspector](https://github.com/Orbmu2k/nvidiaProfileInspector) (a separate download)
- Your own G-Sync ON and OFF `.nip` profiles
- OLED Engine running as administrator

Set the paths on the Automation tab.
