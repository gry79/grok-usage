# Grok Usage

[![CI](https://github.com/gry79/grok-usage/actions/workflows/ci.yml/badge.svg)](https://github.com/gry79/grok-usage/actions/workflows/ci.yml)

A small macOS menu bar app that shows the signed-in account's Grok subscription usage, as a percent, and when that allowance resets.

It is an accessory app: no Dock icon, only a menu bar item. The item shows a monochrome mark and the current usage percent. Clicking it opens a dark detail card modelled on the grok.com usage dashboard.

<img src="docs/images/screenshot.jpg" alt="Grok Usage menu bar popover" width="360">

This project is unofficial. It is not affiliated with xAI.

## Risks

The usage and subscription endpoints below are undocumented. xAI can change or remove them without notice, and a working login does not guarantee that billing data will keep coming back in this shape. Treat the numbers as best-effort.

There is no official third-party "Sign in with xAI" program. The app talks to the real OIDC server at `https://auth.x.ai` and reuses the public Grok CLI client id `b1a00492-073a-47ea-816f-4c329264a828`. That id is not a secret; it is the same public client community tools already use because `accounts.x.ai` rejects loopback OAuth from other clients. The consent screen may say Grok CLI or Grok Build.

The app keeps its own tokens. It never reads or writes `~/.grok/auth.json`. Refresh tokens can rotate, so sharing the CLI's token file would let one client invalidate the other.

## What the menu bar shows

The icon is a template image so macOS tints it for light and dark menu bars. The percent sits beside it (`6%`, or `<1%` when usage is above zero and below half a percent).

The popover is a dark rounded card:

- Plan name, for example `Premium`, and the renewal date (`Renews 13.10.2027`). The name comes from `dominantPlan.surfaceNames.SURFACE_DISPLAY` on `https://grok.com/rest/subscriptions`. The renewal date is `billingPeriodEnd` on the newest active subscription.
- A large `6% used`, with `Resets 01.12.2026 17:58` on the right. The percent is `config.creditUsagePercent` from the credits billing payload. A missing percent is treated as 0. The reset instant is `config.currentPeriod.end`, then `config.billingPeriodEnd`. Both values are full timestamps (time of day, seconds, and a timezone offset). The popover shows them in the local time zone. The default reset pattern keeps minutes and drops seconds. The default renewal pattern shows the calendar date. Change either pattern in `config.json`; the next poll or **Refresh now** picks it up.
- A thin segmented bar. Chat is `#905AFE`, Voice is teal `#14B8A6`, Grok Bot is `#FF9800`, and Grok Build is `#0D84FE`. Any other product is grey. These are fixed sRGB values in light and dark mode. The billing keys `Cursor`, `GrokCursor`, and `10` are the former Cursor product and display as `Grok Build`. If a payload contains more than one of those keys, their percents are added into that one legend row. An unknown key such as `GrokImagine` is shown as `Grok Imagine`. Segments and the legend are ordered by share, largest first. Equal shares follow Chat, Voice, Grok Bot, then the other known products.
- A legend such as `Chat 1%  Voice 1%  Grok Bot 1%`, or `Grok Build 20%  Chat 4%  Grok Bot 2%` when the shares differ.
- A footer derived from the period type. `USAGE_PERIOD_TYPE_WEEKLY` becomes `Weekly included usage`. Monthly and daily types have their own labels. If the type is missing, the app infers weekly or monthly from the period length, otherwise it says `Included usage`.
- The last successful update time, or an error line when the latest refresh failed. The last good snapshot stays on screen during a transient error.

When you are signed out, the card has a **Sign in** button. That starts browser sign-in. While it is in progress the card says **Waiting for browser sign-in…** and offers **Cancel**. If the loopback port is busy or the browser does not return, the card switches to a device code, shows that code with **Copy code**, and opens the verification page.

The same actions sit under the card, and a right-click (or Control-click) on the menu bar item opens them as a menu:

- **Refresh now**
- **Launch at login** (toggle, via `SMAppService.mainApp`)
- **Sign in** or **Sign out**
- **Quit**

## Login

Sign-in is in the system browser.

1. Authorization code + PKCE (`S256`) against `https://auth.x.ai/oauth2/authorize`, with `plan=generic`. Without that parameter, `accounts.x.ai` rejects the loopback flow. The redirect is `http://127.0.0.1:56121/callback`. The host, port, and path live in `OAuthEndpoints` so they can be changed in one place. This client id is registered for that exact redirect, so a random port is not used as a fallback.
2. If the loopback port cannot be bound, or the browser does not return within three minutes, the app switches to the device-code grant (RFC 8628) at `https://auth.x.ai/oauth2/device/code`. It shows the user code, a copy button, and opens the verification page.

The client id above is the default. Set `oauthClientId` in `config.json` to override it. Leave the key out to keep the built-in value. Sign-in steps are appended to `~/.grok-usage/grok-usage.log` without tokens, authorization codes, or PKCE verifiers.

Scopes match the Grok CLI device login: `openid profile email offline_access grok-cli:access api:access conversations:read conversations:write workspaces:read workspaces:write`.

The access token is refreshed about five minutes before it expires. A usage request that returns HTTP 401 is retried once after a refresh. The saved session is deleted only after three consecutive authorization failures. Network errors and HTTP 5xx responses do not count. Sign-out revokes the refresh token and the access token, then deletes the local file. Revocation failures are ignored.

Tokens are not logged. Credential descriptions omit them.

## Data sources

Each refresh, while signed in:

1. `GET https://cli-chat-proxy.grok.com/v1/billing?format=credits` with the bearer token and the CLI-style headers the reference menu bar client sends: `User-Agent: xai-grok-cli/0.2.111`, `x-grok-client-version`, `x-grok-client-mode: cli`, `x-grok-client-identifier: grok-usage-menubar`. The version string is a constant in `GrokAPI.swift`. Bump it if the proxy starts rejecting it.
2. `GET https://grok.com/rest/subscriptions` for the plan label and renewal date (`Origin` and `Referer` set to `https://grok.com`).

Only if the plan label is still missing:

3. `GET https://cli-chat-proxy.grok.com/v1/settings`, reading `subscription_tier_display`.
4. `GET https://cli-chat-proxy.grok.com/v1/user?include=subscription`, reading `subscriptionTier`.

Unknown tier and product strings are shown raw. Parsing accepts missing fields, integer or string percents, and timestamps with more than three fractional digits.

A normal poll is two requests. The default interval is 5 minutes (`pollIntervalSeconds` defaults to 300 and cannot be set below 60). `config.json` is read from disk on every poll and on **Refresh now**, and the timer is rescheduled from that value, so an edit applies without restarting the app. The app also refreshes when the Mac wakes from sleep.

## Updates

Updates use [Sparkle 2](https://sparkle-project.org) (`SPUStandardUpdaterController`). The feed is the `appcast.xml` asset on the latest GitHub Release:

`https://github.com/gry79/grok-usage/releases/latest/download/appcast.xml`

That URL stays on the newest release, and the same release carries the stapled zip Sparkle installs. A GitHub Pages site would be a second publish step for a file the release workflow already uploads.

Sparkle compares `CFBundleVersion` (`sparkle:version` in the appcast) with the running app. `./build.sh` sets that from the tag: `v1.0.7` becomes `1.0.7`, and `v1.0.8` becomes `1.0.8`. Each tag has to produce a higher `CFBundleVersion` than the one already shipped. Plain `vX.Y.Z` tags do.

`config.json` is read on launch, on every usage poll, and on **Refresh now**. A changed value is applied then, so the app does not need a restart.

| Key | Default | Sparkle setting |
| --- | --- | --- |
| `updateCheck` | `true` | `automaticallyChecksForUpdates` |
| `updateCheckIntervalHours` | `6` (minimum `1`) | `updateCheckInterval`, in seconds |
| `automaticallyDownloadsUpdates` | `false` | `automaticallyDownloadsUpdates` |

With `automaticallyDownloadsUpdates` left false, Sparkle's standard window asks before it downloads and again before it installs. Set it to `true` to download in the background while automatic checks are on. Installation still uses that window.

The row directly above **Quit** is **Check for Updates…**. It calls Sparkle's `checkForUpdates`, including when `updateCheck` is false. Sparkle's own window shows progress and the result.

**Launch at login** stays registered across a Sparkle update of the copy in `/Applications`. `SMAppService.mainApp` is tied to the bundle id `com.gry79.grok-usage`, that path, and the Developer ID team, and an in-place update keeps all three. If the updated app is a different copy, the app moves, or the signature changes between ad-hoc and Developer ID, macOS can drop the login item. Toggle **Launch at login** off and on again.

## Files

Everything lives under `~/.grok-usage/` (override with `GROK_USAGE_HOME`). The directory is mode `0700`. Files are mode `0600`, applied again on every write. Symlinks are refused so a credential write cannot be redirected.

| Path | Purpose |
| --- | --- |
| `config.json` | `{"pollIntervalSeconds":300}`. Created with that default the first time it is missing. Optional `oauthClientId` overrides the built-in public client id `b1a00492-073a-47ea-816f-4c329264a828`. Optional `dateFormat` (default `dd.MM.yyyy HH:mm`) formats the reset line, and optional `renewalDateFormat` (default `dd.MM.yyyy`) formats the renewal line. Both are Unicode date patterns, shown in the local time zone. Month names follow the Mac's language. An empty or unusable pattern falls back to that default. Optional `updateCheck` (default `true`), `updateCheckIntervalHours` (default `6`, minimum `1`), and `automaticallyDownloadsUpdates` (default `false`) control Sparkle. They are re-read on every poll and on **Refresh now**. A corrupt file is left as-is and the defaults are used until it parses again. |
| `credentials.json` | Access token, refresh token, expiry. Not the Keychain, by choice. Not `~/.grok/auth.json`. |
| `cache.json` | Last successful usage snapshot, shown immediately on the next launch. |
| `grok-usage.log` | Auth steps. Tokens and authorization codes are not written. |

## Download and install

Download the latest DMG from the [Releases](https://github.com/gry79/grok-usage/releases) page. Open it and drag **Grok Usage** onto the Applications folder.

A release built without a Developer ID certificate is ad-hoc signed. macOS quarantines that download. The first time you open it, use one of these:

- Right-click the app and choose **Open**, then confirm.
- **System Settings → Privacy & Security → Open Anyway**.
- Clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine "/Applications/Grok Usage.app"
```

A notarized release, when the signing secrets below are configured, opens without those steps. The app still has no Dock icon. It appears in the menu bar.

Check the download if you want to:

```bash
cd ~/Downloads
shasum -a 256 -c GrokUsage-1.0.0.dmg.sha256
```

The checksum file is attached to the same release. Replace the file name with the version you downloaded.

## Build and install

Requirements: macOS 14 or later, and the Swift command-line tools (`xcode-select --install`). The only third-party package is Sparkle 2.10.1, pinned in `Package.swift`.

```bash
git clone https://github.com/gry79/grok-usage.git
cd grok-usage
./build.sh
```

`build.sh` runs `swift build -c release`, assembles `build/Grok Usage.app` (Info.plist with `LSUIElement`, the English string catalog compiled to `en.lproj/Localizable.strings`, the menu bar PDF, and the app icon), copies `Sparkle.framework` into `Contents/Frameworks`, and ad-hoc signs the bundle from the inside out. With Xcode 26 or newer it compiles `App/AppIcon.icon` with `actool` into `Assets.car` and sets `CFBundleIconName` to `AppIcon`. Without that `actool`, it prints a warning and still builds, using `AppIcon.icns` (`CFBundleIconFile`) for macOS 14 and 15.

`VERSION=v1.2.3 ./build.sh` writes that version into the built app (`CFBundleShortVersionString` `1.2.3`, and `CFBundleVersion` derived as period-separated integers). The source `App/Info.plist` stays at `1.0.0`. `./scripts/make_dmg.sh` then packs `dist/GrokUsage-1.2.3.dmg` with an Applications symlink and a `.sha256` file. That script needs `hdiutil`, so it runs on a Mac.

Install and open:

```bash
cp -R "build/Grok Usage.app" /Applications/
open "/Applications/Grok Usage.app"
```

The first launch of an ad-hoc signed app may need a right-click → Open. **Launch at login** uses `SMAppService` and is more reliable once the app is in `/Applications`. If registration fails, the card says so. A later Developer ID update of that same copy keeps the login item. See [Updates](#updates).

You can also open `Package.swift` in Xcode. The String Catalog is `Sources/GrokUsage/Resources/Localizable.xcstrings` (English source language). `./build.sh` is the path that produces the `.app` without Xcode; it converts the catalog with `scripts/xcstrings_to_strings.py`.

Tests, including on a non-Mac:

```bash
swift test
```

Pull requests and pushes to `main` run `swift build` and `swift test` on a `macos-26` runner. The workflow selects the latest stable Xcode on that image.

## Releasing

After the change is on `main`, tag it and push the tag. The tag must start with `v`.

```bash
git checkout main
git pull
git tag v1.0.0
git push origin v1.0.0
```

That runs the Release workflow. `./build.sh` writes the tag into `CFBundleShortVersionString` and `CFBundleVersion`. When the Developer ID secrets below are set, `scripts/sign_and_notarize.sh` signs Sparkle from the inside out (XPC services, `Autoupdate`, `Updater.app`, the framework, then the app), with the hardened runtime and a timestamp, and without `codesign --deep`. Notarization staples the `.app`. `scripts/make_sparkle_archive.sh` then packs that app with `ditto -c -k --keepParent`, signs the zip with Sparkle's `sign_update`, and writes `appcast.xml`. `scripts/make_dmg.sh` still builds the DMG. The GitHub Release gets the DMG, the zip, both SHA-256 files, and `appcast.xml`. You can also start the workflow from the Actions tab and pass the same tag.

`sparkle:version` is `CFBundleVersion`. `sparkle:shortVersionString` is the marketing version. `sparkle:minimumSystemVersion` is `14.0`. The release-notes link is the GitHub release page for that tag. The enclosure URL is `https://github.com/gry79/grok-usage/releases/download/<tag>/GrokUsage-<version>.zip`.

To see an update offered, ship `v1.0.7` (install that build into `/Applications`), then ship `v1.0.8`. On the `1.0.7` app, choose **Check for Updates…**. Sparkle offers `1.0.8`.

### Sparkle EdDSA keys

Do this once, on a Mac, before the first Sparkle release. The private key stays out of the repo and out of the workflow log.

1. Download the pinned Sparkle 2.10.1 tools:

```bash
git clone https://github.com/gry79/grok-usage.git
cd grok-usage
swift build -c release --product GrokUsage
```

2. Run `generate_keys` from that download. It stores the private key in the login Keychain and prints the public key:

```bash
GEN="$(find .build -type f -name generate_keys ! -path '*/old_dsa_scripts/*' | head -n 1)"
"$GEN"
```

3. Paste the public key into `App/Info.plist` line 38, replacing `REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY`. That line is the `<string>` directly under `<key>SUPublicEDKey</key>`. Commit the plist. To print the public key again later, run `"$GEN" -p`.

4. Export the private key. The destination file must not already exist:

```bash
"$GEN" -x "$HOME/sparkle-ed-private-key"
```

5. On GitHub, open **Settings → Secrets and variables → Actions → New repository secret**. Name it `SPARKLE_ED_PRIVATE_KEY`. Paste the whole file. Then delete the file:

```bash
rm -P "$HOME/sparkle-ed-private-key"
```

The release job stops with an error if that secret is missing, or if `SUPublicEDKey` is still the placeholder. It passes the secret to `sign_update --ed-key-file` and does not print it.

The DMG is ad-hoc signed unless these repository secrets are all set. They are not stored in the repo. Sparkle updates of an ad-hoc build are not a substitute for the Developer ID signature below.

| Secret | Purpose |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | Base64 of a Developer ID Application `.p12` that includes the private key. Spaces and line breaks in the secret are ignored. |
| `MACOS_CERTIFICATE_PASSWORD` | Password for that `.p12`. |
| `APPLE_TEAM_ID` | Apple team id. |
| `SPARKLE_ED_PRIVATE_KEY` | EdDSA private key from `generate_keys -x`. Required. The workflow fails if it is missing and does not print it. |

Notarization also needs one of these sets. If they are missing, the workflow still signs with the Developer ID and skips `notarytool`.

| Secret | Purpose |
| --- | --- |
| `APPLE_ID` | Apple ID for `notarytool`. |
| `APPLE_APP_PASSWORD` | App-specific password for that Apple ID. |
| `APPLE_API_KEY_ID` | App Store Connect API key id. |
| `APPLE_API_ISSUER_ID` | API key issuer id. |
| `APPLE_API_KEY` | Base64 of the `AuthKey_….p8` file. |

Create the base64 values on a Mac with `base64 -i Certificate.p12` and `base64 -i AuthKey_XXXX.p8`. Add them under **Settings → Secrets and variables → Actions**. The release job asks for `contents: write` so it can publish the release. Under **Settings → Actions → General → Workflow permissions**, choose **Read and write permissions**. A repository locked to read-only tokens ignores the write request and the release step cannot upload the DMG.

## Menu bar artwork

The menu bar item and the popover use the Grok mark from [homarr-labs/dashboard-icons](https://github.com/homarr-labs/dashboard-icons): [grok.svg](https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/grok.svg) and [grok-dark.svg](https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/grok-dark.svg). The two files are the same shape; fills are stripped to plain black and stored as `Sources/GrokUsage/Resources/GrokMark.svg` plus a vector `GrokMark.pdf`. The app loads the PDF with `isTemplate = true`, so macOS tints it for light and dark menu bars and for the highlighted state. The mark is 16 points tall and keeps the source aspect ratio. `build.sh` copies that PDF into the app bundle.

macOS 26 masks the icon itself. `App/AppIcon.icon` is an Icon Composer bundle: `icon.json` plus full-bleed PNG layers in `Assets/`. The background is an opaque dark gradient that reaches the edges of the 1024 canvas. The foreground is the white Grok mark and the usage ring (Cursor blue `#1D82F5`, Chat purple, Grok Bot orange, Grok Build teal) on a faint grey track. The layers are PNG, not SVG: Icon Composer drops the strokes, dashes, and transforms the ring is drawn with, which left Finder showing only the dark background. The foreground layer is listed before the opaque background so the mark is not covered. There is no drawn squircle and no transparent padding, so Finder does not put the artwork inside a second gray frame. The mark and ring are scaled from the older 824-point grid onto that full canvas.

![Grok Usage icon layers, before the system mask](Sources/GrokUsage/Resources/AppIcon/AppIcon-tahoe-preview.png)

`AppIcon.icns` remains the fallback for macOS 14 and 15. It is the same artwork on Apple's older squircle grid (about 824 pixels on a 1024 canvas, with a soft shadow), from `Sources/GrokUsage/Resources/AppIcon/AppIcon.svg`.

There is still no Dock icon while the app is running, because `LSUIElement` is true.

Regenerate both from the drawings:

```bash
./scripts/make_app_icon.sh
```

That script needs `rsvg-convert` (`brew install librsvg` on macOS, `librsvg2-bin` on Debian or Ubuntu). It rewrites the Icon Composer layer PNGs and the legacy `.icns`. On macOS it packs the `.icns` with `iconutil`. Elsewhere it writes a PNG-based `.icns`. `./build.sh` does not need `rsvg-convert`; it needs Xcode 26 or newer only for `Assets.car`.

After installing a new build, Finder may keep the old picture. Copy the app into `/Applications` again, or run `killall Finder`, then look at the large preview. The icon should be the dark gradient itself, not a dark tile inside a light gray squircle.

The Grok logo is a trademark of xAI. This project is not affiliated with or endorsed by xAI.

## Layout

- `GrokUsageCore` — parsing, config, credential files, OAuth requests, `AuthProvider` / `XaiOAuthProvider`, `UsageService`. Foundation only.
- `GrokUsage` — menu bar, popover, loopback redirect, launch-at-login. AppKit and SwiftUI.
- `App/Info.plist` — `LSUIElement` is true, so there is no Dock icon. `CFBundleIconName` is `AppIcon` (Icon Composer, macOS 26). `CFBundleIconFile` is `AppIcon` (the `.icns` fallback).
- `build.sh` — the Xcode-free `.app` build.

UI strings go through `L.tr` / `L.format` and the String Catalog. A test fails if a new literal is missing from the catalog.

## What has been checked

On macOS, the owner built the app with `./build.sh`, signed in, and confirmed the popover layout and that the usage numbers match grok.com.

`swift test` covers the core library on Linux: billing and subscription parsing, the 0-percent default, microsecond timestamps, plan-name fallback order, config clamp and re-read, `0600`/`0700` permissions, symlink refusal, refusal of `~/.grok/auth.json`, PKCE (RFC 7636 test vector), the authorize URL (`plan=generic`, fixed redirect, no client secret), token rotation when `refresh_token` is omitted, device-code poll states, the usage service's single 401 retry, and session clear only on the third auth failure. `GrokUsage --help` runs on that same Linux build.

The Icon Composer layers are PNG. CI compiles them with `actool`, renders the built app's icon, and checks that the picture contains the white mark and the colored ring. That rendered PNG is uploaded as the `app-icon-rendered` artifact.

## References

Endpoints and header sets were read from public sources, not invented:

- `https://auth.x.ai/.well-known/openid-configuration` (authorize, device code, token, userinfo, revoke; PKCE S256; public clients).
- [kDolphin/grok-usage](https://github.com/kDolphin/grok-usage) (MIT): device-code login, CLI billing headers, `creditUsagePercent` and `productUsage`.
- [pi-xai-supergrok](https://github.com/preinpost/pi-xai-supergrok) and OpenCode's xAI plugin: loopback `http://127.0.0.1:56121/callback` and `plan=generic`.
- [AstroQore/vibe-bar](https://github.com/AstroQore/vibe-bar): `GrokSubscriptionsFetcher` and `GrokCreditsBillingFetcher` (`SURFACE_DISPLAY`, active subscription, credits JSON).
