import type { AlbumRequest, CreatedAccount, SignInResponse } from '@playarr/shared';
import Fastify from 'fastify';
import { describe, expect, it, onTestFinished, vi } from 'vitest';
import { Accounts } from '../accounts/accounts.ts';
import { authHook } from '../accounts/auth.ts';
import { Sessions } from '../accounts/sessions.ts';
import { SetupCodes } from '../accounts/setupCodes.ts';
import { twoSources } from '../accounts/testAccess.ts';
import type { FileResolver } from '../catalog/files.ts';
import type { Matcher } from '../catalog/matcher.ts';
import { Organizer } from '../catalog/organizer.ts';
import { SourceManager } from '../catalog/sources.ts';
import type { Config } from '../config.ts';
import { Discover } from '../discover/discover.ts';
import { MusicBrainz } from '../discover/musicbrainz.ts';
import { Requests } from '../discover/requests.ts';
import { LidarrClient } from '../lidarr/client.ts';
import type { MediaSource } from '../media/index.ts';
import { Reachability } from '../reachability/reachability.ts';
import { UpdateBridge } from '../update/bridge.ts';
import { accountRoutes } from './accounts.ts';
import { apiRoutes } from './api.ts';
import { apiVersion } from './apiVersion.ts';
import { authRoutes } from './auth.ts';
import { discoverRoutes } from './discover.ts';
import { readRequestSettings, REQUESTS_KEY, settingsRoutes } from './settings.ts';
import { streamRoutes } from './stream.ts';

const v2 = { 'x-playarr': '1', 'x-playarr-api': '2' };
const artist = { id: '11111111-1111-1111-1111-111111111111', name: 'Massive Attack' };
const album = { mbid: '22222222-2222-2222-2222-222222222222', artistName: artist.name, albumTitle: 'Mezzanine' };

vi.mock('../discover/deezer.ts', () => ({
  searchDeezerTracks: async () => [{
    id: 1, title: 'Angel', title_short: 'Angel', rank: 10, duration: 379,
    artist: { id: 2, name: 'Massive Attack' }, album: { id: 3, title: 'Mezzanine' },
  }],
  deezerArtistPicture: async () => undefined,
}));

