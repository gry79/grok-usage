# Grok Usage

A small macOS menu bar app that shows the signed-in account's Grok subscription usage, as a percent, and when that allowance resets.

It is an accessory app: no Dock icon, only a menu bar item. The item shows a monochrome mark and the current usage percent. Clicking it opens a dark detail card modelled on the grok.com usage dashboard.

This project is unofficial. It is not affiliated with xAI.

## Risks

The usage and subscription endpoints below are undocumented. xAI can change or remove them without notice, and a working login does not guarantee that billing data will keep coming back in this shape. Treat the numbers as best-effort.

There is no official third-party "Sign in with xAI" program. The app talks to the real OIDC server at `https://auth.x.ai` and reuses the public Grok CLI client id `b1a00492-073a-47ea-816f-4c329264a828`. That id is not a secret; it is the same public client community tools already use because `accounts.x.ai` rejects loopback OAuth from other clients. The consent screen may say Grok CLI or Grok Build.

The app keeps its own tokens. It never reads or writes `~/.grok/auth.json`. Refresh tokens can rotate, so sharing the CLI's token file would let one client invalidate the other.

## What the menu bar shows

The icon is a template image so macOS tints it for light and dark menu bars. The percent sits beside it (`6%`, or `<1%` when usage is above zero and below half a percent).

The popover is a dark rounded card:

- Plan name, for example `Premium`, and the renewal date (`Renews 13 Oct 2027`). The name comes from `dominantPlan.surfaceNames.SURFACE_DISPLAY` on `https://grok.com/rest/subscriptions`. The renewal date is `billingPeriodEnd` on the newest active subscription.
- A large `6% used`, with `Resets 1 Dec` on the right. The percent is `config.creditUsagePercent` from the credits billing payload. A missing percent is treated as 0. The reset date is `config.currentPeriod.end`, then `config.billingPeriodEnd`.
- A thin segmented bar. Chat is purple, Grok Build is teal, Grok Bot is orange, Cursor is blue, and any other product is grey. Unknown product keys are shown as returned. Segments and the legend are ordered by share, largest first.
- A legend such as `Cursor 20%  Chat 4%  Grok Bot 2%  Grok Build 1%`.
- A footer derived from the period type. `USAGE_PERIOD_TYPE_WEEKLY` becomes `Weekly included usage`. Monthly and daily types have their own labels. If the type is missing, the app infers weekly or monthly from the period length, otherwise it says `Included usage`.
- The last successful update time, or an error line when the latest refresh failed. The last good snapshot stays on screen during a transient error.

When you are signed out, the card has a **Sign in** button. That starts browser sign-in. While it is in progress the card says **Waiting for browser sign-in…** and offers **Cancel**. If the loopback port is busy or the browser does not return, the card switches to a device code, shows that code with **Copy code**, and opens the verification page.

The same actions sit under the card, and a right-click (or Control-click) on the menu bar item opens them as a menu:

- **Refresh now**
- **Launch at login** (toggle, via `SMAppService.mainApp`)
- **Sign in** or **Sign out**
- **Quit**

Hold the Option key to reveal **Save probe responses** in the popover.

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

## Files

Everything lives under `~/.grok-usage/` (override with `GROK_USAGE_HOME`). The directory is mode `0700`. Files are mode `0600`, applied again on every write. Symlinks are refused so a credential write cannot be redirected.

| Path | Purpose |
| --- | --- |
| `config.json` | `{"pollIntervalSeconds":300}`. Created with that default the first time it is missing. Optional `oauthClientId` overrides the built-in public client id `b1a00492-073a-47ea-816f-4c329264a828`. A corrupt file is left as-is and the default interval is used until it parses again. |
| `credentials.json` | Access token, refresh token, expiry. Not the Keychain, by choice. Not `~/.grok/auth.json`. |
| `cache.json` | Last successful usage snapshot, shown immediately on the next launch. |
| `grok-usage.log` | Auth steps. Tokens and authorization codes are not written. |
| `probe/` | Redacted endpoint bodies from **Save probe responses** or `--probe`. |

## Probe

The field names above are taken from community clients and can be wrong for a given account. To capture what your account actually returns:

- In the app, hold Option and choose **Save probe responses**.
- Or run `GrokUsage --probe` from a terminal.

Both write redacted JSON to `~/.grok-usage/probe/` (`billing.json`, `subscriptions.json`, `user.json`, `settings.json`, and `manifest.json`). Token-like fields, emails, and JWTs are replaced with `<redacted>`. Usage percents and plan strings are kept. The probe does not clear the session. If the access token is inside the refresh window, the refresh token is rotated and saved first.

