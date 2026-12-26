# Releasing the iOS app

How a build gets from the repo to TestFlight and the App Store. Everything goes through the App Store Connect API key: no Apple ID is signed in anywhere, there's no fastlane, and no certificate or private key sits in a keychain. The scripts are plain Node with no dependencies, in `apps/ios/scripts/`, and the `Makefile` runs them with the repo's `.env` loaded.

What's still to do before the first App Store release is tracked in [../plans/2026-11-03-ios-phase11-app-store.md](../plans/2026-11-03-ios-phase11-app-store.md).

Read [Preparing Playarr for App Review](app-review.md) before setting up the reviewer accounts. It covers the example music, server isolation and Apple's instructions for multiple roles. The current workflow checks both accounts and their independent wishlists.

---

## 1. What a Mac needs

- Xcode, and `make -C apps/ios bootstrap` (the pinned XcodeGen).
- The App Store Connect API key: a Team key with the Admin role, at `~/.appstoreconnect/private_keys/AuthKey_<ASC_KEY_ID>.p8`.
- In the repo's `.env`: `ASC_KEY_ID`, `ASC_ISSUER_ID`, `APPLE_TEAM_ID` and `IOS_BUNDLE_ID` (`me.tracklistme.playarr`). `asc.mjs` stops with a message naming any that are missing. `node --env-file=.env apps/ios/scripts/asc.mjs check` says whether the key is accepted, and whether the bundle id, the app record and the TestFlight group exist.

One-time steps that only App Store Connect's website can do:

