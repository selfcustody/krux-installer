# CHANGELOG

## 0.0.26

- Bumped `pylint` to `4.1.5` (#334).
- `prebuild/fetch_firmware.sh` falls back to Python's `zipfile` (via `python`
  or `python3`) when `unzip` is not in `PATH`, since Git for Windows and the
  `windows-latest` runners no longer ship it (#337);
- Removed the `builder` extra and the `cryptography` dependency, no
  longer used now that firmware signature verification relies on `openssl` at
  building machine (not anymore on installer since `0.0.22`) (#338);

## 0.0.25

- Embedded firmware bumped to `v26.11.0`
- Hardened dependency installation after the eMudhra CA key compromise by
  requiring uv 0.13.4 or newer, constraining certifi to 2026.10.19 or newer,
  consuming the committed lockfile without re-resolution in CI, sourcing uv
  from a pinned Nixpkgs revision, and pinning pysudoer to an immutable commit;
- Updated the Nix flake to nixpkgs 26.11, dropped `x86_64-darwin` support and
  fixed the `xorg.*` deprecation warnings
- Removed the `.ci/patch-installer-kivy-hook` scripts, no longer needed to package
  the installer;
- Fixed the Linux RPM build by disabling the debuginfo subpackage, since the
  Pyinstaller binary is already stripped
- Bumped `kivy` to `2.3.2`, `cryptography` to 50.0.2, `pylint` to `4.4.1`, black
  to `26.10.1`, `poethepoet` to `0.49.0` and `pymarkdownlnt` to `0.9.41`

## 0.0.24

- Embedded firmware bumped to `v26.09.0` (`prebuild/fetch_firmware.sh` and
  `FIRMWARE_VERSION` in `src/utils/constants/__init__.py`);
- Removed the entire runtime download pipeline left over from the online workflow, now that firmware is embedded at build time:
  - download screens (`base_download_screen`, `download_stable_zip_screen`, `download_beta_screen`), version selection screens (`select_version_screen`, `select_old_version_screen`) and the `warning_beta` / `warning_already_downloaded` / `unzip_stable` screens;
  - `downloader`, `selector` and `unzip` utils, plus the `check_verifyer`;
  - the associated unit and E2E tests and their orphaned i18n strings;
- With this cleanup the installer makes **no network calls at runtime** and no longer checks the internet connection on startup — the user flow is now just: open the installer, select a device and flash;
- Added `SECURITY.md` with the supported versions and the vulnerability
  reporting process;
- Added the mission-hardening disclaimer to the greetings screen;
- Added pre-commit hooks running the `poe` quality tasks, so the same checks
  CI runs happen before a commit is made;
- Migrated dev dependencies to a `uv` dependency group and documented the
  frozen `uv sync` commands;
- Fixed Dependabot picking a release that a later patch release had already
  fixed;
- CI now retries the NSIS install after transient Chocolatey failures;
- Bumped `cryptography` to 50.0.1, `pylint` to 4.0.7, `pymarkdownlnt` to
  0.9.39 and `actions/setup-python` to 7.

## 0.0.23

- Replace `requests` with `curl` in the firmware fetch step, eliminating the
  `requests` dependency from the `builder` extra;
- `prebuild/fetch_firmware.sh` is now the canonical script to download,
  verify and embed firmware binaries before building;
- SHA256 verification uses `sha256sum` (Linux) or `shasum` (macOS);
- ECDSA signature verification uses `openssl` when available; the script
  warns and continues if `openssl` is not found in `PATH`;
- `cryptography` remains as a `builder` dependency for other verification
  steps;
- Improved documentation on the firmware embedding workflow and the location
  of binaries at `src/utils/firmware/<version>/` for developers working on
  dev mode or testing unreleased binaries (closes #255).

## 0.0.22

### BREAKING CHANGE

- Krux firmware binaries are now bundled inside the installer at build time
  (closes #233);
- The installer no longer fetches firmware from GitHub at runtime;
- Dependencies `requests` and `cryptography` are now optional and only
  required for local builds (use `uv sync --extra builder` to install them);
- Added `prebuild/fetch_firmware.py` script to fetch and embed firmware
  binaries before building;
- CI pipelines updated to run `uv run poe fetch-firmware` before building
  the installer.

## 0.0.21

- Update outdated deps: `kivy`, `cryptography`, `black`, `poethepoet` and
  their subdependencies;
- Add Nix compatibility;
- Add TZT device support;
- Add Embed Fire device support;
- Increase delay between requests;
- Rename `krux-installer.py` to `krux_installer.py` for Poetry
  compatibility;
- Fix E2E test race conditions in CI;
- Update build actions;
- Update repository URL in README;
- Update to Python 3.14 and bump `pysudoer`;

## 0.0.20

- Automatic check of latest official firmware;
- Optional selection of older firmware versions;
- Supported devices: M5stickV, Sipeed Amigo, Sipeed Bit, Sipeed Dock, Sipeed
  Cube, Yahboom and WonderMV;
- Flash official firmware with automatic integrity/authenticity verification;
- Flash beta firmware  devices;
- Air-gap update devices with SDcard;
- Wipe devices;
- 12 locale support;
- support for Windows, MacOS Arm, MacOS Intel, Debian-like OS and Fedora;
- Fixed Fedora crashes;
- Better error handling during flash procedure;
- Better error handling during wipe procedure;
- Better error handling during air-gap update procedure;

---

## 0.0.20-beta

### Major update*

- make an airgapped update:
  - user will be requested to insert a SDCard on computer;
  - user can select among recognized removable drives;
  - both `firmware.bin` and `firmware.bin.sig` will be copied to sdcard;
  - after the copy, user will be requested to eject sdcard and insert it on
    device;
  - at same time, the `firmware.bin`'s  computed hash will appear to compare
    with the computed hash on device;

### Minor updates

- added support to de_DE locale;
- added support to ja_JP locale;
- fixes on Windows bug that didn't allow users to select a custom asset folder;

---

## 0.0.20-alpha-3

- Fix the bug that crash when a new firmware version is added on
  `selfcustody/krux`, but not it isnt a valid one in `VALID_DEVICES_VERSIONS`;
- The fix suggested by @odudex to manage new versions (good when a hot fix is
  made) in line 101 of `src/app/screens/select_device_screen.py`;

---

## 0.0.20-alpha-2

- Changed the version from `0.0.2-alpha` to `0.0.20-alpha-2` as suggested by
  @odudex;
- Refactored the code a little bit to be more pythonic;
- Removed startup messages as suggested by @tadeubas:
  - On linux the `GreetingsScreen` class will check:
    - if user is on `dialout`/`uucp` group (debian and fedora based /
    archlinux);
    - internet connection;
  - On MacOS an Windows the `GreetingsScreen` class will check internet
    connection
- Added the window resize behaviour;
- Removed fullscreen on startup;
- Fedora and Ubuntu:
  - fixed desktop icon entry on `.ci/create-deb`;
  - fixed desktop icon entry on `.ci/create-rpm`;
- Added more tests:
  - ask_permissions_dialout_screen;
  - error_screen.

---

## 0.0.2-alpha

- code refactoration from `nodejs` to `python`;
- re-build project from `electron` to `kivy`;
- Support for MacOS (arm64 and intel processors);
- Support to download older versions;
- Support to devices according to the appropriate version:
  - M5stickV;
  - Amigo;
  - Dock;
  - Bit;
  - Yahboom;
  - Cube;
- Flash made with the `ktool` from its source;
- Wipe made with the `ktool` from its source;
- Added settings page:
  - Enable change path of downloaded assets;
  - Enable change of flash baudrate;
  - Enable change of locale;
- Added about page
- Locale support for 10 languages:
  - af_ZA (South Africa Afrikaans);
  - en_US (USA English);
  - es_ES (Spain spanish);
  - fr_FR (France french);
  - it_IT (Italian);
  - ko_KR (South Korean korean);
  - nl_NL (Netherlands dutch);
  - pt_BR (Brazilian portuguese);
  - ru_RU (Russian cyrillic);
  - zh_CN (Simplified chinese)

---

## 0.0.1

- Major updates dependencies:
  - `electron`: 28.1.0;
  - `vite-plugin-electron`: 0.15.5;
  - `wdio-electron-service`: 6.0.2.
- Minor updates:
  - `@wdio/cli`: 8.27.0;
  - `@wdio/globals`: 8.27.0;
  - `@wdio/local-runner`: 8.27.0;
  - `@wdio/mocha-framework`: 8.27.0;
  - `@wdio/spec-reporter`: 8.27.0;
  - `vue`: 3.3.13;
  - `vue-tsc`: 1.8.26;
  - `vuetify`: 3.4.8;
- Refactored `test/e2e/specs`:
  - to suit `wdio-electron-service` major updates that break E2E tests;
  - renamed extensions to `mts` to suit `vite-plugin-electron`;
  - updated krux firmware version checks to `23.09.1`;
- Updated `openssl` for Windows to `3.2.0`;
- Removed MacOS release since the current approach did not worked well on MacOS;
