# Developing Sticco

## Build and run

Requires Xcode 16 or later (Swift 5.10+) on macOS 14+. The first build downloads [Sparkle](https://sparkle-project.org)
(in-app updates); if macOS asks for keychain access then, `swift build --disable-keychain` skips the credential lookup.

```bash
swift build && .build/debug/Sticco          # quick dev run (notifications need the bundled .app)
scripts/fetch-fonts.sh                      # optional: download the OFL fonts for the font themes
scripts/build-app.sh 0.1.0                  # → build/Sticco.app   (UNIVERSAL=1 for arm64 + x86_64)
scripts/make-dmg.sh 0.1.0                   # → build/Sticco-0.1.0.dmg
.build/debug/Sticco --snapshot /tmp/snap    # render every theme with sample notes to PNGs
swift scripts/make-icon.swift               # regenerate Resources/AppIcon.icns
```

## Project layout

```
Sources/Sticco/
  App/        app entry, menus, dashboard window, snapshot mode
  Model/      Note, Stage, line parser, JSON store (~/Library/Application Support/Sticco/notes.json)
  Settings/   preferences and UI strings (en / ko / ja)
  Theme/      theme manifest, built-in themes, font themes
  Views/      sticky note, dashboard, settings
  Windows/    one NSWindow per note
  Services/   alarms (UserNotifications), global ⌥⌘N hotkey, backups, Markdown export, update check and in-app updates
```

- **Add a UI language:** add a case to `AppLanguage` and a `Strings` table in `Settings/Strings.swift`.
- **Add a theme:** see [THEMES.md](THEMES.md). Built-ins live in `Theme/BuiltinThemes.swift` in the same JSON format.

## Releasing

Before the first release with in-app updates, make the update key pair and set its secret (see
[In-app updates](#in-app-updates)): Sticco's own releases fail without it.

1. Add the new version's section to [CHANGELOG.md](../CHANGELOG.md) (it becomes the GitHub release notes and the text
   of Sticco's update window) and update the "What's new" line in both READMEs.
2. Commit, then tag and push. CI commits the Homebrew cask to `main` after each release, so pull first, and push
   with `--atomic` so the tag isn't pushed without `main`:
   `git pull --rebase origin main && git tag -a v0.2.0 -m "Sticco 0.2.0" && git push --atomic origin main v0.2.0`.

Pushing a tag such as `v0.2.0` makes GitHub Actions:

- build a universal DMG, sign it with Developer ID and notarize it;
- sign the DMG for in-app updates and write `appcast.xml`, the feed Sparkle reads;
- publish a GitHub release with the DMG and `appcast.xml`, whose notes are that version's CHANGELOG section;
- commit the Homebrew cask for the new DMG (`Casks/sticco.rb`) to `main`.

Signing, notarization and the update feed run only when these repository secrets exist
(Settings → Secrets and variables → Actions):

| Secret | Value |
|---|---|
| `MACOS_CERT_P12` | Developer ID Application certificate + private key exported as .p12, then `base64 -i cert.p12` |
| `MACOS_CERT_PASSWORD` | the password chosen when exporting the .p12 |
| `NOTARY_KEY_P8` | App Store Connect API key (Users and Access → Integrations, role Developer), `base64 -i AuthKey_XXXX.p8` |
| `NOTARY_KEY_ID` | that key's ID |
| `NOTARY_ISSUER_ID` | the issuer ID shown above the keys list |
| `SPARKLE_PRIVATE_KEY` | the private key for in-app updates (see below) |

To sign and notarize locally instead:

```bash
xcrun notarytool store-credentials sticco   # once; asks for Apple ID, team ID, app-specific password
SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/make-dmg.sh 0.1.0
scripts/notarize.sh 0.1.0
```

### In-app updates

Sticco asks GitHub once a day whether a newer release exists (`UpdateChecker`). When the user clicks the update notice
or **Check for Updates…**, Sparkle reads `releases/latest/download/appcast.xml`, shows the release notes, downloads the
DMG, checks its EdDSA signature against the public key inside the app, and installs it. Sparkle's own scheduled checks
are off.

The key pair is made once. `generate_keys` keeps the private key in your login keychain and prints the public key:

```bash
.build/artifacts/sparkle/Sparkle/bin/generate_keys
```

Put the public key in `Resources/sparkle-public-key.txt` and commit it. Then give CI the private key, exported to a
temporary folder that is deleted afterwards:

```bash
DIR="$(mktemp -d)"
.build/artifacts/sparkle/Sparkle/bin/generate_keys -x "$DIR/key.txt" && gh secret set SPARKLE_PRIVATE_KEY < "$DIR/key.txt"
rm -rf "$DIR"
```

Keep a backup of the private key (for example in your password manager). Without it, installed copies can no longer
be updated from inside the app. Builds without `Resources/sparkle-public-key.txt` have in-app updates off; their update
notice opens the release page. A release of Sticco fails if the public key is missing, or if the secret is missing or
doesn't match it.

To try an update before releasing, build an old copy and a signed new DMG that use a feed on this Mac (the feed is
signed with the key in your keychain):

```bash
export SPARKLE_FEED_URL=http://127.0.0.1:8000/appcast.xml
BUILD_NUMBER=1 scripts/build-app.sh 0.0.1 && ditto build/Sticco.app /tmp/sticco-old/Sticco.app
BUILD_NUMBER=2 scripts/build-app.sh 0.0.2 && scripts/make-dmg.sh 0.0.2
DOWNLOAD_URL=http://127.0.0.1:8000/Sticco-0.0.2.dmg scripts/make-appcast.sh 0.0.2
(cd build && python3 -m http.server 8000 --bind 127.0.0.1)
```

Quit your own Sticco first (a second copy with the same bundle identifier hands over to it and quits), then open
`/tmp/sticco-old/Sticco.app` and choose **Check for Updates…**. Local builds are ad-hoc signed without the
hardened runtime: with it, library validation would refuse the ad-hoc signed Sparkle.framework.

### Homebrew

`Casks/sticco.rb` makes this repository a Homebrew tap. CI rewrites it for each release with
`scripts/update-cask.sh <version> <dmg>`. Install with:

```bash
brew tap tail-s/sticco https://github.com/tail-s/sticco
brew trust --cask tail-s/sticco/sticco
brew install --cask tail-s/sticco/sticco
```

### Opening a build that isn't notarized

Local builds and CI artifacts from branch pushes aren't notarized. Open one via **System Settings → Privacy & Security →
Open Anyway**, or run `xattr -dr com.apple.quarantine /Applications/Sticco.app`.
