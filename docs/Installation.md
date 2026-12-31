# Installation Guide - Beta 8

This guide covers only the English translation patch. The original game and its official update must be installed separately.

## Requirements

- An original Japanese PC copy of Legend of the Galactic Heroes (2008), installed from the user's own game disc.
- The official game update, version 1.0.1, installed before the translation.
- Windows. The installer requests administrator permission automatically when needed.

## Before installing the translation

1. Install the original Japanese game from your own disc.
2. Install the official 1.0.1 update separately. The redistributable update download is provided as a separate asset on the project's [GitHub Releases page](https://github.com/brande77/logh-2008-english-translation/releases).
3. Launch the game if necessary to confirm that the updater reports version 1.0.1, then close the game and updater.

## Install Beta 8

1. Download `LotGH-English-Translation-Beta8-Setup.exe` from the [Beta 8 release](https://github.com/brande77/logh-2008-english-translation/releases/tag/beta8).
2. Double-click the installer. Windows will display a User Account Control prompt when elevated access is required; approve it to continue. You do not need to use **Run as administrator** manually.
3. On the standard Inno Setup directory page, confirm the game folder or change it if the game is installed elsewhere. The default is:

   `C:\Program Files (x86)\BANDAI NAMCO GAMES\Ginei`

4. Continue with installation. The installer checks the supported Japanese 1.0.1 source files, verifies the differential patches, applies the patches, and verifies the resulting English files.

A successful installation reports that all 47 translated game files were patched and verified.

## What the translation installer does

- Applies 47 HDiffPatch differential patches to translated game data files.
- Includes the approved Change Filters V11 graphical correction.
- Validates original source-file, patch-file, and reconstructed output SHA-256 hashes.
- Overwrites the translated game data files in place.

The installer does not distribute original game files, modify or replace `ginei.exe`, install the official game update, or configure online/offline compatibility. It does not create backups or provide rollback. To restore the Japanese game files, reinstall the original game and apply the official 1.0.1 update again.

## Games for Windows - LIVE and XLiveLess

Games for Windows - LIVE Enabler, serial-key assistance, registry changes, and XLiveLess are separate optional utilities. They are not part of the translation installer and are not required by the translation patch itself. Obtain and configure them separately if needed, following their own documentation.

The translation project does not install, configure, or provide support for those compatibility utilities.

## Troubleshooting

### The installer reports an unsupported game version or unexpected files

Confirm that the original game is installed and the official 1.0.1 update completed successfully. The installer stops if the detected source files do not match the supported Japanese 1.0.1 hashes. It does not attempt to update or repair the game.

### The installer cannot write to the game folder

Approve the Windows User Account Control prompt. If the game is installed in a custom location, use the Inno Setup directory page to select the folder containing `ginei.exe`.

### The game does not start or online features do not work

The translation patch does not modify the executable or configure GFWL/XLiveLess. First confirm that the original game and official update work independently. Any optional compatibility utility must be installed and configured separately.
