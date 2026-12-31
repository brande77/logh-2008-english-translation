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

1. Install the original Japanese game from your own game disc.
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

## Separate optional compatibility utilities

Games for Windows - LIVE (GFWL) Enabler and XLiveLess are separate, optional utilities. They are not included in the translation installer and are not required by the translation patch itself. Users who need either utility should obtain and configure it separately, following the instructions provided with that utility.

The translation project does not generate serial keys, change GFWL registry settings, or troubleshoot third-party online/offline configurations.

## Troubleshooting

### The installer says the game version or files are unsupported

Confirm that the original game is installed and that the official 1.0.1 update completed successfully. The translation installer intentionally stops if the detected game files do not match the supported Japanese 1.0.1 source hashes. Do not try to force the patch onto another version or a partially modified installation.

### The installer cannot write to the game folder

The installer requests Windows administrator permission automatically. Approve the Windows User Account Control prompt. If the game is installed in a custom protected directory, ensure the selected directory is correct and that Windows permits the installer to write there.

### The game does not start or online features do not work

The translation patch does not modify the executable or configure GFWL/XLiveLess. Check that the original game and official update are working independently. Any optional compatibility utility must be installed and configured separately.

## Project scope

This repository distributes the English translation patch and its documentation. The original game must be obtained separately by the user. The official 1.0.1 update and optional compatibility utilities are separate from the translation installer.