/** A real catalog and sessions. Public metadata is stubbed, and any call to the configured manager fails the test. */
async function setup({ managedAlbum = false } = {}) {
  const { db, store, library, cc } = await twoSources();
  const app = Fastify();
  const network = vi.spyOn(globalThis, 'fetch').mockRejectedValue(new Error('Unexpected network call'));
  onTestFinished(async () => {
    await app.close();
    library.stop();
    db.close();
    const calls = network.mock.calls.slice();
    vi.restoreAllMocks();
    expect(calls).toEqual([]);
  });
  const accounts = new Accounts(db);
  const sessions = new Sessions(db);
  const setupCodes = new SetupCodes(db);
  await accounts.setPassword(1, 'owner password');
  const admin = { ...v2, authorization: `Bearer ${sessions.create(1, 'Computer', 'web').token}` };
  if (managedAlbum) {
    // A shared request the manager would be polled about, with the very same id as a private wish.
    db.prepare(`INSERT INTO album_requests (mbid, keys, title, artist_name, requested_at, requested_by, lidarr_album_id)
      VALUES (?, '["massive attack|mezzanine"]', ?, ?, '2026-12-01', 1, 42)`).run(album.mbid, album.albumTitle, album.artistName);
    db.prepare('INSERT INTO album_request_askers (mbid, account_id, asked_at) VALUES (?, 1, ?)').run(album.mbid, '2026-12-01');
  }
  const lidarr = new LidarrClient('https://manager.invalid', 'test', 0);
  const mb = new MusicBrainz('test');
  vi.spyOn(mb, 'searchArtists').mockResolvedValue([{ ...artist, score: 100 }]);
  vi.spyOn(mb, 'artistReleaseGroups').mockResolvedValue([{
    id: album.mbid, title: album.albumTitle, 'primary-type': 'Album', 'artist-credit': [{ name: artist.name, artist }],
  }]);
  const requestSettings = () => readRequestSettings(store);
  const requests = new Requests(lidarr, mb, library, { db }, requestSettings);
  apiVersion(app);
  app.decorateRequest('auth', null);
  app.addHook('onRequest', authHook({ accounts, sessions }));
  authRoutes(app, { accounts, sessions, setupCodes });
  accountRoutes(app, { accounts, sessions, setupCodes });
  discoverRoutes(app, { requests, discover: new Discover(lidarr, mb, requests), library });
  apiRoutes(app, {
    db, library, lidarr, requestSettings, config: { pathMap: [] } as unknown as Config,
    media: { kind: 'local', check: async () => {} } as unknown as MediaSource,
  });
  streamRoutes(app, { library, files: {} as FileResolver });
  settingsRoutes(app, {
    library, store, lidarr, sources: new SourceManager(store, lidarr, { info: () => {} }), matcher: {} as Matcher,
    organizer: new Organizer(store), fingerprints: false, shares: false, updates: new UpdateBridge(undefined), reachability: new Reachability(),
  });
  const invite = await app.inject({
    method: 'POST', url: '/api/accounts', headers: admin,
    payload: { username: 'sam', name: 'Sam', role: 'member', sources: [cc], canRequest: true, requestAccess: 'wishlist' },
  });
  expect(invite.statusCode).toBe(201);
  const { account, setup: code } = invite.json<CreatedAccount>();
  const session = await app.inject({
    method: 'POST', url: '/api/auth/redeem', headers: v2, payload: { code: code.code, password: 'member password', platform: 'ios' },
  });
  expect(session.statusCode).toBe(200);
  const { token } = session.json<SignInResponse>();
  const member = { ...v2, authorization: `Bearer ${token}` };
  const legacy = { 'x-playarr': '1', authorization: member.authorization };
  return { app, db, store, member, legacy, admin, cc, accountUrl: `/api/accounts/${account.id}` };
}

