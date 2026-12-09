# Releasing pilcrow

A release produces `pilcrow.app` as a signed, notarized, stapled arm64 bundle. It is
published as a GitHub release asset (`pilcrow-VERSION.zip`), and the Homebrew cask in
[raddatzk/homebrew-tap](https://github.com/raddatzk/homebrew-tap) is updated so users get
it with:

```bash
brew install --cask raddatzk/tap/pilcrow
```

The pipeline lives in [`scripts/`](../scripts), [`packaging/`](../packaging) and
[`.github/workflows/release.yml`](../.github/workflows/release.yml). It is modelled on
`../shareparty` and `../sshvault`.

pilcrow needs fewer pieces than those:
- No provisioning profiles, because it uses no keychain access group or App Group.
- No sandbox entitlements.
- Just Developer ID and the hardened runtime.

## Scripts

| Script | What it does |
| --- | --- |
| [`scripts/build-app.sh`](../scripts/build-app.sh) | Builds `swift build` (arm64), assembles `build/pilcrow.app`, stamps the version (`git describe` / commit count) and runs codesign with the hardened runtime. `IDENTITY` picks the identity: `Developer ID Application` (default, as released, with a secure `--timestamp`), `Apple Development`, or `-` (ad-hoc). `CONFIG=debug` gives a debug build. |
| [`scripts/release-app.sh`](../scripts/release-app.sh) | For a tag: runs the tests, builds with Developer ID, notarizes (`notarytool --wait`), staples, checks with Gatekeeper, zips to `build/pilcrow-VERSION.zip`, renders the cask and commits it to the tap checkout. `--dry-run` skips the tag checks and uses the current checkout. |
| [`scripts/ci-signing.sh`](../scripts/ci-signing.sh) | CI only. `setup` imports the Developer ID identity and the notary API key into a temporary keychain; `cleanup` removes them. It refuses to run outside a CI runner. |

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

### 2. The Homebrew tap

`raddatzk/homebrew-tap` already exists. The cask is written to `Casks/pilcrow.rb`.

### 3. Local releases (not used)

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
scripts/release-app.sh v0.1.0 ../homebrew-tap   # test, build, notarize, staple, zip, render+commit cask
# the script prints the two publish commands (gh release create …, git -C ../homebrew-tap push)
```

### 4. CI secrets

The workflow runs in the `release` GitHub Environment:

1. Add the secrets below to that environment (repo → Settings → Environments → `release`).
   They are the same values as for shareparty and sshvault, minus the provisioning
   profiles.
2. Restrict the environment's deployment refs to `v*` tags, and to `main` for dry runs.

| Secret | How to produce it |
| --- | --- |
| `DEVELOPER_ID_P12_BASE64` | Export the Developer ID Application identity (cert **+** private key) from Keychain Access as a `.p12`, then `base64 -i identity.p12 \| pbcopy`. |
| `DEVELOPER_ID_P12_PASSWORD` | The password you set when exporting the `.p12`. |
| `NOTARY_API_KEY_BASE64` | `base64 -i AuthKey_XXXXXXXXXX.p8 \| pbcopy`. |
| `NOTARY_API_KEY_ID` | The API key's Key ID. |
| `NOTARY_API_ISSUER_ID` | The API key's Issuer ID. |
| `TAP_TOKEN` | A fine-grained PAT with **Contents: read and write** on `raddatzk/homebrew-tap`. |

These secrets never leave the job:
- `ci-signing.sh` puts them in a throwaway keychain with a random password and masks that
  password in the log.
- `cleanup` runs with `if: always()`.

**Runner:** pilcrow needs the macOS 27 SDK. The workflow runs on `xcode-27`, the arm64 image
with macOS 27 and Xcode 27. `macos-26` ships only Xcode 26. The workflow selects the newest
`Xcode_27*.app` and fails with a clear message if there is none.

## Cutting a release

1. Make sure `main` is green. The bundle version comes from the tag; `CFBundleVersion` is
   the commit count.
2. Tag and push:

   ```bash
   git tag -a v0.1.0 -m "pilcrow 0.1.0"
   git push origin v0.1.0
   ```

3. The `Release` workflow runs on the tag:
   - tests,
   - Developer ID build,
   - notarization and staple,
   - a GitHub release with `pilcrow-0.1.0.zip`,
   - and a cask commit pushed to the tap.
4. Verify: `brew update && brew install --cask raddatzk/tap/pilcrow`.

### Dry run

Trigger the workflow by hand (Actions → Release → *Run workflow*). It runs the whole path,
including real signing and notarization, **without** publishing: no GitHub release, no tap
commit. The notarized zip is kept as a workflow artifact (`pilcrow-app`, 7 days).
