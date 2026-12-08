# Plan 12: CarPlay and Siri

Agreed with the owner on 2026-12-08. It takes up "CarPlay later" from the iOS app's decision of 2026-11-03 ([decisions.md](../decisions.md)) and the open item "Mac and CarPlay".

**Goal:** Playarr in the car, made for driving. One tap to music, the library a few taps deep, and Siri for everything else: "Play Mezzanine on Playarr" works in the car, on the phone, with AirPods and on a HomePod.

**The entitlement.** A CarPlay audio app needs Apple to grant `com.apple.developer.carplay-audio`. The owner asked for it on 2026-12-08 (Apple's form, Account Holder only). Until it's granted the key stays out of `Playarr.entitlements`: the distribution profile wouldn't carry it and TestFlight's export would fail. Xcode 27 tries CarPlay only on a connected iPhone with a profile that carries the entitlement; the iOS 26.1 Simulator may still offer I/O → External Displays → CarPlay without it. Apple's guide suggests a manual profile; the API key's automatic signing is tried first.

## In the car

Four tabs, the most CarPlay allows an audio app:

| Tab | What it shows |
|---|---|
| Home | Feeling lucky and Play my Favorites; Resume, the album heard last; Jump back in and Recently added as rows of covers. A cover plays its album from the start. |
| Mixes | Made for you as rows of covers (the mixes' own art, as on the widgets), then the mood mixes (Chill, Deep focus, Energy boost, Wind down) as a list. A tap plays the mix. |
| Library | Favorites (play, shuffle), Playlists, Artists (most heard first; an artist, then its albums), Albums (recently added first). |
| Downloads | The albums, playlists, mixes and Favorites downloaded to the phone. Works with no signal. |

- **Lists stop at the length the car allows** (`CPListTemplate.maximumItemCount`, `maximumSectionCount`, `CPListImageRowItem.maximumImageCount`, read when built). CarPlay has no paging, so a large library's long tail is for Siri.
- **Now Playing** is the system's (`CPNowPlayingTemplate.shared`), with Playarr's buttons: ♥ (the lock screen's like, filled when the song is a favorite) and Start radio. Up Next lists the queue, and the album's name opens the album. DJ transitions, even volume and quality follow the phone's settings.
- **Never ask the driver to pick up the phone** (Apple's CarPlay guidelines). Nobody signed in, or a session that failed: one screen, "Not signed in". Server out of reach: Home, Mixes and Library show one row, "Can't reach your server. Downloads still play."; Downloads goes on.
- **Switching accounts on the phone** rebuilds the car's tabs for the new account.
- **Connecting never starts music.** The car's play button resumes what was queued.
- **No settings, lyrics or search screens in the car.** Search is Siri.
- **Widgets in CarPlay** (iOS 26 shows them there): those that only open the app are kept out (`disfavoredLocations`).

## Siri

`INPlayMediaIntent`, handled in the app's process (`application(_:handlerFor:)`), since that's where the player and the session live. Siri says what it's playing; it never asks "which one?".

| Said | Plays |
|---|---|
| "Play <a mix's name> on Playarr" ("Daily mix 1", "Pulled from the crates") | that mix, matched on the phone first |
| "Play <artist / album / song / playlist> on Playarr" | the best match: the kind said wins ("the album Mezzanine"), else an exact name in the order artist, album, song, playlist, then the server's first near match. An artist plays its songs shuffled; a song plays, then radio from it. |
| "Play something chill / to focus / to wind down / with energy" | that mood mix |
| "Play my favorites" ("…shuffled") | Favorites, in order or shuffled |
| "Play some music on Playarr" (nothing named) | Feeling lucky |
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
2. **The CarPlay screens and Now Playing.** Built and unit-tested now; tried on the iOS 26.1 Simulator if it still shows CarPlay, else once the entitlement comes.
3. **The entitlement.** The capability on the App ID, the key in the entitlements, signing checked (`codesign -d --entitlements :-` on the export), then a phone and a car.

## Tests and checks

- **Unit tests:** the catalog (an empty library, out of reach, signed out, lists cut to the car's limits, a new account), the resolver (each row of the Siri table against the demo library and `FakeAPI`, out of reach on downloads), the vocabulary set and cleared.
- **By hand:** a CarPlay section in the [device checklist](2026-11-05-ios-device-checklist.md): each tab, Now Playing's buttons, out of reach, switching accounts, Siri in the car and on the phone.

## Progress

- *2026-12-08:* entitlement requested; plan agreed.
- *2026-12-08:* phase 1 (Siri media) built. Siri plays from the table above through `MediaRequestResolver` and `QuickPlay.play(_:)`, falls back to the downloads out of reach, hearts and un-hearts the song playing, adds it to a playlist or Favorites, knows the account's playlist and mix names, and asks its permission once a session opens; `release.mjs` checks the exported app carries Siri. Beyond the plan: "songs by <artist>" is the artist shuffled; "Add this to my favorites" adds to Favorites unless a playlist you can add to is called that; the handle plays what the resolve chose (kept 30 seconds) rather than searching again. Tests: the PlayarrUI package's 678 pass, the script tests' 46 too; the app builds clean. SiriKit was turned on for the App ID through the App Store Connect API the same day. The App Group (plan 11) and the widget extension's bundle id aren't registered on the developer account yet: the next export shows whether automatic signing registers them. Left for a device: the checklist's [Siri media](2026-11-05-ios-device-checklist.md#siri-media-plan-12) section.
- *2026-12-08:* phase 2's CarPlay layer built (`Playarr/CarPlay/`): the scene in `Info.plist`, the four tabs from `CarCatalog` through `CarLibrary`, rows playing through `QuickPlay` and opening Now Playing, the lists pushed, Not signed in, Now Playing's ♥ and Start radio, Up Next and the album artist's albums. The phone app still opens its SwiftUI window with the CarPlay scene declared (checked on the iOS 27.2 simulator). Not tried yet on the iOS 26.1 simulator's CarPlay window, which opens from the Simulator app's menu (I/O → External Displays → CarPlay) and may need `com.apple.developer.carplay-audio` in a local Debug-only entitlements file; the committed entitlements don't carry it.
