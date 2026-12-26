# Playarr docs

How Playarr works today, part by part. The code is the final word; these pages say what it does, where it lives and why. For what Playarr is and how to run it, see the [README](../README.md).

## Overview

- [architecture.md](architecture.md): the big picture: server, web, iOS, shared packages, how they talk, and how it's deployed.
- [decisions.md](decisions.md): the decisions log, dated, with the reason behind each.
- [design.md](design.md): the design language: colors, type, shapes, icons, motion and words, by role, with each app's name for them.

## Server (`apps/server`)

- [server/sources-and-catalog.md](server/sources-and-catalog.md): Lidarr and folder sources (local, SSH, SFTP, SMB), how the catalog is built and synced, and ids.
- [server/matching-and-organize.md](server/matching-and-organize.md): identifying folder music on MusicBrainz and AcoustID, the review list, and organizing files.
- [server/accounts-and-access.md](server/accounts-and-access.md): accounts, sessions, setup mode, rights and per-account library access.
- [server/streaming-and-art.md](server/streaming-and-art.md): byte-range streams, levelled and lossless WAV, transition files, artwork and lyrics.
- [server/discover-and-requests.md](server/discover-and-requests.md): searching beyond the library, requesting albums through Lidarr, and the recommendations for playlists and Favorites.
- [server/playlist-covers.md](server/playlist-covers.md): playlist covers drawn from how the songs sound.
- [server/updates-and-deploy.md](server/updates-and-deploy.md): the Docker image, configuration, the NAS deployment, automatic updates and the release flow.
- [server/https.md](server/https.md): a public HTTPS address for listening away from home, with Caddy and your own domain or with Tailscale, and the check in Settings → Away from home.
- [server/api.md](server/api.md): every route, grouped, with who may call it.

## Listening and mixing

- [mixes.md](mixes.md): play reports, Made for you mixes, radio, stats and ListenBrainz.
- [mixing.md](mixing.md): DJ transitions from analysis to playback, with every threshold.

## Web app (`apps/web`)

- [web.md](web.md): structure, state, the player, the service worker, load-ahead and downloads.

## iOS app (`apps/ios`)

- [ios/README.md](ios/README.md): architecture: targets and packages, talking to servers, the shell on iPhone, iPad and iPhone Duo, demo mode, building and testing.
- [ios/conventions.md](ios/conventions.md): names, commands, layout and commit style; read this before changing the app.
- [ios/audio-engine.md](ios/audio-engine.md): the AVAudioEngine player, streaming, even volume, DJ transitions and the lock screen.
- [ios/offline.md](ios/offline.md): downloads, keep-ahead and playing offline.
- [ios/layouts.md](ios/layouts.md): portrait, sideways, iPad and iPhone Duo layouts, and accessibility.
- [ios/release.md](ios/release.md): TestFlight and App Store tooling.
- [Preparing for App Review](ios/app-review.md) covers the Creative Commons example library, isolated accounts, and review checks.

## TV app (`apps/tv`)

- [tv/README.md](tv/README.md): the Android TV app: tools, adb and the emulator, modules, talking to the server, signing in with a code, playing and DJ mix, the ten-foot screens, the Ambilight, and releases.
- [tv/release.md](tv/release.md): the upload key, making a release, the app updating itself from GitHub, and Google Play.

## Plans (work not finished)

