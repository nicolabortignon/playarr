# Plan 12: CarPlay and Siri

Agreed with the owner on 2026-12-08. It takes up "CarPlay later" from the iOS app's decision of 2026-11-03 ([decisions.md](../decisions.md)) and the open item "Mac and CarPlay".

**Goal:** Playarr in the car, made for driving. One tap to music, the library a few taps deep, and Siri for everything else: "Play Mezzanine on Playarr" works in the car, on the phone, with AirPods and on a HomePod.

**The entitlement.** A CarPlay audio app needs Apple to grant `com.apple.developer.carplay-audio`. The owner asked for it on 2026-12-08 (Apple's form, Account Holder only) and Apple granted it the same day; the key stayed out of `Playarr.entitlements` until then, as the distribution profile wouldn't have carried it. Xcode 27 tries CarPlay only on a connected iPhone with a profile that carries the entitlement: Xcode 27.2 has no Simulator.app, so no simulator CarPlay window to try it in without one. Apple's guide suggests a manual profile; the API key's automatic signing is tried first.

## In the car

Four tabs, the most CarPlay allows an audio app:

| Tab | What it shows |
|---|---|
| Home | Feeling lucky and Play my Favorites; Resume, the album heard last; Jump back in and Recently added as rows of covers. A cover plays its album from the start. |
| Mixes | Made for you as a list of the mixes, each with its own art (as on the widgets) rather than a row of covers, so every mix shows; then the mood mixes (Chill, Deep focus, Energy boost, Wind down), kept on screen in a tight car. A tap plays the mix. |
| Library | Favorites (play, shuffle), Playlists, Artists (A to Z, as the server has no per-artist play count; an artist, then its albums), Albums (recently added first). |
| Downloads | The albums, playlists, mixes and Favorites downloaded to the phone. Works with no signal. |

- **Lists stop at the length the car allows** (`CPListTemplate.maximumItemCount`, `maximumSectionCount`, `CPMaximumNumberOfGridImages`, read when built; 12 items and 4 sections where the car says 0). A row of covers counts as one item. CarPlay has no paging, so a large library's long tail is for Siri.
- **Now Playing** is the system's (`CPNowPlayingTemplate.shared`), with Playarr's buttons: ♥ (the lock screen's like, filled when the song is a favorite) and Start radio. Up next lists the queue, and the album's name opens the artist's albums. DJ transitions, even volume and quality follow the phone's settings.
- **Never ask the driver to pick up the phone** (Apple's CarPlay guidelines). Nobody signed in, or a session that failed: an empty list saying "Not signed in" (an audio app can't show an information screen). Server out of reach: Home, Mixes and Library show one row, "Can't reach your server. Downloads still play."; Downloads goes on.
- **Switching accounts on the phone** rebuilds the car's tabs for the new account.
- **Connecting never starts music.** The car's play button resumes what was queued.
- **No settings, lyrics or search screens in the car.** Search is Siri.
- **Widgets in CarPlay** (iOS 26 shows them there, small ones only): Quick play and Now Playing, which play without the phone. Jump back in and Made for you come only medium and large, so none needs keeping out.

## Siri

`INPlayMediaIntent`, handled in the app's process (`application(_:handlerFor:)`), since that's where the player and the session live. Siri says what it's playing; it never asks "which one?".

| Said | Plays |
|---|---|
| "Play <a mix's name> on Playarr" ("Daily mix 1", "Pulled from the crates") | that mix, matched on the phone first |
| "Play <artist / album / song / playlist> on Playarr" | the best match: the kind said wins ("the album Mezzanine"), else an exact name in the order artist, album, song, playlist, then the server's first near match. An artist plays its songs shuffled; a song plays, then radio from it. |
| "Play something chill / to focus / to wind down / with energy" | that mood mix |
| "Play my favorites" ("…shuffled") | Favorites, in order or shuffled |
| "Play some music on Playarr" (nothing named) | what's paused, resumed; with nothing paused, Feeling lucky |
| "Play more like this" | radio from the song playing |

- **Out of reach:** the same matching runs over the downloads alone; nothing found says "Can't reach your server."
- **"I like this song"** (`INUpdateMediaAffinityIntent`) hearts the song playing; "I don't like this" takes the heart off.
- **"Add this to <playlist>"** (`INAddMediaIntent`) adds the song playing to that playlist; with no playlist named, to Favorites.
- **Names Siri should know:** the active account's playlist and mix names (`INVocabulary`, `.mediaPlaylistTitle`), set again on switching accounts and cleared on signing out.
- **The Siri capability** (`com.apple.developer.siri`) needs no approval. `release.mjs` checks the exported app carries it, as it does the App Group.

## How it fits together

- **The app target:** a CarPlay scene in `Info.plist` (`CPTemplateApplicationSceneSessionRoleApplication`) with `CarPlaySceneDelegate`, and the Siri handlers, returned by `AppDelegate`. Both reach the app's `AppModel` as the App Intents do.
- **`PlayarrUI/Car/`, in two layers:**
  - **Pure, tested on the Mac:** `CarCatalog` turns what the account has (Home's shelves, mixes, playlists, artists, albums, downloads), whether the server answers, and the car's limits into tabs, sections and rows, each with a `CarAction` (play an album, a mix, Favorites, Feeling lucky; open an artist or a playlist). `MediaRequest` and `MediaRequestResolver` turn what Siri heard into something to play, with `QuickPlay`.
  - **CarPlay, iOS only** (`#if canImport(CarPlay)`): `CarController` builds the templates from the catalog, follows the session, runs actions through `QuickPlay`, and loads covers at the car's size through the session's `ImageCache` and answers through its `QueryCache`, so the phone and the car share what's loaded.
- **`QuickPlay` grows** what the car and Siri need: an artist shuffled, a playlist, a song then radio, a download, Favorites shuffled.

## Phases

1. **Siri media.** Play requests, like, add to a playlist, the names Siri should know, the Siri capability and its check. Works without the CarPlay entitlement, so it ships to TestFlight now.
2. **The CarPlay screens and Now Playing.** Built and unit-tested now; seen in a car once the entitlement comes (Xcode 27 has no CarPlay simulator).
3. **The entitlement.** The capability on the App ID, the key in the entitlements, signing checked (`codesign -d --entitlements :-` on the export), then a phone and a car.

## Tests and checks

- **Unit tests:** the catalog (an empty library, out of reach, signed out, lists cut to the car's limits, a new account), the resolver (each row of the Siri table against the demo library and `FakeAPI`, out of reach on downloads), the vocabulary set and cleared.
- **By hand:** a CarPlay section in the [device checklist](2026-11-05-ios-device-checklist.md): each tab, Now Playing's buttons, out of reach, switching accounts, Siri in the car and on the phone.

## Progress

- *2026-12-08:* entitlement requested; plan agreed.
- *2026-12-08:* phase 1 (Siri media) built. Siri plays from the table above through `MediaRequestResolver` and `QuickPlay.play(_:)`, falls back to the downloads out of reach, hearts and un-hearts the song playing, adds it to a playlist or Favorites, knows the account's playlist and mix names, and asks its permission once a session opens; `release.mjs` checks the exported app carries Siri. Beyond the plan: "songs by <artist>" is the artist shuffled; "Add this to my favorites" adds to Favorites unless a playlist you can add to is called that; the handle plays what the resolve chose (kept 30 seconds) rather than searching again. Tests: the PlayarrUI package's 678 pass, the script tests' 46 too; the app builds clean. SiriKit was turned on for the App ID through the App Store Connect API the same day. The App Group (plan 11) and the widget extension's bundle id aren't registered on the developer account yet: the next export shows whether automatic signing registers them. Left for a device: the checklist's [Siri media](2026-11-05-ios-device-checklist.md#siri-media-plan-12) section.
- *2026-12-08:* phase 2's CarPlay layer built (`Playarr/CarPlay/`): the scene in `Info.plist`, the four tabs from `CarCatalog` through `CarLibrary`, rows playing through `QuickPlay` and opening Now Playing, the lists pushed, Not signed in, Now Playing's ♥ and Start radio, Up Next and the album artist's albums. The phone app still opens its SwiftUI window with the CarPlay scene declared (checked on the iOS 27.2 simulator). CarPlay's own window wasn't tried: it opened from Simulator.app's menu (I/O → External Displays → CarPlay), and Xcode 27.2 has no Simulator.app; the committed entitlements don't carry `com.apple.developer.carplay-audio`.
- *2026-12-08:* phase 2 (the CarPlay screens) built, after a review. The shelves are asked of the server when the car connects, when the account changes and once 10 minutes old (one while out of reach); the car shows what's kept the moment it connects; what's playing, the heart, the mixes and the downloads rebuild the tabs from what's fetched at most twice a second, in place for the same account. Covers load at the car's scale six at a time, mix covers through `MixCoverPicture` (shared with the widgets), each tab's and list's loads stopping on another account or when the car leaves. The car's limits are made up where CarPlay says 0 (12 items, 4 sections). Beyond the plan: a row of covers counts as one item; Made for you is a list so every mix shows, and the moods keep their room; a failure is an alert with OK; Not signed in is an empty list, as an audio app can't show `CPInformationTemplate`; the car logs in a `car` category. Task 10 needed no change: CarPlay shows small widgets only, and Jump back in and Made for you have no small size. Tests: the PlayarrUI package's 718 pass; the app builds clean; the phone app checked on the simulator. CarPlay itself not seen yet: Xcode 27 has no CarPlay in the simulator, so it waits for the entitlement and a phone (the checklist's [CarPlay](2026-11-05-ios-device-checklist.md#carplay-plan-12) section). Left, phase 3: the entitlement on the App ID and in `Playarr.entitlements`, signing checked on the export, then a phone and a car.
- *2026-12-08:* phase 3 started: Apple granted CarPlay audio. `com.apple.developer.carplay-audio` is in `Playarr.entitlements` and `release.mjs` fails an export signed without it (script tests 47 pass; the app builds). The App Store Connect API has no CarPlay capability, so it's ticked on the bundle id by hand (Identifiers → me.tracklistme.playarr → Additional Capabilities → CarPlay Audio App). Left: the first export signed with it, then the device checklist's [CarPlay](2026-11-05-ios-device-checklist.md#carplay-plan-12) section on a phone and in a car.
- *2026-12-09:* build 816 on TestFlight, the first carrying CarPlay audio, Siri and the App Group. The App Group was registered on both bundle ids in the portal, and `release.mjs` now signs the unsigned archive's widgets and app ad hoc with their entitlements files before the export, which had signed every build with none. Left: the device checklist's [Siri media](2026-11-05-ios-device-checklist.md#siri-media-plan-12) and [CarPlay](2026-11-05-ios-device-checklist.md#carplay-plan-12) sections.
- *2026-12-09:* the owner's calls on the final review's follow-ups: "Play Playarr" with music paused resumes it (Feeling lucky only when nothing is paused); Siri and the car keep waiting on a slow server rather than giving up sooner. PlayarrUI's 720 tests pass.
