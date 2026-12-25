# Legend of the Galactic Heroes (2008) - English Translation

## Beta Release 0.3.1

This release provides one graphical installer with two configuration choices.

### Online / GFWL

- Retains the original Japanese game executable.
- Installs the shared English translation.
- Uses the original Games for Windows - LIVE environment.
- Requires a working GFWL runtime and a valid Xbox/Microsoft account.
- Includes the separate GFWL Online Fixer utility.
- Does not install XLiveLess.

The GFWL fixer does not install the GFWL runtime itself.

### Offline / XLiveLess

- Uses the original, unmodified Japanese executable.
- Installs the shared English translation.
- Installs the included XLiveLess runtime files.
- Uses the local PC save environment.
- Does not require GFWL sign-in.

### Requirements

- An original Japanese game installation.
- Official game version 1.0.1.
- Windows with administrator permissions.
- Close the game and launcher before installation.

### Installation

1. Download the unified installer.
2. Run it as administrator.
3. Select the desired operation.
4. Select Online/GFWL or Offline/XLiveLess when installing or switching.
5. Select your existing game installation directory.
6. Follow the instructions displayed by the installer.

The installer includes backup and restoration functionality.

### Important

This is a beta release. Keep a separate backup of your original game installation and save files.

The GFWL runtime is not bundled with this release.

### Project

Legend of the Galactic Heroes (2008) English Translation Project.

## Third-party components and attribution

This project uses HDiffPatch under its MIT licence.

The Offline option uses community-distributed XLiveLess binaries obtained
through PCGamingWiki. Their original author and redistribution licence
have not been established.

The separate GFWL Online Fixer is based in part on code from GitHub.
The referenced Gist is published by Notusu and credits Heleus.

See [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) for provenance,
attribution and licensing information.


## Executable policy

Both Online/GFWL and Offline/XLiveLess configurations use the
original, unmodified Japanese game executable.

The installer does not patch or replace ginei.exe.

The only configuration difference is the runtime environment:
- Online: original GFWL environment.
- Offline: XLiveLess runtime.