describe('private wishlist HTTP API', () => {
  it('scopes the account, settings and media to the chosen source even with automatic searches disabled', async () => {
    const { app, store, member, cc, accountUrl } = await setup();
    store.setAppSetting(REQUESTS_KEY, JSON.stringify({ enabled: false }));
    const get = (url: string) => app.inject({ url, headers: member });
    expect((await get('/api/auth/me')).json()).toMatchObject({ role: 'member', requestAccess: 'wishlist', canRequest: true, sources: [cc] });
    const health = (await get('/api/health')).json();
    expect(health).toMatchObject({ ok: true, requests: true, wishlistOnly: true, library: { albums: 1, tracks: 1 } });
    expect(health).not.toHaveProperty('manager');
    expect((await get('/api/settings/sources')).json()).toMatchObject({ canEdit: false, sources: [{ id: cc, kind: 'folder' }] });
    expect((await get('/api/albums')).json()).toMatchObject([{ id: 80 }]);
    for (const url of ['/api/albums/70', '/stream/9000']) expect((await get(url)).statusCode).toBe(404);
    for (const url of ['/api/settings/requests', '/api/accounts']) expect((await get(url)).statusCode).toBe(403);
    const promote = await app.inject({ method: 'PATCH', url: accountUrl, headers: member, payload: { requestAccess: 'on', sources: null } });
    expect(promote.statusCode).toBe(403);
    expect((await app.inject({ method: 'POST', url: '/api/wishlist', headers: member, payload: album })).json()).toMatchObject({ wishlistOnly: true });
  });

  it('ignores payload permissions, saves once across client versions, and keeps the album out of approval', async () => {
    const { app, db, admin, member, legacy } = await setup();
    const payload = { ...album, accountId: 1, requestAccess: 'on', wishlistOnly: false, askFirst: false, role: 'admin' };
    const saved = await app.inject({ method: 'POST', url: '/api/requests', headers: legacy, payload });
    expect(saved.statusCode).toBe(200);
    const wish = saved.json<AlbumRequest>();
    expect(wish).toMatchObject({ mbid: album.mbid, title: album.albumTitle, mine: true, wishlistOnly: true, unseen: false });
    expect((await app.inject({ method: 'POST', url: '/api/wishlist', headers: member, payload })).json()).toEqual(wish);
    expect((await app.inject({ url: '/api/wishlist', headers: member })).json()).toEqual([wish]);
    expect((await app.inject({ url: '/api/requests', headers: legacy })).json()).toEqual([wish]);
    expect((await app.inject({ url: '/api/requests', headers: admin })).json()).toEqual([]);
    expect((await app.inject({ url: '/api/wishlist' })).statusCode).toBe(401);
    expect(db.prepare('SELECT * FROM album_requests').all()).toEqual([]);
    const approve = `/api/requests/${wish.mbid}/approve`;
    expect((await app.inject({ method: 'POST', url: approve, headers: member })).statusCode).toBe(403);
    expect((await app.inject({ method: 'POST', url: approve, headers: admin })).statusCode).toBe(404);
    expect((await app.inject({ method: 'DELETE', url: `/api/wishlist/${wish.mbid}`, headers: member })).statusCode).toBe(204);
    expect((await app.inject({ url: '/api/requests', headers: legacy })).json()).toEqual([]);
  });

  it('keeps a shared request and inaccessible album out of search, artist pages and private operations', async () => {
    const { app, db, member, legacy } = await setup({ managedAlbum: true });
    const get = (url: string) => app.inject({ url, headers: member });
    expect((await get('/api/discover/search?q=Massive%20Attack')).json()).toMatchObject({
      albums: [{ mbid: album.mbid, availability: { state: 'none' } }],
      tracks: [{ title: 'Angel', availability: { state: 'none' } }],
    });
    expect((await get(`/api/discover/artists/${artist.id}`)).json()).toMatchObject({ albums: [{ availability: { state: 'none' } }] });
    expect((await get('/api/discover/artist-lookup?name=Massive%20Attack')).json()).toEqual({ mbid: artist.id });
    expect((await get('/api/requests')).json()).toEqual([]);
    expect((await app.inject({ method: 'POST', url: '/api/wishlist', headers: member, payload: album })).statusCode).toBe(200);
    expect((await get('/api/wishlist')).json()).toMatchObject([{ mbid: album.mbid, wishlistOnly: true }]);
    expect((await app.inject({ method: 'DELETE', url: `/api/requests/${album.mbid}`, headers: legacy })).statusCode).toBe(204);
    expect((await get('/api/wishlist')).json()).toEqual([]);
    expect(db.prepare('SELECT account_id FROM album_request_askers').all()).toEqual([{ account_id: 1 }]);
  });

  it('rejects stale v2 additions and removals in both directions on the same session', async () => {
    const { app, admin, member, accountUrl } = await setup();
    const change = (requestAccess: string) => app.inject({ method: 'PATCH', url: accountUrl, headers: admin, payload: { requestAccess } });
    const add = (url: string) => app.inject({ method: 'POST', url, headers: member, payload: album });
    const remove = (base: string) => app.inject({ method: 'DELETE', url: `${base}/${album.mbid}`, headers: member });
    expect((await add('/api/wishlist')).statusCode).toBe(200);
    expect((await change('on')).statusCode).toBe(200);
    expect((await add('/api/wishlist')).statusCode).toBe(409);
    expect((await remove('/api/wishlist')).statusCode).toBe(409);
    expect((await change('wishlist')).statusCode).toBe(200);
    expect((await add('/api/requests')).statusCode).toBe(409);
    expect((await remove('/api/requests')).statusCode).toBe(409);
    expect((await app.inject({ url: '/api/wishlist', headers: member })).json()).toMatchObject([{ mbid: album.mbid }]);
    expect((await change('off')).statusCode).toBe(200);
    expect((await add('/api/wishlist')).statusCode).toBe(403);
    expect((await remove('/api/wishlist')).statusCode).toBe(403);
  });
});
