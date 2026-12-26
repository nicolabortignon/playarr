# Preparing Playarr for App Review

**Review setup.** Give Apple a member and an administrator on an isolated Playarr server with licensed music. Keep every iOS feature in the submitted build and use the same permissions and settings as any other installation. Never give reviewers production credentials or access to the household library.

Apple’s [complete review instructions](https://developer.apple.com/help/app-review/before-submitting-for-review/complete-review/) explicitly ask for credentials for each account type. [Guideline 2.1(a)](https://developer.apple.com/app-store/review/guidelines/#app-completeness) requires a live backend for login. Substituting a built-in demo because of legal or security obligations requires prior Apple approval and full functionality. Playarr’s [offline demo](../../apps/ios/Packages/PlayarrUI/Sources/PlayarrUI/AppModel.swift) plays silence and omits widget publishing and Siri vocabulary updates. Keep it as an optional tour.

## Example music

The local package lives in `review-media/`, outside Git and the Docker build. The ZIP contains the same `Creative Commons/` folder as the Mac copy. Keep a backup of the package separately from the checkout. The folder includes track credits, licenses, source URLs, changes, a machine-readable inventory (`collection.json`) and `SHA256SUMS`. Share `Playarr-Music-Credits.pdf` with reviewers and make the credits accessible to anyone using the music or viewing the screenshots.

| Artist | Music | Tracks |
| --- | --- | ---: |
| [Chris Zabriskie](https://chriszabriskie.com/use/) | [Cylinders](https://chriszabriskie.com/cylinders/) and [Divider](https://chriszabriskie.com/divider/) | 15 |
| [Josh Woodward](https://joshwoodward.bandcamp.com/album/shot-down) | Shot Down, vocal and instrumental versions. The first track includes [lyrics](https://joshwoodward.bandcamp.com/track/shot-down) with estimated line timings. | 2 |
| [Kevin MacLeod](https://incompetech.com/music/royalty-free/licenses/) | After Hours, Neon Nights and Pocket Grooves are three listening selections assembled for Playarr from [his catalog](https://incompetech.com/music/royalty-free/pieces.json). | 20 |

The recordings use [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). Each folder has a new cover design. Spot-check the art and lyrics after automatic matching. External artwork or lyrics fetched later need their own rights check.

### Copy to the NAS

From the repo root, use the verified NAS SSH alias or username and host. The [copy script](../../scripts/copy-review-music.sh) expects the Debian NAS layout, an existing trusted SSH host key and write access to `/volume2/data/media`. It checks the files, copies them to a private staging directory and verifies the checksums again before renaming the directory to `/volume2/data/media/playarr-example`. It refuses to replace an existing folder. It only transfers media and credits. It leaves the household library, source settings and containers alone.

```sh
bash scripts/copy-review-music.sh user@nas
```

Alternatively, extract the ZIP in a new directory on a mounted share outside all existing music roots. Mount just the directory containing `CREDITS.txt` and the artist folders read-only in the **separate review instance**, for example `/volume2/data/media/playarr-example:/host/creative-commons:ro`. Set `FOLDER_ROOTS=/host/creative-commons` and add that path in Settings → Sources as a local folder called Creative Commons. Check for 3 artists, 6 releases or selections and 37 tracks before adding any test requests.

For the [screenshot tool](release.md#7-screenshots), set `SCREENSHOT_LIBRARY` to the absolute path of the local `review-media/Creative Commons` folder and `SCREENSHOT_ALBUM` to `Shot Down`. Use the local copy with the fictional listener. Never use a personal account for screenshots.

## Install on the NAS

The media transfer and the service installation are independent. After the music is verified, run the [installer](../../scripts/install-review.sh) in the repo on the Mac with a hosts file or SSH configuration that trusts the NAS key. The deployment uses Node 24 or later and the server workspace dependencies. The NAS needs Docker Compose, a user with write access to `/volume1/docker` and permission to run Docker through sudo.

```sh
bash scripts/install-review.sh user@nas
```

The installer prepares two accounts with independent random passwords. The plaintext logins and generated server ID stay on the Mac in the ignored, owner-readable `.env.review`. Keep a private backup of that file. The seed in `review-media/private/seed` contains password hashes. The installer copies a restricted working-tree build context and the new seed to `/volume1/docker/playarr-review`. The [review project](../../docker/compose.review.yaml) uses a separate image, database and cache. It has no updater socket, and binds only to `127.0.0.1:4010` on the NAS. Its only music mount is the example directory, read-only. `LOCAL_FOLDERS_ONLY=on` blocks adding network shares, remote folders and automated library services, even through administrator settings. It does not replace network isolation.

An existing installation is never overwritten. After a failed initial build, run `sh /volume1/docker/playarr-review/start.sh` on the NAS to retry the existing project. If the NAS created a different partial folder, inspect the error before retrying. To stop only the review project, run `cd /volume1/docker/playarr-review && sudo docker compose -p playarr-review -f compose.yaml stop` on the NAS.

### Check privately before adding HTTPS

Start a tunnel in one Terminal window, then run the verification command from the repo in a second window. The first scan can take a moment. Close the tunnel with Control-C when finished.

```sh
ssh -N -o ExitOnForwardFailure=yes -L 127.0.0.1:14010:127.0.0.1:4010 user@nas
```

```sh
node --env-file=.env.review scripts/review/verify-local.mjs
```

A host reverse proxy can use `http://127.0.0.1:4010`. A containerized proxy needs a dedicated connection to this project. Its own loopback is a different machine. Give the review service its own DNS name and route. Do not redirect household traffic, forward port 4010 on the router or give the review server access to the household network. Set `REVIEW_SERVER_URL` to the HTTPS origin on both the Mac in `.env.review` and the NAS in `/volume1/docker/playarr-review/proxy.env`. Set `REVIEW_TRUST_PROXY` on the NAS to the specific reverse proxy as seen by the app. Rerun the NAS start script after changing those settings.

### Connecting an existing Docker Caddy

For a standalone Caddy container named `caddy` with `/volume1/docker/caddy/Caddyfile` mounted at `/etc/caddy/Caddyfile`, point the review subdomain at the same public IP. Set `REVIEW_SERVER_URL` to the review HTTPS origin in the Mac’s `.env.review`. This command has no effect on the household player’s containers or music. It updates the separate review service and the shared reverse proxy.

```sh
bash scripts/review/connect-caddy.sh user@nas
```

The script verifies the deployment ID and bind mount, keeps a private backup under `/volume1/docker/playarr-review/.route.*`, validates the candidate Caddyfile, and connects Caddy to `playarr-review_default`. The new site proxies to `playarr-review-review-1:4000`. Before it reloads Caddy, it asks the upstream to prove its server ID, public URL and sign-in state. It checks the certificate on the NAS and then verifies both logins, the wishlist, a byte-range audio request and local timed lyrics from the Mac. It refuses an existing conflicting hostname. If reload fails, it restores the backed-up Caddyfile when it is safe to do so.

The extra Docker network attachment persists through a restart of the Caddy container. If the media stack **recreates** Caddy, run the same command again to reconnect it. For permanent membership, declare the existing network `playarr-review_default` as external in the media stack’s Compose file and add it to Caddy alongside its current networks. Keep the review service off the household network. To retire the site, remove its site block from the shared Caddyfile, validate and reload, then disconnect Caddy from the review network before removing the review project.

## Set up the review server

1. Give it a public HTTPS address, separate database, accounts, secrets, cache and disposable copies of licensed media. Keep production mounts, Docker socket, host management and private networks out of reach. An administrator can change sources and permissions. A library filter alone cannot isolate the server.
2. Use only the read-only Creative Commons folder and leave automated acquisition disconnected. Choose **Wishlist → Save only** in Settings → Accounts for each account. Restrict the member's library to exactly that folder. The source selection governs playback. Save only governs wishlist additions and discovery. It keeps entries in a personal SQLite table and never sends them for approval, monitoring or acquisition. Searching beyond the folder still uses public metadata, which can include music under any license. Only the files in the dedicated folder are offered for playback.
3. Create two dedicated accounts with stable credentials. Keep the server and accounts available throughout review, including follow-up questions. Test from outside the home network without a VPN, an expiring invite or help from the owner. Keep a recovery copy in case a reviewer changes settings.

| Account | What to test | Where to give Apple access |
| --- | --- | --- |
| Member with `requestAccess: "wishlist"` | Play a real album, download it and play offline, edit a playlist, search for an album outside the folder, save it and remove it. | App Store Connect’s Sign-In Information |
| Administrator with `requestAccess: "wishlist"` | Open Settings → Sources and Accounts to inspect the read-only folder, permissions and invitation flow. Check that the member’s private wishlist stays private. | Private Notes for Review, including the second username and password |

Explain setup, account switching, the test albums, third-party services and any infrastructure limits. Include the device models and OS versions tested, regional differences, business model and a working contact. Give steps for optional integrations and supply any resources necessary to test them. [2.3.1(a)](https://developer.apple.com/app-store/review/guidelines/#2.3.1) and [2.5.19](https://developer.apple.com/app-store/review/guidelines/#2.5.19) require disclosure and access. If a feature cannot be exercised safely, resolve that before submission or discuss it with Apple. Avoid reviewer-specific switches.

Check both accounts on a clean device over mobile data and an [IPv6-only network](https://developer.apple.com/app-store/review/guidelines/#2.5.5). Start from Add a server, decline local discovery, type the public address, and sign in without a setup code. Play Shot Down, open Lyrics, download the single and play it in Airplane Mode. Try a queue from Neon Nights with DJ mix after analysis finishes. Restore the network, try “Play Cylinders on Playarr” with Siri and verify the widgets after switching accounts. Confirm sign-out and that saving and removing an album never starts a search for files. Confirm no personal titles, account names, shared playlists, artwork, credentials or paths appear anywhere.

The household installation is unsuitable for this admin test. Admins can change sources and permissions. Members can see [shared playlist metadata](../../apps/server/src/playlists.ts) even for unplayable tracks. Keep the review host and its integrations segregated from the LAN, including outbound access. Use a disposable account database, dedicated external service credentials and a recovery snapshot. Keep the original CC files read-only. If file organization needs to be demonstrated, provide a disposable writable copy in a separate sandbox.

## Check the review setup

The [review notes](../../apps/ios/store/en-US/review-notes.txt) explain the two accounts, web search, the physical music folder and optional automation. This installation has no acquisition service. If Apple needs to exercise automated searches, arrange a separate authorized environment and provide access or discuss it with Apple before submitting. A metadata search or a local save does not demonstrate that integration.

The release fills the private fields in the notes from the environment. The admin login will be sent to Apple when a real App Store release runs. Use only disposable credentials on a genuinely isolated host. Source checks cannot prove network isolation.

1. Set the public `REVIEW_SERVER_URL` in `.env.review`. Confirm the server’s `/api/server` ID matches the generated `REVIEW_SERVER_ID` before entering credentials.
2. Keep `REVIEW_USERNAME`, `REVIEW_PASSWORD`, `REVIEW_ADMIN_USERNAME` and `REVIEW_ADMIN_PASSWORD` in the ignored `.env.review` generated above. Never put these values in Git or screenshots.
3. From the repo root run `node --env-file-if-exists=.env --env-file=.env.review apps/ios/scripts/release.mjs check-review`. This verifies the server ID before authentication, signs in both roles, checks the source, named albums and private wishlists, then signs out. It makes no App Store Connect calls.
4. Set `REVIEW_TEST_DETAILS` with the actual device and OS matrix, regional behavior, data retention and any additional testing instructions. Complete the private contact fields in [the example configuration](../../.env.example). Check that the description and test steps match the signed build. Include the music credits with review information.
5. The [release command](release.md) synchronizes notes and submits in one pass. Use `DRY_RUN=1` to preview proposed operations. Manual edits to the Notes field may be overwritten. Neither a dry run nor a successful account check means Apple has approved the setup.

## Publish the public pages

The NAS’s Caddy serves the [privacy policy](https://tracklist.me/privacy), [support](https://tracklist.me/support) and [music credits](https://tracklist.me/credits) without sign-in. The root stays with the web player. Public assets live under `/playarr-site/`. The app's account deletion guide links to [the relevant support section](https://tracklist.me/support#account-deletion). Support uses public GitHub Issues. Never post private account details there.

Edit the three HTML files, stylesheet and assets under `apps/ios/store/site/`. Run these commands from the Mac for a new publication.

```sh
bash scripts/review/site.sh --package
bash scripts/review/site.sh --publish user@nas
node scripts/review/check-site.mjs
```

The first command checks the links and builds `review-media/Playarr-Site.zip`. The second stages just those documents and the referenced resources in the existing Caddy configuration volume. It keeps a private backup in `/volume1/docker/playarr-review/.pages-<release>/original`, validates the new Caddyfile and reloads in place. The NAS checks the pages, stylesheet and both server identities and restores the previous configuration if verification fails. Keep the previous asset directory while its backup is needed. The final command checks the live files against the checkout byte for byte, catching the web app’s HTML fallback even if it answers HTTP 200. A browser that already has an older Playarr service worker can still open the player until the worker update is deployed and activated.

## Other checks before submission

- **Support and privacy links.** The app links to these pages before and after sign-in. Verify the live [support](https://tracklist.me/support) and [privacy](https://tracklist.me/privacy) pages from a clean browser after publishing. See [1.5](https://developer.apple.com/app-store/review/guidelines/#developer-information) and [2.1](https://developer.apple.com/app-store/review/guidelines/#app-completeness).
- **Login and payment.** Playarr uses its own server login. Optional scrobbling integrations do not authenticate a Playarr account. An additional login option does not appear necessary under [4.8](https://developer.apple.com/app-store/review/guidelines/#login-services). The app has no paid unlocks or subscription. Recheck [section 3](https://developer.apple.com/app-store/review/guidelines/#business) if the business model changes.
- **Music rights.** Attach evidence for recordings, compositions, artwork, artist photos and lyrics. Keep creator credits, source URLs, exact license versions and changes, and display required attribution. Verify permission for streaming, offline copies, processing and screenshots separately. Check third-party service terms across the app. A Creative Commons demo library alone cannot settle [5.2.1–3](https://developer.apple.com/app-store/review/guidelines/#intellectual-property). Use fictional account details and all-ages screenshots under [2.3.8–9](https://developer.apple.com/app-store/review/guidelines/#2.3.8).
- **Privacy and accounts.** Explain the review server operator’s access, optional scrobbling, device storage, retention and deletion. Verify consent and privacy answers against actual data flows under [5.1.1–2](https://developer.apple.com/app-store/review/guidelines/#data-collection-and-storage). Verify [in-app deletion](https://developer.apple.com/help/app-review/guideline-reference/5-1-1-account-deletion/) using a disposable third account. The [deletion endpoint](../../apps/server/src/routes/accounts.ts) verifies the current password, clears both linked listening services and protects the last administrator. Signing out alone leaves the account intact.
- **Playback and extensions.** Describe the [widgets and control](../../apps/ios/PlayarrWidgets/PlayarrWidgets.swift) in the listing under [4.4](https://developer.apple.com/app-store/review/guidelines/#extensions). Test the signed build with background audio, Siri, widgets and [CarPlay](https://developer.apple.com/carplay/). Include a working voice request using the licensed library and explain how to try each feature. Check [2.5.4, 2.5.11 and 2.5.16](https://developer.apple.com/app-store/review/guidelines/#2.5.4).
- **Shared content.** Recheck the [age-rating answers](../../apps/ios/store/app.json) against the full app, including Discover and shared playlists. Assess whether [1.2](https://developer.apple.com/app-store/review/guidelines/#user-generated-content) applies to household sharing and address filtering, reporting, blocking and contact requirements where applicable.
- **Submission details.** Capture real iPhone and iPad screenshots, test on physical devices, verify the distribution build’s entitlements and privacy manifest, and check the active SDK requirements. Confirm the App Privacy questionnaire, content rights, age rating, export compliance, country availability, EU trader status where applicable and review contact in App Store Connect. Check for any unresolved agreements or Apple processing warnings. Upload the music evidence with the review information. The local listing validator checks text and screenshot files. It cannot verify the live pages, credentials or declarations.