- **The app record** (the API can't create apps): Apps → New App, iOS, name "Playarr", primary language English (U.S.), bundle id `me.tracklistme.playarr` (register it first with `pnpm ios:setup`), SKU `playarr-ios`. It exists already; a new one is needed only for a new bundle id.
- **The agreement**: until the account holder accepts the Apple Developer Program License Agreement, the API answers 403, and `asc.mjs` says so.
- **App Privacy**, before the first App Store release.

`pnpm ios:setup` (`asc.mjs setup`) registers the bundle id. Once the app record exists, it creates the internal TestFlight group "Household", which gets every build, and adds the App Store Connect users given in `TESTERS="a@example.com b@example.com"`. It's safe to run again. Background audio and downloads are `Info.plist` keys. The one capability, App Groups (`group.me.tracklistme.playarr`, shared with the widgets, plan 11), and the widget extension's bundle id `me.tracklistme.playarr.widgets` are registered by the export's automatic signing through the key; `release.mjs` then checks both the app and the extension carry the group, and stops before uploading if either doesn't. If it stops there, add the group in the developer portal (Identifiers → App Groups) and tick it for both bundle ids.

## 2. Signing and uploading

`scripts/release.mjs`, shared by `beta` and `release` (`uploadBuild()`):

1. **Build number.** `git rev-list --count HEAD`, or `BUILD_NUMBER` when set (for when a build from another Mac took a higher number). If App Store Connect already has this build or a newer one, there's nothing to upload, and `beta` stops there with success.
2. **Archive, unsigned.** `xcodebuild archive` for `generic/platform=iOS` with `CODE_SIGNING_ALLOWED=NO`, into `apps/ios/build/Playarr.xcarchive`. A dev-signed archive would need a registered device; this one doesn't. Then the widgets and the app are signed ad hoc (`codesign --sign -`) with their entitlements files: the export signs with the entitlements it finds in the bundles, and an unsigned one has none, so builds went out without the App Group, Siri and CarPlay until 2026-12-09.
3. **Sign at export.** `xcodebuild -exportArchive` with `method: app-store-connect`, automatic signing and `-allowProvisioningUpdates` plus the key's flags (`authFlags` in `asc.mjs`): Apple's cloud-managed distribution certificate signs the `.ipa`. `manageAppVersionAndBuildNumber` is off, so the commit count stays the build number.
4. **Upload.** `xcrun altool --upload-app` with `--apiKey` and `--apiIssuer`; altool finds the key in `~/.appstoreconnect/private_keys/`. It prints a harmless `CDUploaderStateInfoResumeFilePath` error line first.

`ITSAppUsesNonExemptEncryption = NO` in `Info.plist` answers the export-compliance question, so builds need no manual step.

`uploadBuild()` warns when there are uncommitted changes: they'd go into the build without changing its number.

## 3. TestFlight

`pnpm ios:beta` (`make beta`) runs every test, then `make beta-upload`, which is the upload alone. After the upload, `release.mjs beta`:

- waits for App Store Connect to process the build (5 to 15 minutes usually; it gives up after 45), polling every 30 s;
- sets "What to Test" from the commit subjects since the last build (merges left out, at most 25 lines and 4,000 characters);
- makes sure "Household" gets it (the group has access to every build, so usually nothing to do).

**From a clean worktree.** Build from a commit, not from edits in progress:

```sh
git worktree add --detach /tmp/playarr-tf HEAD
cp .env /tmp/playarr-tf/ && cp -R apps/ios/.tools /tmp/playarr-tf/apps/ios/
make -C /tmp/playarr-tf/apps/ios beta-upload
```

**Behind an HTTP proxy.** Node doesn't read `HTTPS_PROXY` on its own, so `release.mjs` gets "no answer from App Store Connect (EPERM)" where only the proxy may reach the internet: run `NODE_USE_ENV_PROXY=1 make beta-upload` (Node 24 and later). The signing step, `xcodebuild -exportArchive`, also needs Xcode's own App Store Connect service, which a sandboxed shell (Claude's) can't reach: there, the archive builds but the export fails ("No signing certificate iOS Distribution found"), and the upload has to run from a normal terminal (found 2026-11-15).

**On a phone without TestFlight.** `pnpm ios:device` builds Debug and installs it on a paired iPhone with `xcrun devicectl` (`DEVICE="name or UDID"` picks one). It signs with the key and `-allowProvisioningDeviceRegistration`, which registers the phone. The phone needs pairing once by cable, Trust, and Developer Mode.

**Crash reports.** `pnpm ios:crashes` (`asc.mjs crashes`) lists crash reports testers sent from TestFlight that haven't been looked at yet, and saves each log to `apps/ios/build/crashes/<date>-<id>.crash`. What's been seen is kept in `build/crashes/seen.json`; `node scripts/asc.mjs crashes --all` (from `apps/ios`, with the `.env` variables set) lists them all again.

## 4. GitHub Actions

`.github/workflows/ios.yml` tests and uploads the app. It runs on every push and pull request that changes `apps/ios/**` or the workflow itself, on `macos-26` with Xcode 26.6 (`XCODE_VERSION`; check the runner image's list before changing it), with a 90-minute limit:

1. Check out with the full history (the build number is the commit count, and "What to Test" reads the log).
2. `make -C apps/ios bootstrap`.
3. Install the web's packages (`pnpm install --frozen-lockfile --filter '@playarr/web...'`), which `mix-fixtures.test.mjs` needs.
4. `make -C apps/ios test`: the scripts' tests, the package tests (including the contract tests) and the UI tests.
5. On pushes to `main` only: write the key from the `ASC_KEY_P8_BASE64` secret, run `make -C apps/ios beta-upload` with `ASC_KEY_ID`, `ASC_ISSUER_ID`, `APPLE_TEAM_ID` from secrets and `IOS_BUNDLE_ID` set in the workflow, then remove the key whatever happened.

Pull requests never see the secrets. On `main` a run is never cancelled mid-upload: a newer push waits, and replaces any run still waiting. Elsewhere a newer push cancels the running one. There's no release job yet: App Store releases run from the Mac.

`.github/workflows/contracts.yml` guards the copies of the app already on phones (and, in its `tv` job, the TV app's: docs/tv/README.md). On every push and pull request that changes `packages/**`, `apps/server/**`, `apps/ios/**` or `apps/tv/**`, it checks `Models.generated.swift` against the TypeScript types (`gen-models.mjs --check`), records every endpoint family afresh from the server's routes (`RECORD_FIXTURES=1`, `contract.test.ts`) and runs `ContractTests` on what was recorded. A server change whose answers the app can't decode fails there, before anyone merges or pushes it further.

### When to raise `minAppVersion`

The server's `MIN_APP_VERSION` (`apps/server/src/routes/server.ts`) is the oldest app it works with: an older app shows "update required" and nothing else. Copies from the App Store update days or weeks after a release, and some never do, so raising it locks people out until they update. Raise it only when the server can't keep an older app working:

- an answer older apps decode changes shape: a field they read is removed, renamed, retyped or made optional;
- a route they call is removed or answers differently (another status, another meaning);
- what they send stops being accepted.

Prefer keeping the old shape alongside the new one (a new field, a new route, a query parameter the old app doesn't send) and dropping it a release or two later. Adding a field, a route or an optional parameter never needs a raise. When a raise is needed, set it to the first App Store version that handles the change, only once that version is on sale, and say so in the commit. The contract tests pass for the app in the repository, not for older copies: a raise is a judgment made from this list, not from CI.

## 5. The App Store listing

`apps/ios/store/` is the listing, kept in the repo and pushed to App Store Connect by the release:

- `en-US/*.txt`: `name`, `subtitle`, `privacy-policy-url`, `description`, `keywords`, `promotional-text`, `whats-new`, `support-url`, `marketing-url`, `review-notes`. Each file's attribute and Apple's limit are in `FIELDS` in `store.mjs`. Only private review notes accept the server URL, member username, dedicated demo admin credentials and test details defined in `NOTE_PLACEHOLDERS`. The release checks the filled notes against the 4,000 character limit.
- `app.json`: copyright, primary category, content rights, release type (`AFTER_APPROVAL`), price (`free`), availability in new territories, and every age-rating answer.
- `screenshots/<set>/`: PNGs named `NN-name.png` for the sets `iphone-6.9`, `ipad-13` (both required) and `iphone-6.3`, made by `make screenshots`. The initial sets each contain five screens from the Creative Commons library.

The scripts:

- **`store.mjs`** reads and checks the listing offline: lengths, URLs, age-rating answers, screenshot sizes, names and transparency. It also has the pure pieces the release needs: diffs, which version to edit, which screenshots to upload, and request bodies. `make store-check` (`release.mjs check-store`) runs only the checks.
- **`appstore.mjs`** brings App Store Connect in line with the listing (`syncListing`) and submits (`submitForReview`), on an injected `api`. Every step reads first and writes only what differs, so running it again changes nothing. `withDryRun` logs the writes instead of sending them.
- **`asc.mjs`** is the API itself: an ES256 JWT signed with `node:crypto` for each request, GETs retried on 5xx, 429, 404 or no answer (2, 4, 8, 16 s apart), and Apple's errors explained in words (a revoked key, the agreement, the Admin role, App Privacy).

## 6. Releasing to the App Store

`pnpm ios:release` (`make release`) runs every test, then `make release-submit` (`release.mjs release`):

1. Checks the listing in `store/`, and the review details from `REVIEW_*` in `.env`.
2. Checks the isolated server’s ID, signs in as the member and the administrator, verifies the Creative Commons folder, the featured albums and Save only for both accounts, then signs out. The same checks run independently with `node --env-file-if-exists=.env --env-file=.env.review apps/ios/scripts/release.mjs check-review`.
3. Refuses uncommitted changes. `VERSION=1.1.0` sets `MARKETING_VERSION` in `Config/Base.xcconfig` and commits it (not in CI).
4. Uploads this commit's build as `beta` does, and waits for processing.
5. Brings App Store Connect in line with the listing: version, text, age rating, price, availability, review details, screenshots, build.
6. Submits for review. Once approved, it goes on sale by itself.

Once it's on sale, set `APP_STORE_LIVE` to `true` in `apps/web/src/lib/appLink.ts`, so the web's setup-code page links to the App Store.

`DRY_RUN=1` skips the tests, changes nothing and prints every write it would make. A version already in review or on sale is left alone. App Privacy ("Data Not Collected") has no API, so it's set on the website.

## 7. Screenshots

There are two kinds, and they never mix.

**App Store screenshots** (`pnpm ios:screenshots`, `make screenshots`, `scripts/screenshots.mjs`). It starts the repo's server on port 4610 with empty data, no analysis, no Bonjour and no Lidarr, and only a folder of Creative Commons albums (`SCREENSHOT_LIBRARY`, otherwise `review-media/Creative Commons` when the local inventory exists or `~/Music/Playarr Creative Commons` as a fallback). It claims the server, adds the folder, makes a Save only member and seeds listening history so Home has Jump back in. The UI test uses that temporary session through the existing debug-only test login. Then, per set, it erases a simulator of its own ("Playarr Screenshots …"), fixes the status bar at 9:41 with full battery, runs the `StoreScreenshots` UI test (skipped in ordinary runs), takes its attachments from the result bundle, removes their alpha channel (`flatten-png.swift`) and writes them to `store/screenshots/<set>/`. `SCREENSHOT_ALBUM` picks the album to feature. The local package defaults to Shot Down, with timed lyrics beside the first song. `SETS="ipad-13"` takes only that set. `SCREENSHOT_REUSE_BUILD=1` runs test-without-building against an existing up-to-date simulator test build. Verify the artwork, elapsed time, lyrics and orientation visually before release.

**Screenshots of the main views** (`pnpm ios:screens`, `make screens`), for looking at the app after a UI change, not for the store. The `ScreenTour` UI test walks the main views on the demo library on simulators of its own ("Playarr Screens iphone", "ipad", "duo") and writes `screenshots/<device>/` (and `-sideways/`) at the repo root, replaced on every run and gitignored. `SCREENS="ipad"` takes one device. First, `scripts/screens-covers.mjs` looks the three demo albums up on MusicBrainz and fetches their real covers from the Cover Art Archive into `apps/ios/build/screens-covers/`, once. `ScreenTour` hands that folder to the app as `PLAYARR_DEMO_COVERS`, so these screenshots show real covers. The covers stay on this Mac: the app, the repo and the App Store screenshots keep the demo's drawn ones (`DemoArt.swift`), as the artwork isn't ours to publish. An album whose lookup fails is drawn.

`scripts/make-icons.swift` draws the app icon's dark and tinted variants from the same shapes as `AppIcon.png`.

## 8. The privacy manifest

`apps/ios/Playarr/PrivacyInfo.xcprivacy` is in the app target, so XcodeGen puts it in the app's resources. It says the app doesn't track and collects no data (as App Privacy's "Data Not Collected"; see [../plans/2026-11-03-ios-phase11-app-store.md](../plans/2026-11-03-ios-phase11-app-store.md)), and gives Apple's reason for every API on its required-reason list that the app or its packages call. The packages are linked into the app, so their calls count as the app's:

| Category | Where | Reason |
|---|---|---|
| User defaults | `PlaybackSettings`, `AppearanceSettings` (and the demo's own suites) | `CA92.1`: settings only this app reads |
| File timestamps | `ImageCache`, `QueryCache`, `StreamCache` and `OfflineFolder` read and touch modification dates to throw out what was used least lately | `C617.1`: files in the app's own container |
| Disk space | `OfflineFolder.availableCapacity` (`volumeAvailableCapacityForImportantUsage`): whether a download fits, and "… needs 1.2 GB, and 800 MB is free" | `E174.1`: room to write files; `85F4.1`: shown to the person |
| System boot time | `mach_absolute_time()` in `AudioEngine` (when a deck starts) and `Pulse.hostNow()` (where the music heard is, against the engine's clock) | `35F9.1`: time between events in the app, timers |

A new call to an API on Apple's list (`stat`, `systemUptime`, `activeInputModes`, file creation dates and the rest, at developer.apple.com under "Describing use of required reason API") adds its category and reason here in the same change. Apple checks each upload and emails the account holder about any it finds undeclared (`ITMS-91053: Missing API declaration`), and by its rules an app without them isn't accepted for the App Store. Xcode's Organizer shows what an archive declares (right-click the archive, Generate Privacy Report).
