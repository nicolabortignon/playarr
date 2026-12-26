# Accounts and access

Who may use a Playarr server, what each account may hear and change, and how a request proves who it is. The code lives in `apps/server/src/accounts/` (accounts, passwords, sessions, setup codes, rights), `apps/server/src/routes/auth.ts` and `routes/accounts.ts` (the routes), `apps/server/src/net.ts` (the home-network rules), `apps/server/src/cli.ts` (owner recovery), and `routes/server.ts` with `bonjour.ts` (how apps find the server). The web side (sign-in pages, the account switcher) is in [../web.md](../web.md).

A server is in one of two states:

1. **Setup mode**: no account has a password yet. Nobody signs in; every request acts as the owner, and the home network decides who may change settings.
2. **Set up**: at least one account has a password. Every `/api`, `/stream`, `/art` and `/transitions` request needs a session, except the few open routes below.

---

## 1. Accounts

An account (`accounts` table; `Accounts` in `accounts/accounts.ts`) has:

| field | what it is |
|---|---|
| `username` | 1 to 32 lowercase letters, digits, dots, dashes or underscores, starting with a letter or digit (`USERNAME` in `username.ts`). Matched in any case. |
| `name` | the display name, up to 40 characters, whitespace collapsed |
| `role` | `admin` or `member` |
| `canRequest` | may add to a wishlist. True for `on`, `ask` and `wishlist`. |
| `requestAccess` | `wishlist` saves privately without an automated search, `on` sends additions directly to the library manager, `ask` waits for admin approval (members only), `off` disables additions. A legacy update that sends only `canRequest: true` preserves the existing enabled mode. |
| `sources` | `null` for every source, or a list of source ids (`account_sources`) |
| `locked` | device settings a member may not change: `playback`, `appearance` (always empty for admins) |
| `password_hash` | scrypt, or none (the account can't sign in yet) |

The **owner** is the first admin by id: account 1 on every install that once had listener profiles, since accounts took over their ids (history, mixes and the ListenBrainz link stayed put).

Rules the service enforces, each with a 409:

- **There's always an admin.** The last admin can't be removed or made a member.
- **The last password stays.** The only account with a password can't have it reset or be removed (`keepAPassword`). With no password left the server would be back in setup mode, where every request is the owner's, from anywhere. Give another account a password first.
- **The owner comes first.** While in setup mode, accounts can't be created and passwords can't be reset: a setup code redeemed before the owner has a password would end setup mode and lock the owner out.

In iOS and the web app, use **Settings → Accounts → You → Delete my account**. Confirm with the current password and the final Delete action. The server rechecks that the session and password still match after verification. A sole administrator must first arrange another administrator with a password. An admin can remove a different account through the usual management controls.

Removing an account deletes its plays, mixes, favorites, playlists, personal wishlist, ListenBrainz token and Last.fm session. Its sessions, setup codes, source list and its share in requests (`album_request_askers`) go with it by foreign key. Songs it added to others' collaborative playlists stay there, no longer saying who added them. A request nobody else asked for stays on admins' lists.

### Passwords

`accounts/password.ts`. A password is 8 to 200 characters (`MIN_PASSWORD`), normalised to NFKC and hashed with scrypt (N = 16384, r = 8, p = 1, a 16-byte salt of its own, a 64-byte key), stored as `scrypt$N$r$p$salt$hash`. Checking compares in constant time. A sign-in with an unknown username is checked against a decoy hash, so it takes as long as a wrong password. Admins never choose anyone's password: they hand out setup codes.

### Setup codes

`accounts/setupCodes.ts`. A new account, or one whose password an admin reset, gets a one-time code to choose a password with:

- 8 characters from `ABCDEFGHJKMNPQRSTUVWXYZ23456789` (no 0/O or 1/I/L), typed in any case, with or without spaces or dashes;
- valid for 7 days, one per account (a new one replaces the old), stored as its SHA-256;
- with a link, `<origin>/redeem?code=…`. The origin is `PUBLIC_URL` when set; otherwise the address the visitor used, read from `X-Forwarded-Host`/`-Proto` only when the request came through a proxy trusted with `TRUST_PROXY` (`originOf` in `auth.ts`).

Redeeming (`POST /api/auth/redeem`) sets the password and signs the device in. A password that's too short leaves the code unused.

On an iPhone or iPad, the web's `/redeem` page also offers "Open in the Playarr app": the app's `playarr://redeem?server=<origin>&code=…` link, the origin being the address the page was opened at. Once the app is on sale, a link to the App Store goes under it (`APP_STORE_LIVE` in `apps/web/src/lib/appLink.ts`). Universal links, which would open the app from the https link itself, need a domain the app is built with, and every server has its own; they wait for a Playarr domain.

---

## 2. Sessions and tokens

`accounts/sessions.ts`. Signing in creates a session: a 256-bit random token (base64url) that the client keeps, stored on the server only as its SHA-256, so a copy of the database signs nobody in. Each session records the device name (up to 80 characters) and platform (up to 20, `web` by default), when it was made and when it was last seen (written at most once a minute). A session ends after 90 days unused, and a year after it began however much it's used (`SESSION_IDLE_MS`, `SESSION_MAX_AGE_MS`): the next request with its token gets 401 and the device signs in again. Ended sessions are deleted as they're met, as anyone signs in, and when a list of devices is asked for.

The token travels one of two ways (`credentials` in `auth.ts`):

- **The iOS app** sends `Authorization: Bearer <token>`.
- **The web** uses an HttpOnly cookie, `playarr_session` (`Path=/`, `SameSite=Lax`, `Max-Age` 400 days, `Secure` when the visitor came over HTTPS directly or per `X-Forwarded-Proto`). A cookie lets `<audio>`, `<img>` and the service worker work without adding headers.

Sign-in, setup and redeem all answer `{ token, account }` in the body and set no cookie. The web then calls `POST /api/auth/switch` with the token: the server checks it, makes it the session cookie, and keeps it in the browser as a cookie of its own for that account, `playarr_kept_<account id>` (`keptCookie`: HttpOnly, SameSite=Strict, sent only to `/api/auth`), so no script ever reads a token. Switching later is `POST /api/auth/switch` with `{ accountId }`: the server takes that account's kept cookie, and one that has ended (or names another account) is cleared with a 401. That's how a shared device switches between accounts ("Not X? Listen as Y") without passwords, and why `/api/auth/switch` is open: it authenticates by the token, in its body or its cookie. `localStorage['playarr.accounts']` lists only who's signed in (id, name, username). Tokens an older web app kept there in the clear go over once to `POST /api/auth/keep` (open too), which keeps each as its cookie, and leave localStorage then. Signing out ends the session and clears both cookies.

Each account sees its own devices and can sign any of them out; admins can for every account. A password reset signs the account out everywhere.

### Signing in a TV with a code

`accounts/deviceCodes.ts` (plan 9 §3). Nobody types a password with a TV remote, so the TV asks for a code instead: `POST /api/auth/device` (open) with its device name and platform answers `{ code, verifyUrl, pollToken, expiresIn, interval }`. The code is 8 characters from the setup codes' alphabet and lasts 10 minutes; `verifyUrl` is `<PUBLIC_URL or the address asked>/link?code=…`, which the TV shows as a QR code. Someone signed in on a phone or the web opens it: the web's `/link` page looks the code up (`POST /api/auth/device/lookup`, which says which device it's for) and approves it for the account listening there (`POST /api/auth/device/approve`), after switching to another account on that browser if they like. Meanwhile the TV polls `POST /api/auth/device/poll` with `pollToken` every 5 seconds: `pending`, then once `approved` with `{ token, account }`, a session of its own named by the device (platform `tv`), or `expired`. A code is approved once and collected once.

In the iOS app: someone not signed in in Safari lands on the web's sign-in page on the way to `/link`, which on an iPhone or iPad offers "Open in the Playarr app", the app's `playarr://link?server=<origin>&code=…` link. The app finds that server among its own (by the address, else by asking the address which server it is), looks the code up and approves it as an account signed in there (`SignInTVModel`). The token goes only to the server as the app knows it, never to the link's address.

Starting and polling are open, as signing in is: the code alone gets nobody anything, because approving it needs a session, and the session goes only to whoever holds `pollToken`, which never leaves the TV. Codes are kept in memory and only as SHA-256 hashes; a restart drops the ones waiting, and the TV starts again. A server in setup mode refuses to start one (409): the owner sets it up on a phone or computer first. Wrong codes looked up or approved count as failed tries (below); an address may start 20 codes in 15 minutes and poll 300 times.

### Sign-in limits

`accounts/rateLimit.ts`. Failed sign-ins and failed setup codes count per client address: 10 failures within a sliding 15 minutes, then 429 ("Too many tries") until the oldest ages out. Only addresses count, never usernames, so guessing at someone's username can't lock them out, and a success doesn't clear the count. The address is `req.ip`: the visitor's own behind a proxy trusted with `TRUST_PROXY`, otherwise the socket's. Beside each address's budget, every address outside the home network shares one: 100 failures among them within 15 minutes, and anyone outside is refused until the oldest ages out, so guessing spread over many addresses is stopped too. Home addresses keep only their own budgets, so someone outside can't lock the household out. Addresses with nothing recent are forgotten every minute or so, and at most 10,000 are remembered. The counts are in memory; a restart forgives. The home-address proof (section 8) has a limit of its own, 30 questions in 15 minutes, which counts every question, answered or not.

---

## 3. Every request: the auth hook

`authHook` in `accounts/auth.ts` runs on every request and sets `req.auth`:

1. **Playarr's own header.** A `/api/` request that isn't a GET, HEAD or OPTIONS must carry `X-Playarr: 1` (`isFromApp` in `net.ts`), unless it has a Bearer token. Other websites can't add a custom header without a CORS preflight, which Playarr never grants, so a page someone opens can't make the server rescan, rematch or update. Otherwise 403.
2. **A valid session** (Bearer or cookie) makes `req.auth` that account and session.
3. **Setup mode**: no valid session needed; `req.auth` is the owner, with no session.
4. **Otherwise** `req.auth` is null, and a request under `/api/`, `/stream/`, `/art/` or `/transitions/` gets 401 (`{ setup: false }`), unless it's one of the open routes:

`GET /api/server`, `GET /api/health`, `POST /api/auth/sign-in`, `/redeem`, `/setup`, `/switch` and `/keep`, `GET /api/auth/proof` (section 8), and a TV's `POST /api/auth/device` and `/device/poll` (section 2). `/api/health` tells an unsigned caller whether Lidarr, the music files and the database work, but not the library's size; why Lidarr or the music can't be reached, and Lidarr's version, only an admin hears ([api.md](api.md#library)). The web app's own pages are served to anyone, and so is `GET /reachable/:token`, outside `/api/`: the reachability check's own request arriving through the proxy, which answers only tokens of a check that's running and a plain 404 to anything else ([https.md](https.md)).

---

## 4. Setup mode and the home network

Setup mode keeps a fresh install (or one upgraded from profiles) working as before until the owner claims it. In setup mode:

- **Listening is open from anywhere**: the catalog, streams, art, history, favorites, playlists and requests, all as the owner.
- **Admin actions** (settings, sources, analysis, accounts) and **your own settings** (ListenBrainz, history) need a request from the home network.
- **Claiming the server** (`POST /api/auth/setup`, the web's `/setup` page) needs the home network too: the owner picks a name, a username (409 if it's another account's, naming whose) and a password, becomes an admin, and is signed in. Once any account has a password, setup answers 409.

`isLocalRequest` in `net.ts` decides "the home network". All three must hold:

1. **A local address**: loopback, private (RFC 1918), link-local or unique-local, read from the socket, never from a header.
2. **No proxy in between**: any `X-Forwarded-For`, `Forwarded` or `X-Real-IP` header fails it, because behind a proxy the socket is the proxy's and the visitor could be anywhere.
3. **Addressed by IP or a local name**: the `Host` is an IP address, `localhost`, a bare name (`nas`), or ends in `.local`, `.lan`, `.home.arpa` or `.internal`. This stops DNS rebinding: a web page can't reach the server through a domain of its own pointed at a home address. Other names the household uses go in `LOCAL_HOSTNAMES` (comma-separated).

Once set up, the home network gives no rights: admins change settings from anywhere and members can't, wherever they are.

### Behind a reverse proxy

`TRUST_PROXY` (`trustProxyOf` in `config.ts`) tells Fastify which proxies to believe about the visitor's address, host and protocol: `true` (any; only when nothing else can reach the port), comma-separated addresses, CIDRs, or `loopback`, `linklocal`, `uniquelocal`, or instead the proxies' names. A hop count is refused as a configuration error, since Fastify 5 would silently trust nobody. It affects sign-in limits, setup-code links and the cookie's `Secure` flag; it never makes a proxied request count as the home network. `PUBLIC_URL` is the address clients should use (setup links, `GET /api/server`); Settings → Away from home checks that it reaches this server over HTTPS ([https.md](https.md)).

A name (`playarr-caddy`, a container on the compose network) is believed at the addresses it has now, and only as the one proxy in front (`proxyNames.ts`): looked up as an absolute name every 30 s, and again at once, at most every 5 s, when a request with forwarded headers comes from a home address that isn't one of them, since Docker gives a container a new address when it's made again. Only home addresses count. Names and addresses don't mix in one list. The https profile's `PLAYARR_DOMAIN` makes `TRUST_PROXY` `playarr-caddy` and `PUBLIC_URL` `https://<domain>` unless they're set.

---

## 5. Rights per route

`accounts/rights.ts` holds the helpers routes use:

| helper | set up | setup mode |
|---|---|---|
| `requireAdmin` | admins | home network |
| `requireOwn` | any signed-in account | home network |
| `requireCanRequest` | accounts that may request | everyone |
| `requireLocalSetup` | refused (409) | home network |
| `requestsWaitForApproval` | true for an account that asks an admin first | false |
| `seesEveryRequest` | admins (everyone else sees their own requests) | everyone (all act as the owner) |

What that means in practice ([api.md](api.md) lists every route):

- **Admins** change settings: sources and folders, matching, requests, updates, how mixes are made, analysis, library refresh, rematching a file, and accounts; and they run Away from home's check of the public address. Members can read the source list (without connection settings) and Settings → Mixes, and get "Only an admin can change this".
- **Each account** has its own ListenBrainz link and listening history (`requireOwn`), favorites, playlists (private unless shared with the server; a shared one its owner makes collaborative takes songs from everyone, who add, move and remove them, while the rest stays its owner's), mixes, radio and stats.
- **Members** may rename themselves (only the name) and see and sign out their own devices.
- **Wishlist** is independent of library access. Save only applies to any account and never enqueues a managed search or approval. To restrict playback to licensed examples, also select only the curated folder as that account’s library. Admins can reconfigure sources, so use a separate installation when testing administration. See the [API](api.md).
- **File paths** in a song's metadata (Show metadata) appear only for admins.

### Each account's catalog

An account that hears only some sources gets a `LibraryView` of the catalog: the same catalog built from only the copies in those sources (`library.view(sources)` in `library/library.ts`). A song exists for it when it has a copy there, an album or artist when it has such a song, and a song's `fileId` is the best copy the account may hear. One view is made per distinct set of sources and shared by every account with that set; it rebuilds when the library changes. Routes narrow with `libraryOf(library, req)`, or `visibleRecordings` for lists of recording ids.

This covers the catalog and search, `/stream`, `/art`, `/transitions`, levels, mix maps and cue points, lyrics, metadata, favorites, playlists, mixes, radio, stats and Jump back in. What Discover's search finds is the whole server's, but its links into the library come from the account's view, so they never lead to a page that isn't there for it ([discover-and-requests.md](discover-and-requests.md#3-already-own-it-artist-and-album-links)); the list of requests is the account's own (an admin's, everyone's). How the catalog itself is built is in [sources-and-catalog.md](sources-and-catalog.md).

---

## 6. Owner recovery: `reset-password`

A forgotten password is reset on the server host, never over the network (`apps/server/src/cli.ts`):

```
docker exec playarr node server/dist/cli.js reset-password <username>   # Docker
node dist/cli.js reset-password <username>                               # native, in apps/server
pnpm -C apps/server reset-password <username>                            # development
```

It signs the account out everywhere and prints a setup code and link (on `PUBLIC_URL`, else `http://localhost:<PORT>`), valid for 7 days. The old password is cleared too, unless it's the only one on the server: clearing it would put the server back in setup mode until the code is used. It waits up to 5 s for a running server's writes rather than failing.

---

## 7. Finding the server

**`GET /api/server`** (open; `routes/server.ts`) answers which server this is: a UUID made once and kept in the database (`server.id`), so apps know it under any address; its name (`SERVER_NAME`, else the machine's name); the server version; `minAppVersion`, the oldest iOS app it works with (`MIN_APP_VERSION`, 1.0.0); `setup`; `publicUrl` when set; and, only while in setup mode, `ownerUsername` for the setup page to pre-fill.

**Bonjour** (`bonjour.ts`, through `bonjour-service`): after it starts listening, the server advertises itself on the home network as `_playarr._tcp` on its port, with TXT keys `id`, `v` (version), `name` (cut to fit 255 bytes) and `path` (`/`), so the iOS app lists it. It works for native installs and host-networked Docker; elsewhere the app takes an address. `BONJOUR=off` turns it off; a network without multicast only logs a warning. Anything can advertise a server's id, so the app takes a new home address from Bonjour only once the server there proves itself (section 8).

---

## 8. The home address

A server with a public address (`PUBLIC_URL`, say `https://tracklist.me`) that an iPhone also reached at home is kept under both addresses: the public one for every request, the home one (`http://192.168.1.103:4000`) for when the public one can't be reached, as at home behind a router without NAT loopback. But a private address names a different machine on every network, so the app sends its token there only once whatever answers has proven it's the server holding the session (`HomeAddress` in `PlayarrAPI`; `GET /api/auth/proof` and `Sessions.proof` here):

1. The app asks only after the public address failed to connect (no DNS, refused, timed out, no route, or a certificate that isn't the server's), and only on Wi-Fi or a wired network, never on mobile data or a hotspot (`LocalNetwork`, from `NWPathMonitor`). A certificate that isn't the server's counts: at home, a router without NAT loopback can answer the public address with its own page and certificate, and the home address is the way in there. A captive portal answers the same way, but the question the app then asks at the home address gets nothing from the portal, or anything else there, that proves it holds the session, so the token stays with the app.
2. It sends `GET /api/auth/proof?id=…&nonce=…` without its token: `nonce` is 256 fresh random bits, `id` is HMAC-SHA256(key: the token's SHA-256, message: `playarr-home-id:` + nonce), both base64url.
3. The server keeps each token only as its SHA-256 (section 2). For every session it works out the same HMAC from the stored hash and compares it with `id` in constant time, then answers `{ "proof": … }`, HMAC-SHA256(key: that session's stored hash, message: `playarr-home-proof:` + nonce). An id that's no session's is answered the same way from a random key, after the same work: every session is looked at either way and none stops the search early, so neither the answer nor its timing says which sessions exist.
4. The app checks the proof with its own SHA-256 of the token. Proven, the token goes to the home address, and requests go there first while it answers, until the phone changes network: on the next one it's asked again. An answer that proves nothing is kept for 10 minutes, no answer at all for 30 s.

The question carries nothing to answer it from: not the token, not its SHA-256 (the key itself), and `id` can't be worked back to either. A fresh nonce each time means an answer overheard can't be played back, and the fresh id that comes with it means an id overheard on one network doesn't follow the phone to the next.

What the route does besides:

- It's open, and asked without a token (it ignores one sent anyway). It wants Playarr's own header (`X-Playarr: 1`, section 3) although it's a GET: a web page can't send that to another site without asking first, so a page open on a phone at home can't spend the phone's questions (403 without it, not counted).
- It answers for real only a question straight from the home network (`isLocalRequest`, section 4: a local socket address, no proxy headers, addressed by IP or a local name). Anything else, which is how an impostor at the home address would pass the app's question on to the public one, gets the random-key answer.
- Every question counts toward the limit (section 2), answered or not: counting only the misses would let the limit say which ids matched.
- An older server answers 401 (set up) or 404 (in setup mode) there. The app takes that as unproven and keeps to the public address.

The app treats other answers from home the same way. A known server that Bonjour finds at a new home address takes it only once the server there has proven itself to one of its signed-in accounts (`ServerStore.discovered`). `GET /api/server` asked signed in as nobody (`AppModel.checkActiveServer`) goes to the home address only once it's proven to one of the server's accounts: its `publicUrl` could otherwise move the app, token and all, to a server of an impostor's choosing.

### Threat model

**Against:** a hostile device on another network (a café's Wi-Fi, a hotel's, an evil twin of the home network's name) at the server's home address, `192.168.1.103:4000` on that network, when the public address can't be reached from there, or the device's owner runs the network and blocks it. It can answer anything, read whatever is sent to it (the home address is plain HTTP), know the server's public address and id (from DNS and TLS names, or the open `GET /api/server`), and reach the server at its public address.

**What holds:**

- It never sees the token, or anything to answer the question from or reuse: only the question.
- It can't pass the question on to the server and hand back the answer: the server answers for real only questions straight from the home network, and a question passed on arrives through the proxy (forwarding headers, the public name) or from outside.
- It can't play back an answer, or carry one network's proof to another.
- It can't steer the app elsewhere: answers given without the token, and Bonjour's addresses, are taken from home only once it's proven.
- On mobile data or a hotspot, nothing goes to a home address at all.

**What it doesn't cover:**

- Someone on the home network itself: the home address is plain HTTP there, as before.
- A copy of the database: the stored hashes are the proof's keys, so someone with a copy and the network position above could answer the question and be sent the token.
- A reverse proxy that reaches the server from a local address with no forwarding headers and `Host` rewritten to an IP (nginx's `proxy_pass` with no `proxy_set_header` lines does that): a question passed on then looks like it came straight from home. It's the same limit as claiming a server in setup mode (section 4). Proxies that send `X-Forwarded-For` or keep the public `Host`, as Caddy, Traefik, Nginx Proxy Manager and cloudflared do unless told otherwise, don't have it.
- A server known only by its home address (no `PUBLIC_URL`): the app sends such a server the token wherever the phone is, as before. Asking it for the proof on every network would cut off servers from before the proof, and the home address reached over a VPN (Tailscale, WireGuard) on mobile data.
