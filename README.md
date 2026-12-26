# Legend of the Galactic Heroes (2008) – English Translation

An English localization project for the 2008 PC game *Legend of the Galactic Heroes*.

The project provides a unified graphical installer with two configuration options, allowing users to choose between the original Games for Windows – LIVE environment and an offline configuration using XLiveLess.

## Online / GFWL

- Retains the original Japanese game executable.
- Installs the English translation.
- Uses the original Games for Windows – LIVE environment.
- Requires a working GFWL runtime and a valid Xbox/Microsoft account.
- Includes the separate GFWL Online Fixer utility.
- Does not install XLiveLess.

The GFWL fixer does not install the GFWL runtime itself.

## Offline / XLiveLess

- Uses the same original, unmodified Japanese executable.
- Installs the English translation.
- Automatically installs the included XLiveLess runtime files.
- Uses the local PC save environment.
- Does not require GFWL sign-in.

Both configurations use the same game executable. Neither configuration modifies or replaces `ginei.exe`. The only difference between them is the runtime environment.

## Requirements

- An original Japanese game installation.
- Official game version 1.0.1.
- Windows with administrator permissions.
- The game and launcher must be closed before installation or maintenance operations.

## Installation

1. Download the unified installer from the project's [GitHub Releases](https://github.com/brande77/logh-2008-english-translation/releases) page.
2. Run the installer as administrator.
3. Select the desired operation.
4. Choose Online/GFWL or Offline/XLiveLess when installing or switching configurations.
5. Select your existing game installation directory.
6. Follow the instructions displayed by the installer.

The installer includes installation, repair, configuration switching, backup, restoration and recovery functionality.

Keep a separate backup of your original game installation and save files.

## Project

The Legend of the Galactic Heroes (2008) English Translation Project aims to make the Japanese PC release accessible to English-speaking players while preserving compatibility with the original game.

The project includes English translations of game text and dialogue, interface elements and other supported game resources.

## Third-party Components and Attribution

This translation project was made possible by the use of AI tools, primarily ChatGPT.

This project uses several third-party components.

### HDiffPatch

HDiffPatch is used to apply the binary translation patches.

It is distributed under the MIT licence. See the upstream [HDiffPatch repository](https://github.com/sisong/HDiffPatch).

### XLiveLess

The Offline configuration uses community-distributed XLiveLess binaries obtained through PCGamingWiki.

The original author and definitive upstream distribution have not been identified. This project does not claim authorship or public-domain status for these files.

### GFWL Online Fixer

The separate GFWL Online Fixer is based in part on code from GitHub.

The referenced [Gist by Notusu](https://gist.github.com/Notusu/e3604b2d8daac119643064bf91446280) credits Heleus.

The utility has been adapted for this project.

### Original Game

The original game and its assets remain the property of their respective rights holders. This project is an independent fan localization effort and is not affiliated with or endorsed by the original publisher.

For further information about third-party component provenance and licensing, see [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
