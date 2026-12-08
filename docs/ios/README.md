# The iOS app

Playarr's native app for iPhone and iPad: SwiftUI, its own audio engine on `AVAudioEngine`, and no third-party code. It talks to the same server as the web app and does nearly everything the web app does. It lives in `apps/ios`, outside the pnpm workspace (it has no `package.json`); the root `package.json`'s `pnpm ios:*` scripts call its `Makefile`.

More detail:

- [conventions.md](conventions.md): names, folders, commands, test doubles and launch arguments. Read it before changing the app.
- [layouts.md](layouts.md): the iPhone, iPad and iPhone Duo layouts in detail.
- [audio-engine.md](audio-engine.md): playback, levels and DJ transitions.
- [offline.md](offline.md): downloads, the stream cache and playing without a connection.
- [release.md](release.md): TestFlight, the App Store and the scripts behind them.
- [../server/accounts-and-access.md](../server/accounts-and-access.md): accounts, sessions, setup codes and Bonjour on the server side.

---

## 1. Targets and packages

`apps/ios/project.yml` is an XcodeGen spec. Every `make` target that builds regenerates `Playarr.xcodeproj` from it, so the project is never committed and added or removed files are picked up. Versions, team and bundle id are in `Config/Base.xcconfig`.

| Part | What it owns |
|---|---|
| `Playarr` (app target) | `PlayarrApp.swift` (the live `AppModel`; in Debug builds an empty or demo one from the launch arguments), `AppDelegate.swift` (the background download session, the orientation mask, Siri's handlers), `Intents/` (App Intents), `Siri/` (SiriKit's media requests, [§5](#5-app-intents-and-widgets)), `AppModelHolder.swift` (the app's one `AppModel`, for what the system starts outside SwiftUI), the asset catalog, `PrivacyInfo.xcprivacy` (the privacy manifest, [release.md](release.md#8-the-privacy-manifest)). `Config/` holds `Info.plist` and the entitlements. |
| `Packages/PlayarrAPI` | Talking to servers: the generated models, `Endpoint<T>` and every call as `API.<Feature>.<call>()`, `APIClient`, `ServerStore`, Keychain tokens, Bonjour (`ServerBrowser`), `MediaURLs`. No dependencies. |
| `Packages/PlayarrPlayer` | Playback: the queue, the audio engine and its decks, levels, transitions, play reports, radio, the sleep timer, the lock screen, the stream cache and downloads. |
| `Packages/PlayarrUI` | Every screen and component, the per-account session, the query and image caches, the shell, the demo library, the web's fonts (`Fonts/`), and `WidgetPublisher`, which hands the widgets their snapshot. |
| `Packages/PlayarrWidgetData` | What the app hands its widgets: `WidgetSnapshot` and `WidgetStore`, the snapshot kept in the App Group's folder. No dependencies. |
| `PlayarrWidgets` (widget extension) | The Home Screen widgets and the Feeling lucky control ([§5](#5-app-intents-and-widgets)). It links `PlayarrWidgetData` only, and compiles `Playarr/Intents/PlaybackIntents.swift` too. |
| `PlayarrUITests` | XCUITest flows, the accessibility audits, `ScreenTour` (`make screens`), `StoreScreenshots` (`make screenshots`) and `OfflineTests` (`make offline-check`). |

Dependencies point one way: the app target depends on `PlayarrUI` and embeds `PlayarrWidgets`; `PlayarrUI` on `PlayarrPlayer`, `PlayarrAPI` and `PlayarrWidgetData`; `PlayarrPlayer` on `PlayarrAPI`; `PlayarrWidgets` on `PlayarrWidgetData` alone, to stay well within a widget's memory. Each package declares iOS 26 and macOS 26, so `swift test` runs its tests on the Mac without a simulator.

## 2. Talking to the server

### Requests

Every call is an `Endpoint<T>` (method, path, query, body) built by a function in `PlayarrAPI/Sources/PlayarrAPI/Endpoints/API+<Feature>.swift`, and sent by `APIClient` (an actor, one per server and account, or one for nobody to sign in with):

- every request carries `X-Playarr: 1` and, when signed in, `Authorization: Bearer <token>`;
- an error answer becomes an `APIError` (`.unauthorized`, `.server(status:message:)`, `.offline`, `.decoding`). A 401 to a request that carried the token means the session has ended: `ServerStore` marks the account signed out and keeps it listed to sign in again;
- when a server has a public address (`ServerInfo.publicUrl`) and was also reached at home, `ServerRecord.baseURL` is the public one and `localURL` the home one. A request that can't connect to the public one (for routers without NAT loopback) is tried at the home one, but only on Wi-Fi or a wired network (`LocalNetwork`, from `NWPathMonitor`) and only once the server there has proven it holds the session (`HomeAddress`, `GET /api/auth/proof`), asked once per network the phone joins; it then goes first while it answers. A certificate that isn't the server's counts as a failure to connect (a router without NAT loopback answering with its own page), so the home address is asked too; a captive portal can't answer the proof either. A server from before the proof is never proven, and the app keeps to its public address. Why, and against whom: [../server/accounts-and-access.md](../server/accounts-and-access.md#8-the-home-address).

View models never hold an `APIClient`: they take `api: any APISending`, which tests answer with `FakeAPI` and the demo with `DemoAPI`.

Songs, transitions and images are fetched through `MediaURLs`, which puts the token in a header and never in a URL, and in a request to the home address only while that's proven on the network the phone is on; `ImageCache` tries the home address the way `APIClient` does (`MediaURLs.onHomeAddress`). `ServerAddress` turns what someone typed into a base URL: plain HTTP only for local names and private addresses (as `NSAllowsLocalNetworking` allows), HTTPS for everything else.

### Generated models

`PlayarrAPI/Sources/PlayarrAPI/Models.generated.swift` is generated from the server's TypeScript types by `apps/ios/scripts/gen-models.mjs` and committed. Change the TypeScript, then run `pnpm ios:models` (`make models`); `make models-check` fails when the file is out of date. The script needs the root's `pnpm install` (`ts-json-schema-generator` is a root devDependency).

It reads every exported type from `packages/shared/src/index.ts` and `packages/mix/src/types.ts` into JSON Schema, then writes Swift by these rules:

- An interface or object type becomes a `public struct` that is `Codable, Hashable, Sendable`, and `Identifiable` when it has a non-optional `id`. It gets a memberwise `init` with optional fields defaulting to `nil`. JSDoc comments become `///` comments.
- An optional property becomes `T?`, and so does `T | null`. A property that is both becomes `T??`: `nil` leaves it out, `.some(nil)` sends `null`, as patch bodies need. A required but nullable property (`Account.sources`) is always encoded, `null` included.
- A string literal union becomes an enum with a `case unknown(String)`, so a value the server adds later still decodes. `"none"` becomes `.noneValue` (`.none` would read as `Optional.none`). A type may not use `"unknown"` as a value.
- A union of objects tagged by one string property (`TransitionAnswer.status`) becomes an enum with associated values, plus `case unknown(String)`.
- A numeric literal union becomes `Int`, and `true` or `false` alone becomes `Bool`.
- A `number` becomes `Double`, except `id`, names ending in `Id`, `Ids` or `Count`, and the names in the script's `INTEGERS` list, which become `Int` (what the server stores as SQLite integers). A new whole-number field with another name goes into `INTEGERS`.
- `Record<string, T>` becomes `[String: T]`; arrays and tuples become `[T]`.
- An inline object type becomes a nested struct named after its property, with `Item` added inside arrays and `Value` inside records. A nested name that would hide a top-level type stops the script: rename the property.
- Any other union, or a shape it can't map, stops the script with the property's name. So does a name exported by both inputs. Anything else (an alias to a primitive or an array) becomes a `typealias`.
- Swift keywords used as names are escaped with backticks. `parseRange`, `ByteRange` and `wavFallbackOf` are skipped (exported, but not part of the API: the script's `SKIP` list).
- `packages/mix`'s `MIX_MAP_VERSION` is written as `public let mixMapVersion`.

**Contract tests.** The server's route tests record real answers when run with `RECORD_FIXTURES=1` (`apps/server/src/routes/contract.test.ts`, through `apps/server/src/testing/recordFixture.ts`) into `PlayarrAPI/Tests/PlayarrAPITests/Fixtures/`. `ContractTests.swift` decodes each one into its generated type, so a change on either side fails `swift test` until the other follows. A new endpoint adds a recording to `contract.test.ts` and a line to `ContractTests.swift`. No CI job checks that the models or the fixtures are up to date with the TypeScript: run `make models-check` and re-record after changing the shared types or the routes.

### Finding servers and signing in

`RootView` shows one of five things: adding a server, signing in again (an account whose session ended), "update required" (the server's `minAppVersion` is newer than `AppVersion`), the signed-in app, or why the active account's session couldn't open (`SessionFailedView`: "The needle skipped.", the reason, Try again and Accounts). An account whose token isn't in the Keychain (an unencrypted backup brings `servers.json` back but leaves the Keychain out) is signed out to sign in again; one whose session fails to open (its player's audio engine won't start, or the Keychain can't be read before the first unlock) gets `SessionFailedView` (`AppModel.sessionFailure`).

1. **Finding a server.** `WelcomeView` lists the servers `ServerBrowser` finds on the home network (Bonjour `_playarr._tcp`, which shows the Local Network prompt), or takes an address.
2. **Asking who it is.** `AddServerModel` calls `GET /api/server`. A server in setup mode goes to `SetupView` (its owner claims it, from the home network only); otherwise `SignInView`.
3. **Setup codes.** An admin's `playarr://redeem?server=<origin>&code=<code>` link (`RedeemLink`) opens `RedeemView`, where the account sets its first password. The https setup link opens the web's page, which on an iPhone or iPad offers the same link as "Open in the Playarr app".
4. **A TV's code.** `playarr://link?server=<origin>&code=<code>` (`DeviceLink`), offered by the web's sign-in page on its way to `/link` (the QR code a TV shows), opens Sign in a TV (`SignInTVView`, `SignInTVModel`): the server found among the app's by its address or by who it says it is, the device the code is for, the account to sign it in as, and Sign in. A server the app has no account on sends the code to the server's page in Safari.
5. **Keeping the session.** `ServerStore` saves the servers and their accounts in `Application Support/Playarr/servers.json` (`ServerRecord`, `AccountRecord`, no secrets) and each token in the Keychain (`KeychainSecretStore`, one item per `<serverId>:<accountId>`, readable after first unlock so playback and downloads go on while the phone is locked).

**Many accounts.** The app keeps several servers, each with several signed-in accounts. The account button at the top right of every tab (`AccountMenu`) opens `AccountSwitcherView`: switch with a tap and no password, add an account or a server, sign out. Each signed-in account gets an `AccountSession` (its API, player, query and image caches, router, toasts, favorites, playlists, mixes, Discover state), and `AppModel.syncSession()` closes the old one and opens the new one on every switch. Each account's data lives in its own folder: `Application Support/Playarr/<serverId>/<accountId>/` and `Caches/Playarr/<serverId>/<accountId>/images/`.

## 3. The app shell

`AppShell` is the signed-in app: `AdaptiveShell` picks the layout from the window's width (`ShellLayout`, at the web's 768-point desktop breakpoint) and switches as the window is resized without losing the page.

- **iPhone, and narrow iPad windows** (`TabShell`): tabs Home, Search, Library and Queue, each a stack of pages, with the mini player (`MiniPlayer`) above the tab bar.
- **iPad** (`SplitShell`): the desktop web's sidebar (`Sidebar`), the page, a side column for the queue or lyrics (`SideColumnView`), and the player bar (`PlayerBar`) along the bottom: with nothing playing, the album heard last with Resume and Feeling lucky (`IdlePlayerBar`); out of the way while the screen's keyboard is up. Keyboard shortcuts with a hardware keyboard (`PlayarrCommands`), and drag and drop of songs (`TrackDrag`).
- **iPhone Duo**: on the cover screen the system's tabs and bar buttons stand in a column on the right; pages' backgrounds run under it and their content keeps clear of it (`UnderTheRail`). Opened, Now Playing lays out along the fold (`Fold`).
- **Now Playing** (`NowPlayingView`) covers everything, swiped down to close: lyrics, the sleep timer, the transition sheet, up next. On the iPhone it also turns sideways.

Every page is a `Route`, registered once in `shellDestinations(_:)` so tabs and the iPad's detail column both show it. Where the app is (`RouterSnapshot`) is kept in the scene's storage, so a window iOS closed in the background comes back where it was. All of this is in [layouts.md](layouts.md).

## 4. The demo library

`PlayarrUI/Sources/PlayarrUI/Demo/` is a server in memory, for UI tests, screenshots and view-model tests, and for someone without a server: the welcome screen's "Try it without a server" (`AppModel.tryWithoutServer`, shown while no server is added) opens it. That demo is a model of its own (`AppModel.trial`), which `RootView` shows in place of the app's; its account button reads "Demo" and leads back ("Leave the demo", `leaveTrial`), and nothing of it is kept. UI tests reach the demo with launch arguments, which only Debug builds read (`PlayarrApp.uiTestModel`).

- `-UITestsDemo` makes `AppModel.demo()`: signed in as "Demo" to a demo server answered by `DemoAPI` from the `Demo` library (Massive Attack, and Portishead without a photo of their own; three albums, lyrics, a mix, a playlist and a favorite). Nothing is kept: a temporary folder and a `UserDefaults` suite of its own.
- `DemoState` remembers changes between calls, so tests can heart a song and make, fill, reorder and delete a playlist.
- Every Settings panel has made-up settings to show (`Demo+Settings.swift`). A change to the server's settings, accounts or analysis that the demo doesn't remember answers that the demo's server stays as it is (`Demo.unchanged`), not "Not found". In the demo tried from the welcome screen, signing out leaves it, and Settings has no Accounts sheet to add a server to, since a server added there would go with the demo.
- `DemoPlayerBackend` and `SilentSource` let the real player run on silence: time moves and songs end with no server and no sound. The demo's songs have made-up mix maps (`Demo+Analysis.swift`); with DJ mix (`-UITestsDJ`) it plans a quick mix 16 s before a song's end, which the phone plays live, as it does when a server's file is late.
- `DemoArt` draws each cover and artist photo from its address. `make screens` alone puts the albums' real covers in instead, from `PLAYARR_DEMO_COVERS` (see [release.md](release.md)).
- Variants: `-UITestsRequests` (`DemoRequestsAPI`: Lidarr and an album to request; `-UITestsRequests asks-first` as a member whose requests wait for approval, with one declined, and `-UITestsRequests admin` with someone's request to approve or decline), `-UITestsOffline` (`OfflineAPI`: a server that can't be reached), `-UITestsLongQueue` (5,000 songs queued), `-UITestsManyPlaylists`, `-UITestsCollaborative` (Alex's "Sunday kitchen", shared and collaborative, with a song Sam added in it: the demo account adds to it and moves and removes its songs, as anyone it's shared with can; `DemoState` keeps the server's rules for collaborative playlists). The full list is in [conventions.md](conventions.md).

## 5. App Intents and widgets

`Playarr/Intents/` has three `AudioPlaybackIntent`s, so they play without bringing the app to the front: Play my Favorites, Feeling lucky (15 songs for this hour), and Start radio from the current song. `PlayarrShortcuts` gives Siri their phrases and the Shortcuts app their actions. They find the app's `AppModel` through `AppDependencyManager` (registered in `PlayarrApp.init`) and call `QuickPlay` in `PlayarrUI`, the same code as the buttons in the app; a failure is spoken as `QuickPlay.Failure`'s text ("Open Playarr and sign in first.").

**Siri media requests** (plan 12, [2026-12-08-12-carplay-and-siri.md](../plans/2026-12-08-12-carplay-and-siri.md)). "Play … on Playarr" (`INPlayMediaIntent`), "I like this song" and "I don't like this" (`INUpdateMediaAffinityIntent`), and "Add this to <playlist>" (`INAddMediaIntent`) are handled in the app's process, where the player and the session live: `Info.plist` lists them under `INIntentsSupported`, and `AppDelegate.application(_:handlerFor:)` returns `PlayMediaHandler`, `MediaAffinityHandler` or `AddMediaHandler` (`Playarr/Siri/`). They reach the app's `AppModel` through `AppModelHolder` (set in `PlayarrApp.init`, for the CarPlay scene too), whose `session()` opens the account's session if need be; each handler acts on the one session it got. What decides lives in `PlayarrUI/Siri/`, tested on the Mac. `MediaRequest` is what Siri heard as plain values (`MediaRequest+Intents.swift` maps `INMediaSearch` onto it; "songs by Portishead", songs with no song named, is the artist). `MediaRequestResolver` turns it into a `QuickPlay.Choice` and never asks "which one?", in this order: more like this is radio from the song playing; a name that's Favorites ("my favorites", "liked songs") is Favorites, shuffled if asked; nothing named is Feeling lucky; then a mix by its title, a mood's mix ("something to focus"; a name is a mood only with no artist or album named), and moods alone that can't be played (one we don't know, or a mix this server hasn't made) are Feeling lucky; "the playlist …" looks in the account's playlists without a search. Everything else goes to the server's search: the kind said wins ("the album Mezzanine"), else an exact artist, album, song or playlist, else a mood word alone ("Play Focus") is the mood, else the first near match. The artist said narrows what's found by another name ("Teardrop by Massive Attack"), but not when the artist is what's searched, so a misheard artist still finds the nearest. Names are compared loosely (`SpokenName`: case, accents, punctuation and a leading "the" don't count). When the search can't be had, a download by that title plays, or one holding the artist's songs, shuffled; a server error no download answers stays the server's error.

`QuickPlay.play(_:)` (`Actions/QuickPlay+Choice.swift`) plays any choice, from Siri now and from the car's rows later: Feeling lucky, Favorites in order or shuffled, a mix, an album, an artist shuffled, a song then its radio (`Player.playRadio(from:)`, which throws when the server can't give songs like it), a playlist, a download, radio from the song playing, resume. With the server out of reach, a mix, album, playlist or Favorites plays from its download (keeping the shuffle asked for), so a mix Siri knew from before still plays offline; else "Can’t reach your server." Siri says `QuickPlay.Failure`'s text. SiriKit resolves, then handles: the resolve keeps its choice for that request and account for 30 seconds, and the handle that follows plays it rather than searching again (the server's search isn't cached), so what plays is what Siri said. I like this song hearts the song playing and I don't like this takes the heart off; a change the server refuses is put back, and Siri says it failed. Add this goes to the playlist named, matched loosely among those the account can add to (`MediaRequestResolver.playlist(named:in:)`), or to Favorites when none is named or Favorites is ("Add this to my favorites", unless a playlist you can add to is called that: `namesFavorites`); someone else's playlist is not editable, an unknown name not found. Signed out, every request asks to open the app and sign in; out of reach, a play the downloads can't answer says the service is unavailable. `SiriNames` gives Siri the account's playlists' then mixes' names, each once (`INVocabulary`, `.mediaPlaylistTitle`), so it hears "Pulled from the crates" as a name: `AppModel.syncSession()` tells it only when the account listening changes, not before each App Intent, clears them on signing out, and names that come slowly never follow the next account's. Siri's permission (`INPreferences.requestSiriAuthorization`, with `NSSiriUsageDescription`) is asked once a session opens, only while it's not determined. The entitlement is `com.apple.developer.siri`, on the app only; `release.mjs` checks the exported app carries it, and says to turn on SiriKit for the bundle id when it doesn't. Logs: the `player` category, a failure's kind only ("not found", "unreachable"), never the names heard or the server's message. Siri plays on the live model's account, never in the demo tried from the welcome screen, and a UI test's launch (any `-UITests…` argument) gives Siri no names and asks no permission. The resolver, `QuickPlay.play(_:)` and `SiriNames` have unit tests; the handlers and what Siri hears are for the [device checklist](../plans/2026-11-05-ios-device-checklist.md#siri-media-plan-12).

**Widgets** (plan 11, [2026-11-20-11-ios-widgets.md](../plans/2026-11-20-11-ios-widgets.md)). The `PlayarrWidgets` extension has Quick play (Feeling lucky, Play my Favorites and Start radio as buttons; small has Feeling lucky only), Jump back in (the albums heard lately; a tap plays one, `PlayAlbumIntent`), Made for you (Home's mixes; `PlayMixIntent`), both four covers on a medium widget and eight on a large one, Now Playing (the song, its cover and a progress bar that runs on its own from when the song would have started; medium adds previous, play or pause and next, `PreviousSongIntent`, `PlayPauseIntent`, `NextSongIntent`; with nothing playing, Feeling lucky), and a Feeling lucky control for Control Center, the Lock Screen and the Action button. Their buttons name the same intents: `PlaybackIntents.swift` is compiled into the extension too, as declarations only (`WIDGET_EXTENSION`), and the system performs audio playback intents in the app's process, starting it in the background, so a tap plays without opening Playarr.

The widgets never ask a server. The app writes a snapshot to `widget/snapshot.json` in the App Group's folder (`group.me.tracklistme.playarr`, the extension's only entitlement; the app has Siri's too), and `WidgetPublisher` reloads the widgets when it changes: `AppModel.syncSession()` tells it who's listening, a snapshot of its own for each account, `.signedOut` when nobody is. Home hands it the shelves as it loads or is pulled to refresh (`AccountSession.publishShelves`, set by `AppModel` when the app has a publisher): up to 8 albums heard lately and 8 mixes, each cover kept once in `widget/covers/` under a name that changes with what it shows, and deleted once no shelf names it. Album covers come from the image cache; mix covers are Home's `MixCover`, drawn to a picture (`WidgetArt`) with its album covers handed over loaded (`presetCovers`), since a picture drawn once can't wait for them, so the wash Vibes, Discovery and On Repeat take from their covers is the mix's own color there. What's playing comes from the player's `onNowPlaying`, told what the system's Now Playing is told (play, pause, seek, a new song); the moment the song would have started is kept to the second, so a song playing on doesn't rewrite the snapshot, and a slow cover can't put an older song over a newer one. iOS doesn't count the reloads against the widgets' budget while the app plays. The demo and the UI tests have no publisher, so they write nothing. With no snapshot, or nobody signed in, a widget says "Open Playarr to sign in" and opens the app. `release.mjs` checks the exported app and extension were signed with the App Group, and stops before uploading if not. Logs: the `widgets` category.

## 6. Logs and diagnostics

The app logs to the system's log by category (`Log` in PlayarrAPI: player, engine, downloads, network, auth), under the subsystem `playarr`. On a Mac with the device attached: Console.app, or `log stream --predicate 'subsystem == "playarr"'`. Ids, statuses and paths are public in the logs; titles, searches, addresses and tokens never go in. What's logged: requests that fail and why, the switch between the public and the home address, the home address's proof, signing in and out, each song started (by id) and why one failed or stalled, the network's changes, audio session events, engine rebuilds and output changes, downloads added, removed and failed.

MetricKit's hang and crash reports come in on the launch after they happen (`HangReports`, started by the app delegate). The newest 20 are kept as a line each in Application Support.

**Settings → Copy diagnostics** (`Diagnostics`) puts a report on the pasteboard for the listener to send themselves. It has the app's version, the system and the model's identifier, the server's version (asked again, which shows whether it answers) and the account's role. It says which addresses are in use, the network, and what the player is doing (song ids, not titles). Then the downloads' count and size, the MetricKit lines, and the log of the last hour (the newest 300 lines, from `OSLogStore`). Nothing is sent anywhere by the app.

## 7. Parity with the web

The app was built against an inventory of everything the web app does (every route, setting, endpoint and player rule). Today it covers:

- every page: Home, Search, Library (Artists, Albums, Favorites, Playlists, Made for you, Downloads), Artist, Album, Playlist, Mix, Queue, Your listening, Requests, and Discover's artist pages for artists not in the library;
- every sheet: Add to playlist, the playlist cover picker, Show metadata, Edit mix points, the transition sheet, Stats for nerds;
- playback as on the web: gapless, even volume, crossfades and DJ transitions, radio, the sleep timer, play reports, lyrics, the lock screen;
- Settings: Playback and Appearance per device; Accounts and Made for you for everyone; Sources, Analysis, Requests and Updates for admins to change and members to read; Away from home (the server's HTTPS check) for admins;
- offline downloads, which the web does through its service worker.

What differs on purpose: accounts replace the web's old profiles; user-facing text follows the web's (and [design.md](../design.md)'s Words where the two differ), with "this device" where the web names the browser; keyboard shortcuts only with a hardware keyboard on an iPad.

## 8. Building and testing

| Command | What it does |
|---|---|
| `pnpm ios:bootstrap` | Download the pinned, checksummed XcodeGen into `apps/ios/.tools/` and generate the project |
| `pnpm ios:build` | The design check, then a simulator build |
| `pnpm ios:test` | The design check, the scripts' tests (`node --test`), `swift test` in each package, then the UI tests on a simulator |
| `make -C apps/ios design-check` | The design check alone (`scripts/check-design.mjs --app ios`) |
| `make -C apps/ios test-packages` | The package tests only: quick, no simulator |
| `make -C apps/ios test-app ONLY="IPadLayoutTests"` | Only those UI test classes |
| `pnpm ios:screens` | Screenshots of the main views on the demo library, in `screenshots/` at the repo root |
| `pnpm ios:device` | Build and install on a paired iPhone |

Release targets are in [release.md](release.md); every target is listed at the top of `apps/ios/Makefile`.

Notes:

- **The design check.** Colors, type sizes and radii come from `PlayarrUI/Theme/` by role ([design.md](../design.md)): `make build` and `make test` (and so CI) first run `scripts/check-design.mjs --app ios`, which fails on a `Color(red:)`, a `.system(size:)` or a literal `cornerRadius:` anywhere else in `PlayarrUI`, naming the file and the line. Use the tokens (`Radius.*`, the type roles, `IconRole` for a glyph in something of a fixed size, the palette), add one in `Theme/` where a size has a real role, or add the file to the script's `ALLOW` with the reason (today the energy charts' bars). Its tests are `scripts/check-design.test.mjs`, which `make test-scripts` runs.
- **Sandboxed shells** (Claude's): SwiftPM and the compiler can't start their own sandboxes inside another, so `swift test` needs `--disable-sandbox` and `xcodebuild` needs `-IDEPackageSupportDisableManifestSandbox=YES` and `-Xfrontend -disable-sandbox`. The Makefile and `release.mjs` already pass them. Swift and Xcode commands also need the shell's own sandbox off.
- **Which simulator.** `SIMULATOR` picks one by name (default "iPhone 17 Pro"); without one by that name, the first available iPhone. This Mac has two "iPhone 17 Pro"s and the Makefile takes the first listed, on iOS 26.3; to use the iOS 26.5 one, pass its id: `make -C apps/ios test SIMULATOR_ID=<id>` (from `xcrun simctl list devices available`).
- **UI tests run on a simulator of their own**: parallel runs on a shared one break each other. `make screens` makes "Playarr Screens iphone", "ipad" and "duo" (and "se" when asked for); the iPhone Duo needs its own iOS 27 runtime.
- **Drags.** XCUITest drags don't reach SwiftUI's list reordering on the simulator, so the playlist UI test only checks the reorder handles; `PlaylistModelTests` covers the move.
- **Against a dev server.** `AccountsUITests` signs in to a real server when given `TEST_RUNNER_PLAYARR_UITEST_SERVER`, `_ADMIN` and `_PASSWORD`, and is skipped without them (as in CI).
- **Downloads against a server of their own.** `make offline-check` (`scripts/offline-check.mjs`) starts the repo's server with the web tour's library of 20 real albums (`scripts/web-screens`: silent MP3s at their real lengths, kept in `.cache/web-screens/library`) on the simulator "Playarr Offline iPhone", and runs `OfflineTests` against it. The test downloads Moon Safari from its page, finds it in Library → Downloads, plays Dummy so songs are kept as you listen, and lowers Keep up to: 512 MB keeps them, Off lets them go, and the download stays. Its screenshots land in `build/offline-check/`. About three minutes after the first build.
- **CI** runs `make test` on every push and pull request that changes `apps/ios`; see [release.md](release.md).
