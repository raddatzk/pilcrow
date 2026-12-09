# Phase 5 report: polish and distribution

Tested 2026-12-09 on macOS 27.2.1, German UI.

## Done

| Item | State |
|---|---|
| Welcome window | ✓ First launch, or launch without permission. Explains the permission with a live status, has "Open System Settings…", a cheat sheet and Launch at Login. Can be reopened from the menu ("Welcome & Cheat Sheet…"). |
| Launch at Login | ✓ `SMAppService.mainApp`, in the menu and the welcome window. The state is always read from the system. |
| German localization | ✓ `App/de.lproj/Localizable.strings`. Format names follow the German Notes menus (Überschrift, Unterüberschrift, Zitatblock, Checkliste, Feste Breite, Trennlinie). Checked in the running app through AX. |
| App icon | ✓ A ¶ drawn from paths on a note-yellow squircle (`scripts/make-icon.swift`). SF Symbols may not be used in app icons, so the `paragraphsign` symbol stays in the menu bar only. |
| Version in the menu | ✓ `pilcrow 0.9.0 (18)` |
| Release script | ✓ `scripts/release.sh <version>`: Developer ID signing, Hardened Runtime and a secure timestamp, then `notarytool submit --wait`, `stapler staple`/`validate`, `spctl` and a zip. It also writes `dist/pilcrow.rb` with the sha256 filled in. Credentials come only from the keychain profile (`PILCROW_NOTARY_PROFILE`, default `pilcrow-notary`). |
| Cask | ✓ Template in `Casks/pilcrow.rb`: arm64, `uninstall quit`, `zap` for the templates folder and preferences. The URL contains `OWNER` until a GitHub repository exists. |
| README | ✓ Features, installation, permission, limitations, build and release |
| No note content in logs | ✓ Checked: only positions, counts and trigger names |

## Verified

- `scripts/release.sh 0.9.0 --no-notarize` signs the app with "Developer ID Application"
  and a timestamp. It is arm64 and Runtime 27.0. `codesign --verify --deep --strict` passes.
- The Developer ID build starts without permission, because macOS ties the grant to the
  signing identity. It shows the welcome window in German with "Gerätesteuerung wird
  benötigt".
- A regression check of the block, inline and template e2e runs at 60 ms per key: all
  correct.

## Not done / needs you

- **Notarization:** this uploads the app to Apple. It needs your go-ahead and a notarytool
  keychain profile (`xcrun notarytool store-credentials pilcrow-notary …`).
- **GitHub repository and release:** there is no remote yet. The cask needs the release URL
  (`OWNER`).
- **Launch at Login toggle:** the status (off) shows correctly, but switching it on and off
  was not tried, because it changes your login items. The approval prompt and the System
  Settings path are wired up.
- **Screenshots of the UI:** this setup has no Screen Recording permission. Texts and
  structure were checked through AX.
- **Optional, not built:** a GitHub Actions workflow (it would need signing secrets in CI),
  a setting for the templates folder, and links while typing.
