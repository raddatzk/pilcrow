# Releasing pilcrow

A release produces `pilcrow.app` as a signed, notarized, stapled arm64 bundle. It is
published as a GitHub release with a disk image (`pilcrow-VERSION.dmg`, for downloading by
hand), a zip (`pilcrow-VERSION.zip`, for Sparkle and Homebrew) and Sparkle's update feed
(`appcast.xml`), and the Homebrew cask in
[raddatzk/homebrew-tap](https://github.com/raddatzk/homebrew-tap) is updated so users get
it with:

```bash
brew install --cask raddatzk/tap/pilcrow
```

People without Homebrew download the disk image from the release, open it and drag the app to
Applications.

The pipeline lives in [`scripts/`](../scripts), [`packaging/`](../packaging) and
[`.github/workflows/release.yml`](../.github/workflows/release.yml). It is modelled on
`../shareparty` and `../sshvault`.

pilcrow needs fewer pieces than those:
- No provisioning profiles, because it uses no keychain access group or App Group.
- No sandbox entitlements.
- Just Developer ID and the hardened runtime.

## Self-updates

pilcrow updates itself with **Sparkle 2**, like tapboard and shareparty (decided Dec 2026). It
reads `https://github.com/raddatzk/pilcrow/releases/latest/download/appcast.xml` once a day
("Check for updates every day" in Settings → General, on by default) and on "Check Now" there or
"Check for Updates…" in the icon's right-click menu.

- Every update is signed with pilcrow's own EdDSA key (see "Sparkle key" below). The app
  carries the public half as `SUPublicEDKey`; without it, and in every debug build, the
  updater stays off and Settings says "This build doesn't update itself".
- Sparkle compares `CFBundleVersion`, which is the commit count on `main`: it grows with every
  release. CI checks out the full history (`fetch-depth: 0`) for it.
- A Homebrew install updates through Sparkle as well; the cask says `auto_updates true`, so
  `brew upgrade` leaves it alone unless `--greedy`.
- Sparkle is a SwiftPM binary dependency (`Package.swift`, from 2.11.0), pinned in the
  committed `Package.resolved`. The builds use `--only-use-versions-from-resolved-file`, so they
  never rewrite it (a changed file would make the tree dirty and the version `-dirty`). After
  `swift package update`, commit the new `Package.resolved`.
- `scripts/build-app.sh` copies `Sparkle.framework` from the SwiftPM build into
  `Contents/Frameworks`; the executable finds it through the rpath
  `@executable_path/../Frameworks` (`linkerSettings` in `Package.swift`). The hardened
  runtime's library validation only loads frameworks signed by the same team, so the script
  re-signs Sparkle inside-out with pilcrow's identity: `Installer.xpc`, `Downloader.xpc` (with
  `--preserve-metadata=entitlements`), `Autoupdate`, `Updater.app`, the framework, then the app.

## Scripts