Check, in particular, the Premium tier string, the Grok Bot product key, and whether `creditUsagePercent` matches the grok.com usage page.

## Build and install

Requirements: macOS 14 or later, and the Swift command-line tools (`xcode-select --install`). No third-party packages.

```bash
git clone https://github.com/gry79/grok-usage.git
cd grok-usage
./build.sh
```

`build.sh` runs `swift build -c release`, assembles `build/Grok Usage.app` (Info.plist with `LSUIElement`, the English string catalog compiled to `en.lproj/Localizable.strings`, and the menu bar PDF), and ad-hoc signs the bundle.

Install and open:

```bash
cp -R "build/Grok Usage.app" /Applications/
open "/Applications/Grok Usage.app"
```

The first launch of an ad-hoc signed app may need a right-click → Open. **Launch at login** uses `SMAppService` and is more reliable once the app is in `/Applications`. If registration fails, the card says so.

You can also open `Package.swift` in Xcode. The String Catalog is `Sources/GrokUsage/Resources/Localizable.xcstrings` (English source language). `./build.sh` is the path that produces the `.app` without Xcode; it converts the catalog with `scripts/xcstrings_to_strings.py`.

Tests, including on a non-Mac:

```bash
swift test
```

## Menu bar artwork

The menu bar item and the popover use the Grok mark from [homarr-labs/dashboard-icons](https://github.com/homarr-labs/dashboard-icons): [grok.svg](https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/grok.svg) and [grok-dark.svg](https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/svg/grok-dark.svg). The two files are the same shape; fills are stripped to plain black and stored as `Sources/GrokUsage/Resources/GrokMark.svg` plus a vector `GrokMark.pdf`. The app loads the PDF with `isTemplate = true`, so macOS tints it for light and dark menu bars and for the highlighted state. The mark is about 16 points tall and keeps the source aspect ratio. If the PDF is missing from the bundle, the app falls back to the SF Symbol `sparkle`.

The Grok logo is a trademark of xAI. This project is not affiliated with or endorsed by xAI.

## Layout

- `GrokUsageCore` — parsing, config, credential files, OAuth requests, `AuthProvider` / `XaiOAuthProvider`, `UsageService`, probe redaction. Foundation only.
- `GrokUsage` — menu bar, popover, loopback redirect, launch-at-login. AppKit and SwiftUI.
- `App/Info.plist` — `LSUIElement` is true, so there is no Dock icon.
- `build.sh` — the Xcode-free `.app` build.

UI strings go through `L.tr` / `L.format` and the String Catalog. A test fails if a new literal is missing from the catalog.

## What was verified here

`swift test` was run on Linux (Swift 6.4, Ubuntu 24.04) against the core library: billing and subscription parsing, the 0-percent default, microsecond timestamps, plan-name fallback order, config clamp and re-read, `0600`/`0700` permissions, symlink refusal, refusal of `~/.grok/auth.json`, PKCE (RFC 7636 test vector), the authorize URL (`plan=generic`, fixed redirect, no client secret), token rotation when `refresh_token` is omitted, device-code poll states, redaction, the usage service's single 401 retry, and session clear only on the third auth failure. `GrokUsage --help` and `GrokUsage --probe` (signed out) were run on that same Linux build.

## What was not verified on macOS

This environment cannot compile or run AppKit or SwiftUI. These parts were not executed on macOS:

- The menu bar item, popover layout, template image, and Option-key probe item.
- The loopback HTTP server on port 56121 and `NSWorkspace` browser launch.
- `SMAppService.mainApp` launch-at-login.
- Ad-hoc signing, `LSUIElement`, and the `.app` bundle produced by `build.sh`.
- A live sign-in against `auth.x.ai`, and live responses from `cli-chat-proxy.grok.com` and `grok.com/rest/subscriptions`.

`swift test` on a Mac is the next check, then `./build.sh` and a real account, including a probe dump to confirm field names.

## References

Endpoints and header sets were read from public sources, not invented:

- `https://auth.x.ai/.well-known/openid-configuration` (authorize, device code, token, userinfo, revoke; PKCE S256; public clients).
- [kDolphin/grok-usage](https://github.com/kDolphin/grok-usage) (MIT): device-code login, CLI billing headers, `creditUsagePercent` and `productUsage`.
- [pi-xai-supergrok](https://github.com/preinpost/pi-xai-supergrok) and OpenCode's xAI plugin: loopback `http://127.0.0.1:56121/callback` and `plan=generic`.
- [AstroQore/vibe-bar](https://github.com/AstroQore/vibe-bar): `GrokSubscriptionsFetcher` and `GrokCreditsBillingFetcher` (`SURFACE_DISPLAY`, active subscription, credits JSON).
