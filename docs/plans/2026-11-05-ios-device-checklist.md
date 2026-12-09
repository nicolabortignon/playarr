# iOS: what to check on a real iPhone or iPad

The simulator can't check the items below. Their code is in the TestFlight builds; each line says what to do and what should happen. Tick them off here, or tell Claude which ones fail.

## iPhone

- [ ] **Every screen turns.** Turn the phone on Home, an album, an artist, a playlist, a mix, Library, Search and Queue. Each page turns and keeps working. Albums, playlists and mixes open as a gatefold, with the artwork fixed on the left and the page scrolling beside it. The artist's photo band is lower. Home's greeting and Feeling lucky share a row.
- [ ] **Now Playing sideways.** Open Now Playing with the phone on its side. On the left are the cover, the seek bar, then shuffle, previous, play/pause, next and repeat, all reachable with the left thumb. On the right are one header line (close, playing from with the time left, sleep timer, lyrics, ⋯) and the tracklist at full height, for the right thumb. Lyrics replace the tracklist in the same place.
- [ ] **The stage.** Leave sideways Now Playing alone for 12 seconds while it plays. The controls fade and the cover grows. A touch brings everything back.
- [ ] **Turn to open** (Settings → Appearance → Held sideways, off by default). With it on and a song queued, turning the phone opens Now Playing instead of turning the page. With Portrait Orientation Lock on, nothing turns or opens.
- [ ] **Screen stays on while charging.** In a stand or on a charger, sideways Now Playing keeps the screen on. Off the charger, it sleeps as usual.
- [ ] **Haptics.** These tap: play/pause, shuffle, repeat, the lyrics toggle, reordering the queue, dropping songs, and toasts. With System Haptics off, nothing taps.
- [ ] **Siri and Shortcuts.** "Play my favorites in Playarr", "I'm feeling lucky in Playarr" and "Start radio from this song in Playarr" each work. The three appear in the Shortcuts app and can go on the Action button. With nothing playing, Start radio says "Nothing playing."
- [ ] **Launch and icon.** Opening the app shows no white flash. The dark and tinted Home Screen icons look right.
- [ ] **Bold Text and Increase Contrast.** Text gets bolder, and secondary text gets brighter.
- [ ] **A dead spot.** Play a song that isn't downloaded, turn on Airplane Mode for 20 seconds partway through, then turn it off. The music stops where the buffer ran out, the toast says "Lost the connection: the song goes on from here once it's back", and the song plays on from that place by itself once the network is back.
- [ ] **AirPlay.** The AirPlay button in Now Playing lists the speakers on the network. Playing to one (a HomePod if there's one) moves the music there and back, and the button turns to the accent while it plays elsewhere.

## iPad

- [ ] **Escape** on a hardware keyboard closes Now Playing. With a keyboard attached, `TEST_RUNNER_PLAYARR_DEVICE_CHECKS=1` also runs `testEscapeClosesNowPlaying`.
- [ ] **The keyboard.** Space, ←/→, Shift+←/→, ↑/↓ (volume, also while the sidebar has focus), M, S, L and / work as on the web. Holding ⌘ lists them.
- [ ] **Pointer.** Cards, rows and bar buttons highlight under it without lifting. A secondary click opens a song's or album's menu.
- [ ] **Drag.** A song dropped on one of your playlists in the sidebar shows "Added “…” to “…”". A shared playlist refuses it. Dropped on Queue, it shows "Added 1 track to queue".
- [ ] **Narrow windows.** At a third, a half and two thirds in Split View, in Slide Over, and in a small Stage Manager window, the app uses the phone's tabs and mini player with the same page open. Back at full screen, the sidebar returns with that page selected.
- [ ] **Coming back where you were.** Open an album and Now Playing, go Home, and use other apps until iOS closes Playarr in the background. Playarr comes back on that album. A force-quit opens on Home. With `TEST_RUNNER_PLAYARR_RESTORE=1`, `testComesBackWhereItWas` checks this.
- [ ] **VoiceOver.** The rotor's Headings jump between sections. A song row reads its title, artist and time, and offers its actions. The sidebar says which item is selected.

## iPhone Duo

- [ ] **Folded.** The app fits the cover screen. The tabs sit on the system's rail at the right, and the mini player floats at the foot of the page.
- [ ] **Open flat.** Now Playing shows two pages: the cover on the left, and the song, controls and Up next on the right. The crease runs between them, not through the words.
- [ ] **Propped up like a small laptop** (part open, the crease across the screen). Now Playing puts the cover or lyrics on the standing half, and the song, controls and Up next on the half lying flat.
- [ ] **Opening and closing while it plays.** Now Playing moves between those layouts as the hinge moves, without stopping the music.

## Both

- [ ] **Buttons.** Play, Shuffle, Feeling lucky, Try again, New mix and the rest look like the Request button: DM Mono, upper case, in a capsule.

## Offline (iPhone)

How downloads and offline play work is in [docs/ios/offline.md](../ios/offline.md). Install with `corepack pnpm ios:device` or TestFlight.

- [ ] **Download an album on Wi-Fi.** The button's ring fills, songs get the offline mark one by one, and Library → Downloads shows its progress and size, then the song count.
- [ ] **Lock the phone mid-download** for a few minutes. Unlocking shows it went on (iOS may slow it; it doesn't stop).
- [ ] **Kill the app mid-download** (swipe it away in the switcher) and reopen. The download goes on from where it was, not from the start of the song (the server log shows `Range: bytes=…`).
- [ ] **Mobile data** (Wi-Fi off). A new download waits; with "Allow downloads on mobile data" on, it starts; off again, the song under way stops and waits for Wi-Fi.
- [ ] **Airplane mode, play the album through.** Every song plays, levelled (no jumps between a quiet and a loud track). With DJ mix and a downloaded playlist, the transitions play as online. The lock-screen controls work.
- [ ] **Airplane mode, a queue with songs not kept.** They're skipped with "Offline: skipped songs that aren’t on this device"; with nothing kept after the current song, it stops at the end.
- [ ] **Airplane mode, browse.** Library → the downloaded album, playlist, mix and Favorites open from the cache, and Play plays them.
- [ ] **Play reports.** Play a few songs in airplane mode, then turn it off: Your listening on the web shows them.
- [ ] **Keep-ahead.** On Wi-Fi, play a queue for a minute, then airplane mode: the next 3 songs play. On mobile data: the next 1.
- [ ] **Low Data Mode.** Nothing is fetched ahead; a download you start still goes (with mobile data allowed).
- [ ] **Room.** Downloading something larger than the free space says "Not enough space on this device" with the sizes; a download that runs out says "This device is out of space for downloads: remove some in Library → Downloads", and the failed count shows on its row.
- [ ] **Remove.** Remove on a row, and "Remove all" in On this device, free the space (Settings → General → iPhone Storage → Playarr goes down).
- [ ] **Accounts.** Switching account shows its own downloads (none); switching back, they're there. Signing out of an account with downloads asks first; "Sign out and remove downloads" frees the space.
- [ ] **Backups.** Settings → [name] → iCloud → Manage Storage → Backups → this iPhone: Playarr's size is small (the audio is excluded).

## Server settings (iPhone, signed in to the real server as the owner)

- [ ] Settings shows the six server panels. The real library's sources are listed in their order, with the right counts and "Synced" times.
- [ ] Drag a source to another place and back. The web's Settings → Sources follows each time.
- [ ] Rescan a folder source: "Syncing…", then "Synced", without leaving the screen. Lock and unlock the phone during the sync: the panel picks up where it was.
- [ ] "N albums to review" (if any): decide one album, then leave the sheet. Its count went down by one.
- [ ] Organize files on a writable folder, if there is one: move one file, then undo it.
- [ ] Mixes: toggle one kind off. Home no longer shows it after a refresh. Toggle it back on.
- [ ] Analysis: the numbers match the web's.
- [ ] Accounts: add an account and share its setup link by Messages to yourself. The link opens the web's redeem page (or the app through `playarr://`). Remove the account afterwards.
- [ ] On mobile data (away from home, over HTTPS): Sources and Accounts still load and change things.
- [ ] Larger text (two steps up): no panel cuts off a button.

## The home address (iPhone, signed in to the real server)

The app sends its token to the server's home address (`http://192.168.1.103:4000`) only on Wi-Fi or a wired network, and only once the server there has answered `GET /api/auth/proof` ([docs/server/accounts-and-access.md](../server/accounts-and-access.md#8-the-home-address)). The server's log shows each question.

- [ ] **At home, the public address out of reach** (the reverse proxy off for a minute, or tracklist.me blocked in the router): Home, an album and its covers still load. The log shows one `GET /api/auth/proof` from the phone, then its requests; no second question until the phone changes network.
- [ ] **Another Wi-Fi** (a café's, a friend's): everything goes through the public address, and the log shows no question.
- [ ] **Another Wi-Fi, the public address out of reach** (the proxy off): the app says it can't reach the server, and the log shows nothing from the phone.
- [ ] **A captive portal** (a hotel's or a train's Wi-Fi, before signing in to it): the app says it can't reach the server; signed in to the Wi-Fi, it works through the public address.
- [ ] **Mobile data, the public address out of reach**: the app says so at once, and nothing goes to the home address.

## Restoring (iPhone)

- [ ] **A backup without the Keychain.** Back up a phone signed in to Playarr in Finder with "Encrypt local backup" off (such a backup leaves the Keychain out), and restore it onto an iPhone: Playarr opens on "sign in again" for the account, still listed, rather than a spinner, and signing in brings it back. (An encrypted or iCloud backup brings the token back too, and Playarr opens signed in.)

## Widgets (plan 11)

- [ ] The first TestFlight build after plan 11 uploads: `release.mjs` finds the App Group on the app and the widget extension.
- [ ] Quick play, Jump back in, Made for you and Now Playing appear in the widget gallery, in their sizes, with the gallery's stand-in content.
- [ ] With the app closed (swiped away in the switcher), tapping Feeling lucky in Quick play starts the music without opening Playarr. If it opens the app or does nothing, the intents need another route: note what happened.
- [ ] Jump back in and Made for you show your covers after Home has loaded once; a tap plays that album or mix from the start.
- [ ] Now Playing follows song changes, play and pause, including with the phone locked; its bar moves on its own; previous, play/pause and next work from the widget.
- [ ] The Feeling lucky control in Control Center, on the Lock Screen and on the Action button.
- [ ] Signing out turns every widget to "Open Playarr to sign in"; switching accounts shows the other account's albums and mixes, never the last one's.
- [ ] The tinted and clear Home Screen styles: covers grey, text readable.
- [ ] On an iPad's Home Screen.

## Siri media (plan 12)

How Siri's requests are resolved is in [docs/ios/README.md §5](../ios/README.md#5-app-intents-and-widgets). Signed in to the real server, with an album, a playlist and a mix downloaded. Say each request on the phone ("Hey Siri, …"), then again through AirPods with the phone locked. Siri says what it plays and never asks "which one?".

- [ ] The first TestFlight build after plan 12 uploads: `release.mjs` finds Siri on the app.
- [ ] **Siri's permission.** On a fresh install, iOS asks once to let Playarr use Siri, after signing in; not again on the next launch, nor on switching accounts.
- [ ] **From closed.** With the app swiped away in the switcher, "Play Mezzanine on Playarr" starts the music without opening Playarr. If it opens the app or does nothing, note what happened.
- [ ] **A mix by its name:** "Play Daily mix 1 on Playarr", "Play Pulled from the crates on Playarr".
- [ ] **An artist, an album, a song, a playlist:** "Play Portishead on Playarr" (the artist's songs, shuffled), "Play songs by Portishead on Playarr" (the same, not one song), "Play the album Mezzanine on Playarr", "Play Teardrop by Massive Attack on Playarr" (the song, then radio from it), "Play the playlist <name> on Playarr". A name both an artist and an album have: the kind said wins.
- [ ] **A near name:** a name misspoken or half heard plays the server's nearest match.
- [ ] **Moods:** "Play something chill / to focus / to wind down / with energy on Playarr" plays that mood mix. "Play Focus on Playarr" plays a song or album called that, if there is one, else the mix.
- [ ] **Favorites:** "Play my favorites on Playarr" in order; "Shuffle my favorites on Playarr" shuffled.
- [ ] **Nothing named:** "Play some music on Playarr" is Feeling lucky; with a song paused, it resumes that song instead.
- [ ] **More like this:** with a song playing, "Play more like this" starts radio from it.
- [ ] **Out of reach** (airplane mode): the downloaded album by its name plays from the download, and so does the downloaded mix; something not downloaded says Playarr can't reach the server.
- [ ] **"I like this song"** with a song playing: the heart in Now Playing fills, and the web's Favorites has it. **"I don't like this"** takes it off. With nothing playing, Siri says it can't.
- [ ] **"Add this to <playlist>"**: the song playing lands in it (the web shows it). **"Add this to my favorites"** hearts it. Someone else's playlist says it can't be changed; a name that isn't a playlist says so.
- [ ] **The names Siri knows:** a playlist with an unusual name (made-up words, or another language's) is heard and played. After switching accounts, the other account's names are heard, and the last one's aren't.
- [ ] **Signed out:** each request asks to open Playarr and sign in.

Only a device can settle these:

- [ ] **How Siri fills `INMediaSearch`** for each phrase above (`mediaType`, `mediaName`, `artistName`, `albumName`, `moodNames`, `reference`): the logs leave names out, so attach Xcode's debugger and break in `MediaRequest.init(_:)` (`Playarr/Siri/MediaRequest+Intents.swift`). Note any phrase the resolver reads wrong.
- [ ] **Whether `.success` is enough.** `PlayMediaHandler` answers `handle` with `.success` and plays in the app's process. If the music doesn't start from closed, or stops when Siri's card goes away, the answer needs to be `.handleInApp` (the app is started in the background and plays in `application(_:handle:)`).

## CarPlay (plan 12)

How the car's screens are built is in [docs/ios/README.md §5](../ios/README.md#5-app-intents-and-widgets). These wait for Apple's CarPlay entitlement: Xcode 27 shows CarPlay only on a connected iPhone whose profile carries it. Signed in to the real server, with an album, a playlist and a mix downloaded, in a car or with a CarPlay head unit. Nothing in the car ever asks you to pick up the phone.

- [ ] **Connecting never starts music.** Plugging in shows Playarr's four tabs (Home, Mixes, Library, Downloads) straight away, with what the phone had loaded, and nothing plays until you tap.
- [ ] **Home:** Feeling lucky and Play my Favorites play; Jump back in and Recently added show your covers. A cover plays its album from the start and opens Now Playing.
- [ ] **Resume.** Pause on the phone: Home gains Resume with the song and artist, and a tap plays on from there. Play again: Resume goes.
- [ ] **Mixes:** Made for you lists every mix made for you, each with its art; then Moods, in the order Chill, Deep focus, Energy boost, Wind down. A tap plays the mix.
- [ ] **Library's lists:** Favorites (Play, Shuffle), Playlists (each plays from its first song), Artists A to Z (an artist opens its albums, newest first; one plays from the start), Albums (recently added first). Each opens with a back button; an empty one says what the phone's empty page says, and one that can't load says "The needle skipped."
- [ ] **Downloads** lists what's downloaded to the phone, and each plays.
- [ ] **What's playing** shows the now-playing bars on its row (an album, a mix, a playlist or a download).
- [ ] **Now Playing's ♥** fills for a favorite and empties when you take the heart off, in the car or on the phone; a tap in the car changes the phone's Favorites too. **Start radio** plays songs like the one playing.
- [ ] **Up next** lists the songs coming; a tap plays from that song and goes back to Now Playing. With nothing coming, the button is off.
- [ ] **The album artist's button** (the album's name under the song) opens that artist's albums, and one plays from the start.
- [ ] **Covers come in place.** A screen shows plain tiles, then each cover and mix art as it loads, without the list jumping or going back to the top. Songs changing don't flicker the tabs, and you keep your place in a list.
- [ ] **Out of reach** (airplane mode, the downloads on the phone): Home, Mixes and Library each say "Can’t reach your server. Downloads still play."; Downloads plays. Back online, the tabs come back within a minute or two.
- [ ] **A failure** (a row that can't play): an alert with what went wrong and OK, which closes it.
- [ ] **Switching accounts on the phone** rebuilds the car's tabs for the other account: its covers, mixes and downloads, never the last one's.
- [ ] **Not signed in.** Signing out on the phone turns the car to one empty screen saying "Not signed in"; signing in brings the tabs back.
- [ ] **Siri in the car:** "Play Mezzanine on Playarr", "Play something chill on Playarr", "I like this song" and "Add this to <playlist>" work through the car's microphone, as on the phone.
- [ ] **The car's real limits.** Note how many rows a list shows on this car (the log's `car` category says when CarPlay gave none and 12 were assumed). On a car that allows few, the moods still show under Made for you.
- [ ] **Widgets in CarPlay:** Quick play and Now Playing appear, small; Quick play's Feeling lucky plays, and Now Playing follows the song. Signed out, check whether the widget's "Open Playarr to sign in" shows in CarPlay, which Apple's rules wouldn't allow; note it if it does.