- [plans/2026-11-05-1-safety-and-release.md](plans/2026-11-05-1-safety-and-release.md): nothing a push does can blank the app, lose data or leak a credential; every release can be undone. *Done (the gate still to be seen on the NAS; of 4, the check of past uploads' warnings left).*
- [plans/2026-11-05-2-listening-away-from-home.md](plans/2026-11-05-2-listening-away-from-home.md): transcoding and quality settings, HTTPS an owner can set up, AirPlay, riding out dead spots. *Transcoding, even volume without the WAV and dead spots done on both apps; AirPlay but for the HomePod trial; HTTPS built, to try with a fresh owner and a real router.*
- [plans/2026-11-05-3-robustness-and-scale.md](plans/2026-11-05-3-robustness-and-scale.md): 100k-track libraries, the main thread, storage, sessions, logging, code health. *Big libraries done but for the build in a worker; the main thread but for the measurement on a device; shutdown, timeouts, logging and diagnostics done; sessions, headers and SSH host keys but for the full Content-Security-Policy; storage done but for checks in a real browser; code health as we go.*
- [plans/2026-11-05-4-first-run-and-household.md](plans/2026-11-05-4-first-run-and-household.md): the welcome screen, invites that open the app, requests that belong to someone, shared playlists. *Done but for universal links (waiting for a Playarr domain) and web push for requests.*
- [plans/2026-11-05-5-ui-consistency.md](plans/2026-11-05-5-ui-consistency.md): one design language across pages and both apps: a design doc, one set of buttons, one action row, one page header, rows and cards, icons, words, empty and error states, and a web screen tour. *Done on both apps.*
- [plans/2026-11-05-6-ux-flows.md](plans/2026-11-05-6-ux-flows.md): touch at desktop width, Undo for removals, one song menu, pages that lead with Play, a player that's never dead, Settings on a phone, search without dead ends, keyboard and VoiceOver. *Done on both apps; a few smaller things left.*
- [plans/2026-11-05-7-delight.md](plans/2026-11-05-7-delight.md): things that move from where they came from, an app that keeps time with the music, covers as objects, one voice, small rituals, scrubbing you can see, haptics. *Done on both apps (iOS 2026-11-07); the bigger ideas wait until they're asked for.*
- [plans/2026-11-07-8-mood-mixes.md](plans/2026-11-07-8-mood-mixes.md): what defines Energy boost, Chill, Deep focus and Wind down, and the algorithm that matches songs to them from the measured sound, tags, lyrics and shape. *Built on the server, lyrics looked up ahead for Deep focus; to tune on a real library.*
- [plans/2026-11-15-9-tv-client.md](plans/2026-11-15-9-tv-client.md): Playarr on the living-room TV (Android TV, Compose for TV and Media3): signing in with a code, server-side audio, a ten-foot app within 200 MB, the Ambilight following the cover, sideloaded updates then Google Play. *Built through step 8 and seen on the emulator; the TV's checks, the first release and Google Play are the owner's to do.*
- [plans/2026-11-20-10-face-id-sign-in.md](plans/2026-11-20-10-face-id-sign-in.md): on iOS, signing in again with Face ID when a session ends: the password kept in the Keychain behind Face ID, on this device only. *Agreed, not built.*
- [plans/2026-11-20-11-ios-widgets.md](plans/2026-11-20-11-ios-widgets.md): iOS widgets: Quick play, Jump back in, Made for you, Now Playing, and a Feeling lucky control, fed by a snapshot the app writes to an App Group. *Built; the checks on a device are left.*
- [plans/2026-12-08-12-carplay-and-siri.md](plans/2026-12-08-12-carplay-and-siri.md): CarPlay (Home, Mixes, Library and Downloads tabs, Now Playing with like and radio) and Siri media requests ("Play Mezzanine on Playarr"). *Agreed; the CarPlay entitlement requested from Apple.*
- [plans/open-items.md](plans/open-items.md): everything else still open, one line each, with where it came from.
- [plans/2026-11-03-ios-phase11-app-store.md](plans/2026-11-03-ios-phase11-app-store.md): the App Store launch, in progress.
- [plans/2026-11-05-ios-device-checklist.md](plans/2026-11-05-ios-device-checklist.md): what still has to be checked on a real iPhone or iPad.
- [plans/2026-11-16-tv-device-checklist.md](plans/2026-11-16-tv-device-checklist.md): what still has to be checked on the real TV.
