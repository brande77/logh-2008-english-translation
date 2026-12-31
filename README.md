# Legend of the Galactic Heroes (2008) - English Translation

**Current release: [Beta 8](https://github.com/brande77/logh-2008-english-translation/releases/tag/beta8)**

This project provides an English translation patch for the 2008 PC game *Legend of the Galactic Heroes*. The translation installer changes translated game data files only. It does not distribute the original game or modify the game executable.

## Download

**[Download the Beta 8 installer](https://github.com/brande77/logh-2008-english-translation/releases/download/beta8/LotGH-English-Translation-Beta8-Setup.exe)**

[View the Beta 8 release notes and checksums](https://github.com/brande77/logh-2008-english-translation/releases/tag/beta8).

## Requirements

- An original copy of the Japanese PC game, installed from your own game disc.
- The official game update to **version 1.0.1**, installed separately before applying the translation.
- Windows with permission to install files into the selected game directory.

The official 1.0.1 update is separate from this translation installer. Check the project's [GitHub Releases page](https://github.com/brande77/logh-2008-english-translation/releases) for the separately provided redistributable update package. Install the update yourself before running the translation installer.

## Installation

1. Install the original Japanese game from your own game disc. It is recommended to use Japanese locale for this as the game may not be added to the Windows app list for uninstallation later.
2. Install the official 1.0.1 update.
3. Close the game and any game updater.
4. Double-click `LotGH-English-Translation-Beta8-Setup.exe`.
5. Approve the Windows administrator permission prompt. The installer requests elevation automatically when needed; you do not need to select **Run as administrator** manually.
6. On the standard Inno Setup directory page, confirm the detected/default game folder or browse to a different drive or folder. The default is:

   `C:\Program Files (x86)\BANDAI NAMCO GAMES\Ginei`

7. Continue with installation. The installer checks the supported Japanese 1.0.1 source files, applies the HDiffPatch differential patches, and verifies the resulting translated files.

The installer reports success after all **47 translated game files** have been patched and verified.

## What the translation installer changes

- Applies HDiffPatch differential patches to 47 translated game data files.
- Includes the approved Change Filters V11 graphical correction.
- Verifies source-file and patch SHA-256 hashes before installation.
- Verifies the resulting translated files.

The installer does **not** distribute original game files, modify or replace `ginei.exe`, install the official game update, or configure online/offline compatibility.

The translation files are overwritten in place. This installer does not provide backup or rollback. To restore the original Japanese files, reinstall the game and then reapply the official 1.0.1 update if necessary.

## Optional game utilities

These are separate downloads for users who need them. They are **not included in the English translation installer** and are not required to apply the translation.

| Utility | Download | When it is used |
|---|---|---|
| Official game update 1.0.1 | [Download](https://github.com/brande77/logh-2008-english-translation/releases/download/beta8/Official-Game-Update-1.0.1.exe) | Required before installing the English translation. Install this update yourself first. |
| XLiveLess | [Download](https://github.com/brande77/logh-2008-english-translation/releases/download/beta8/XLiveLess.zip) | Optional alternative for users who want the offline/XLiveLess configuration. |
| Games for Windows - LIVE Enabler | [Download](https://github.com/brande77/logh-2008-english-translation/releases/download/beta8/Games-for-Windows-LIVE-Enabler.exe) | Optional utility for users who want to configure or repair the original GFWL online environment. |

The translation installer only patches the supported Japanese 1.0.1 game data files. It does not install these utilities, change the game executable, configure GFWL, or install XLiveLess. Follow the individual utility's instructions and decide which optional compatibility setup suits your installation. Do not install XLiveLess and the GFWL Enabler together unless their own documentation explicitly instructs you to do so.
## Troubleshooting

### The installer says the game version or files are unsupported

Confirm that the original game is installed and that the official 1.0.1 update completed successfully. The translation installer intentionally stops if the detected game files do not match the supported Japanese 1.0.1 source hashes. Do not try to force the patch onto another version or a partially modified installation.

### The installer cannot write to the game folder

The installer requests Windows administrator permission automatically. Approve the Windows User Account Control prompt. If the game is installed in a custom protected directory, ensure the selected directory is correct and that Windows permits the installer to write there.

### The game does not start or online features do not work

The translation patch does not modify the executable or configure GFWL/XLiveLess. Check that the original game and official update are working independently. Any optional compatibility utility must be installed and configured separately.

## Project scope

This repository distributes the English translation patch and its documentation. The original game must be obtained separately by the user. The official 1.0.1 update and optional compatibility utilities are separate from the translation installer.