| Script | What it does |
| --- | --- |
| [`scripts/build-app.sh`](../scripts/build-app.sh) | Builds `swift build` (arm64), assembles `build/pilcrow.app` with `Sparkle.framework` in `Contents/Frameworks`, stamps the version (`git describe` / commit count, which Sparkle compares) and the Sparkle public key (`SPARKLE_PUBLIC_KEY`), and signs inside-out with the hardened runtime (Sparkle's helpers, the framework, the app). `IDENTITY` picks the identity: `Developer ID Application` (default, as released, with a secure `--timestamp`), `Apple Development`, or `-` (ad-hoc). `CONFIG=debug` gives a debug build. |
| [`scripts/release-app.sh`](../scripts/release-app.sh) | For a tag: runs the tests, builds with Developer ID, notarizes (`notarytool --wait`), staples, checks with Gatekeeper, zips to `build/pilcrow-VERSION.zip`, packages the stapled app as `build/pilcrow-VERSION.dmg` (`scripts/release-dmg.sh`), writes `build/appcast.xml` with Sparkle's `generate_appcast` (signed with the EdDSA key), renders the cask and commits it to the tap checkout. `--dry-run` skips the tag checks and uses the current checkout. Refuses to go on without a Sparkle public key in the build. |
| [`scripts/make-dmg.sh`](../scripts/make-dmg.sh) | The disk image window: the app on the left, the Applications link on the right, a background in pilcrow's colour with an arrow and "Drag pilcrow to Applications" (`packaging/dmg/background.swift`, 1x and 2x). The layout comes from [dmgbuild](https://github.com/dmgbuild/dmgbuild) (`packaging/dmg/settings.py`), which writes the window settings without Finder scripting, so it runs on CI; it is installed once into the venv `build/dmgbuild` at a pinned version. Mounts the image to check the app inside still verifies, then signs the image with the given identity. Used by `release-dmg.sh`. |
| [`scripts/release-dmg.sh`](../scripts/release-dmg.sh) | The release's disk image: `make-dmg.sh` with Developer ID on the stapled app, then notarize, staple and check with Gatekeeper. Used by `release-app.sh` and `attach-dmg.sh`. |
| [`scripts/attach-dmg.sh`](../scripts/attach-dmg.sh) | For a release that is already out: takes the app from its zip (nothing is rebuilt), makes the disk image with `release-dmg.sh` and uploads it to that release. Run by the **Disk image** workflow (Actions → Disk image → Run workflow, with the tag). |
| [`scripts/ci-signing.sh`](../scripts/ci-signing.sh) | CI only. `setup` imports the Developer ID identity into a temporary keychain and writes the notary API key and the Sparkle private key to files; `cleanup` removes them. It refuses to run outside a CI runner. |

`make test`, `make build`, `make run` and `make release-dry` wrap them.

**Device Control and signing.** macOS ties the Device Control permission to the app's
designated requirement (identity + bundle id). So `make build` signs with Developer ID by
default, just like the release. Dev builds and the installed app then share one grant.

An `Apple Development` or ad-hoc build is a different app as far as the permission is
concerned:
- It needs its own grant.
- An ad-hoc build loses that grant on every rebuild.

## One-time setup

### 1. Apple Developer

- A **Developer ID Application** certificate in the login keychain. It is already there for
  shareparty and sshvault.
- An **App Store Connect API key** with the *Developer* role. Note the Key ID and the
  Issuer ID.
  - You can reuse the one from shareparty/sshvault.
  - If you create a new one, download the `.p8` right away: Apple offers the download only
    once.

### 2. Sparkle key

Sparkle signs every update with an EdDSA key. pilcrow has its own, in the keychain account
`pilcrow` (separate from the sibling apps' keys), created 19 Dec 2026; its public half is the
default of `SPARKLE_PUBLIC_KEY` in `scripts/build-app.sh`. Without the public key builds don't update
themselves and `release-app.sh` (also the CI dry run) stops after the build.

Create it once on your Mac. The private key goes into the login keychain, the public key is
printed:

```bash
swift package resolve   # once, if .build/artifacts doesn't exist yet: fetches Sparkle's tools
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account pilcrow
```

- Put the printed public key into `scripts/build-app.sh` as the default of
  `SPARKLE_PUBLIC_KEY` and commit it (it is public). From then on every release build can
  update itself.
- Export the private key for CI, store it as the secret `SPARKLE_PRIVATE_KEY` (see "CI
  secrets"), then delete the file:
  `.build/artifacts/sparkle/Sparkle/bin/generate_keys --account pilcrow -x sparkle-private-key.txt`.
- **Don't lose it.** Without the private key no installed copy accepts an update again. Keep a
  backup: the exported text in a password manager. `generate_keys --account pilcrow -p` prints
  the public key again; `generate_keys --account pilcrow -f sparkle-private-key.txt` imports
  the private key on another Mac.

### 3. The Homebrew tap

`raddatzk/homebrew-tap` already exists. The cask is written to `Casks/pilcrow.rb`.

### 4. Local releases (not used)

Releases are cut only by CI. The script can also run locally, for debugging the pipeline;
it then needs the notary credentials as a keychain profile:

```bash
xcrun notarytool store-credentials pilcrow-notary \
  --key /path/to/AuthKey_XXXXXXXXXX.p8 --key-id KEY_ID --issuer ISSUER_ID
```

To reuse an existing profile, use `NOTARY_PROFILE=shareparty-notary scripts/release-app.sh …`.
Then, on a clean checkout at the tag, with the tap cloned alongside:

```bash
git checkout v0.1.0
scripts/release-app.sh v0.1.0 ../homebrew-tap   # test, build, notarize, staple, zip, disk image, appcast, render+commit cask
# the script prints the two publish commands (gh release create … dmg zip appcast.xml, git -C ../homebrew-tap push)
```

The Sparkle key comes from the login keychain (account `pilcrow`); `SPARKLE_KEY_FILE` points
at an exported one instead.

### 5. CI secrets

The workflow runs in the `release` GitHub Environment:

1. Add the secrets below to that environment (repo → Settings → Environments → `release`).
   They are the same values as for shareparty and sshvault, minus the provisioning
   profiles, plus pilcrow's own Sparkle key.
2. Restrict the environment's deployment refs to `v*` tags, and to `main` for dry runs.

| Secret | How to produce it |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Export the Developer ID Application identity (cert **+** private key) from Keychain Access as a `.p12`, then `base64 -i identity.p12 \| pbcopy`. |
| `DEVELOPER_ID_P12_PASSWORD` | The password you set when exporting the `.p12`. |
| `NOTARY_API_KEY_BASE64` | `base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy`. |
| `NOTARY_API_KEY_ID` | The API key's Key ID. |
| `NOTARY_API_ISSUER_ID` | The API key's Issuer ID. |
| `TAP_TOKEN` | A fine-grained PAT with **Contents: read and write** on `raddatzk/homebrew-tap`. |
| `SPARKLE_PRIVATE_KEY` | The contents of the file `generate_keys --account pilcrow -x` wrote (see "Sparkle key"). |

With the GitHub CLI, the Sparkle key goes straight from the exported file into the
environment, then the file is deleted:

```bash
gh secret set SPARKLE_PRIVATE_KEY --env release --repo raddatzk/pilcrow < sparkle-private-key.txt
rm sparkle-private-key.txt
```

These secrets never leave the job:
- `ci-signing.sh` puts them in a throwaway keychain with a random password and masks that
  password in the log.
- `cleanup` runs with `if: always()`.

**Runner:** pilcrow needs the macOS 27 SDK. The workflow runs on `xcode-27`, the arm64 image
with macOS 27 and Xcode 27. `macos-26` ships only Xcode 26. The workflow selects the newest
`Xcode_27*.app` and fails with a clear message if there is none.

## Cutting a release

1. Make sure `main` is green. The bundle version comes from the tag; `CFBundleVersion` is
   the commit count, which Sparkle compares.
2. Tag and push:

   ```bash
   git tag -a v0.1.0 -m "pilcrow 0.1.0"
   git push origin v0.1.0
   ```

3. The `Release` workflow runs on the tag:
   - tests,
   - Developer ID build,
   - notarization and staple,
   - the appcast,
   - a GitHub release with `pilcrow-0.1.0.dmg`, `pilcrow-0.1.0.zip` and `appcast.xml`,
   - and a cask commit pushed to the tap.
4. Verify: `brew update && brew install --cask raddatzk/tap/pilcrow`, and "Check for Updates…"
   in an older installed copy.

### Dry run

Trigger the workflow by hand (Actions → Release → *Run workflow*). It runs the whole path,
including real signing, notarization and the appcast, **without** publishing: no GitHub
release, no tap commit. The notarized disk image, zip and `appcast.xml` are kept as a workflow artifact
(`pilcrow-app`, 7 days).
