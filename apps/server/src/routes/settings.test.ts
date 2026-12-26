import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import Fastify from 'fastify';
import { describe, expect, it, onTestFinished, vi } from 'vitest';
import { account, actAs, asAccount } from '../accounts/testAccess.ts';
import { FolderAccess } from '../catalog/folderAccess.ts';
import { Organizer } from '../catalog/organizer.ts';
import { SourceManager } from '../catalog/sources.ts';
import { CatalogStore } from '../catalog/store.ts';
import { flacBytes, freshDb, mezzanine, tempDir } from '../catalog/testFixtures.ts';
import { LidarrClient } from '../lidarr/client.ts';
import { ProbeError } from '../reachability/probe.ts';
import { Reachability } from '../reachability/reachability.ts';
import { recordFixture } from '../testing/recordFixture.ts';
import { startSshServer } from '../testing/sshServer.ts';
import { UpdateBridge } from '../update/bridge.ts';
import { readRequestSettings, REQUESTS_KEY, settingsRoutes } from './settings.ts';

const HOME = '192.168.1.20';
const AWAY = '203.0.113.5';
const lidarr = { kind: 'manager', name: 'Library manager', settings: { url: 'http://manager:8686', apiKey: 'secret-key' } };

function setup(matcher = fakeMatcher(), lidarrClient = fakeLidarr(), updates = new UpdateBridge(undefined), reachability = new Reachability()) {
  const store = new CatalogStore(freshDb());
  const sources = new SourceManager(store, new LidarrClient(), { info: () => {} });
  const library = { refresh: vi.fn(async () => {}), reload: vi.fn(), refreshing: false };
  const app = Fastify();
  settingsRoutes(app, {
    sources,
    library,
    matcher,
    store,
    organizer: new Organizer(store),
    fingerprints: true,
    shares: false,
    lidarr: lidarrClient,
    updates,
    reachability,
  });
  return { app, store, sources, library, matcher, lidarr: lidarrClient };
}

function fakeLidarr(configured = true) {
  return {
    configured,
    rootFolders: vi.fn(async () => [
      { id: 1, path: '/music', accessible: true, freeSpace: 1000, defaultQualityProfileId: 1, defaultMetadataProfileId: 1 },
    ]),
    qualityProfiles: vi.fn(async () => [{ id: 1, name: 'Lossless', items: [] }]),
    metadataProfiles: vi.fn(async () => [{ id: 1, name: 'Standard' }]),
  };
}

function fakeMatcher() {
  return {
    reviewGroups: vi.fn(() => [{ groupKey: 'g', artistName: 'A', files: [], candidates: [] }]),
    refreshReviewDetailsSoon: vi.fn(),
    applyRelease: vi.fn(async () => {}),
    ignore: vi.fn(),
    search: vi.fn(async () => {}),
    rename: vi.fn(),
    enqueue: vi.fn(),
  };
}

describe('settings routes', () => {
  it('lets admin accounts change settings from anywhere, and members from nowhere', async () => {
    const { app } = setup();
    actAs(app, [account(1, { role: 'admin' }), account(2)]);
    expect((await app.inject({ method: 'GET', url: '/api/settings/folders', headers: asAccount(2), remoteAddress: HOME })).statusCode).toBe(403);
    expect((await app.inject({ method: 'GET', url: '/api/settings/folders', headers: asAccount(1), remoteAddress: AWAY })).statusCode).toBe(200);
    expect((await app.inject({ method: 'GET', url: '/api/settings/sources', headers: asAccount(2), remoteAddress: HOME })).json().canEdit).toBe(false);
    expect((await app.inject({ method: 'GET', url: '/api/settings/sources', headers: asAccount(1), remoteAddress: AWAY })).json().canEdit).toBe(true);
  });

  it('browses folders from the home network only', async () => {
    const { app } = setup();
    const away = await app.inject({ method: 'GET', url: '/api/settings/folders', remoteAddress: AWAY });
    expect(away.statusCode).toBe(403);
    const home = await app.inject({ method: 'GET', url: '/api/settings/folders', remoteAddress: HOME });
    expect(home.json()).toMatchObject({ path: null, folders: [{ path: '/' }] });
  });

  it('browses over a connection from the home network only', async () => {
    const { app } = setup();
    const away = await app.inject({ method: 'POST', url: '/api/settings/folders/browse', payload: {}, remoteAddress: AWAY });
    expect(away.statusCode).toBe(403);
    const home = await app.inject({ method: 'POST', url: '/api/settings/folders/browse', payload: {}, remoteAddress: HOME });
    expect(home.json()).toMatchObject({ path: null });
  });

  it('validates remote connection fields', async () => {
    const res = await setup().app.inject({
      method: 'POST',
      url: '/api/settings/sources',
      payload: { kind: 'folder', settings: { access: 'ssh', host: 'nas', user: 'me', port: 99999, path: '/m' } },
      remoteAddress: HOME,
    });
    expect(res.statusCode).toBe(400);
  });

  it('says which folder locations work, to the home network only', async () => {
    const { app } = setup();
    const home = await app.inject({ method: 'GET', url: '/api/settings/folders/access', remoteAddress: HOME });
    expect(home.json()).toEqual({ smb: false });
    recordFixture('folder-access', home);
    const away = await app.inject({ method: 'GET', url: '/api/settings/folders/access', remoteAddress: AWAY });
    expect(away.statusCode).toBe(403);
  });

  it('validates SMB connection fields', async () => {
    const { app } = setup();
    const badPort = await app.inject({
      method: 'POST',
      url: '/api/settings/sources',
      payload: { kind: 'folder', settings: { access: 'smb', host: 'nas', user: 'me', port: 0, path: '/music' } },
      remoteAddress: HOME,
    });
    expect(badPort.statusCode).toBe(400);
    expect(badPort.json().error).toMatch(/port/);
    const badDomain = await app.inject({
      method: 'POST',
      url: '/api/settings/folders/browse',
      payload: { connection: { access: 'smb', host: 'nas', user: 'me', domain: 'x'.repeat(101) } },
      remoteAddress: HOME,
    });
    expect(badDomain.statusCode).toBe(400);
    expect(badDomain.json().error).toMatch(/domain/);
  });

  it('accepts a folder path', async () => {
    const res = await setup().app.inject({
      method: 'POST',
      url: '/api/settings/sources',
      payload: { kind: 'folder', settings: { path: '/definitely/not/here' } },
      remoteAddress: HOME,
    });
    expect(res.statusCode).toBe(400);
    expect(res.json().error).toMatch(/doesn’t exist/);
  });

  it('saves a remote folder with the host key it showed, and its password only for that address', async () => {
    const nas = await startSshServer({ user: 'me', password: 'pw', dirs: ['/music'] });
    onTestFinished(() => nas.close());
    const { app, sources, store } = setup();
    const folders = new FolderAccess(store, { ffmpeg: 'ffmpeg', fpcalc: 'fpcalc', localFingerprints: false });
    sources.useFolderAccess(folders);
    onTestFinished(() => folders.closeAll());
    const settings = { access: 'ssh', host: '127.0.0.1', port: nas.port, user: 'me', path: '/music' };
    const added = await app.inject({ method: 'POST', url: '/api/settings/sources', payload: { kind: 'folder', settings: { ...settings, password: 'pw' } }, remoteAddress: HOME });
    expect(added.statusCode).toBe(201);
    expect(added.json().settings.hostKey).toEqual({ type: 'ssh-ed25519', fingerprint: nas.fingerprint });
    expect(added.body).not.toContain('"pw"');
    const id = added.json().id as number;
    const moved = await app.inject({ method: 'PATCH', url: `/api/settings/sources/${id}`, payload: { settings: { ...settings, port: nas.port + 1 } }, remoteAddress: HOME });
    expect(moved.statusCode).toBe(400);
    expect(moved.json().error).toBe('Enter the password again for the new address');
    const renamed = await app.inject({ method: 'PATCH', url: `/api/settings/sources/${id}`, payload: { name: 'NAS', settings }, remoteAddress: HOME });
    expect(renamed.statusCode).toBe(200);
    expect(renamed.json().settings.hostKey.fingerprint).toBe(nas.fingerprint);
    expect(nas.logins.filter((l) => l.method === 'password').map((l) => l.password)).toEqual(['pw', 'pw']);
  });

  it('adds a source from the home network and starts a sync', async () => {
    const { app, library } = setup();
    const res = await app.inject({ method: 'POST', url: '/api/settings/sources', payload: lidarr, remoteAddress: HOME });
    expect(res.statusCode).toBe(201);
    expect(res.json()).toMatchObject({ kind: 'manager', secrets: ['apiKey'], settings: { url: 'http://manager:8686' } });
    expect(res.body).not.toContain('secret-key');
    expect(library.refresh).toHaveBeenCalled();
    recordFixture('settings-source', res);
    recordFixture('settings-sources', await app.inject({ method: 'GET', url: '/api/settings/sources', remoteAddress: HOME }));
  });

  it('refuses changes from outside the home network', async () => {
    const { app, store } = setup();
    const res = await app.inject({ method: 'POST', url: '/api/settings/sources', payload: lidarr, remoteAddress: AWAY });
    expect(res.statusCode).toBe(403);
    expect(store.listSources()).toEqual([]);
  });

  it('shows sources read-only, without settings, to remote visitors', async () => {
    const { app } = setup();
    await app.inject({ method: 'POST', url: '/api/settings/sources', payload: lidarr, remoteAddress: HOME });
    const res = await app.inject({ method: 'GET', url: '/api/settings/sources', remoteAddress: AWAY });
    expect(res.json()).toMatchObject({ canEdit: false, sources: [{ name: 'Library manager' }] });
    expect(res.json().sources[0].settings).toBeUndefined();
  });

  it('validates input', async () => {
    const res = await setup().app.inject({
      method: 'POST',
      url: '/api/settings/sources',
      payload: { settings: { url: 'not a url' } },
      remoteAddress: HOME,
    });
    expect(res.statusCode).toBe(400);
  });

  it('removes a source and rebuilds without syncing', async () => {
    const { app, store, library } = setup();
    const { id } = (
      await app.inject({ method: 'POST', url: '/api/settings/sources', payload: lidarr, remoteAddress: HOME })
    ).json();
    library.refresh.mockClear();
    const res = await app.inject({ method: 'DELETE', url: `/api/settings/sources/${id}`, remoteAddress: HOME });
    expect(res.statusCode).toBe(204);
    expect(store.listSources()).toEqual([]);
    expect(library.reload).toHaveBeenCalled();
    expect(library.refresh).not.toHaveBeenCalled();
  });

  it('answers 404 for an unknown source', async () => {
    const res = await setup().app.inject({
      method: 'PATCH',
      url: '/api/settings/sources/99',
      payload: { name: 'x' },
      remoteAddress: HOME,
    });
    expect(res.statusCode).toBe(404);
  });

  it('lists and resolves review groups from the home network', async () => {
    const { app, matcher } = setup();
    expect((await app.inject({ method: 'GET', url: '/api/settings/sources/1/review', remoteAddress: AWAY })).statusCode).toBe(403);
    const list = await app.inject({ method: 'GET', url: '/api/settings/sources/1/review', remoteAddress: HOME });
    expect(list.json()).toEqual([{ groupKey: 'g', artistName: 'A', files: [], candidates: [] }]);
    recordFixture('review-groups', list);
    const apply = await app.inject({ method: 'POST', url: '/api/settings/sources/1/review', payload: { groupKey: 'g', releaseId: 'rel-1' }, remoteAddress: HOME });
    expect(apply.statusCode).toBe(204);
    expect(matcher.applyRelease).toHaveBeenCalledWith(1, 'g', 'rel-1');
    await app.inject({ method: 'POST', url: '/api/settings/sources/1/review', payload: { groupKey: 'g', releaseId: null }, remoteAddress: HOME });
    expect(matcher.ignore).toHaveBeenCalledWith(1, 'g');
    await app.inject({ method: 'POST', url: '/api/settings/sources/1/review', payload: { groupKey: 'g', search: { artist: 'A', album: 'B' } }, remoteAddress: HOME });
    expect(matcher.search).toHaveBeenCalledWith(1, 'g', 'A', 'B');
    const names = { artist: '*NSYNC', album: 'No Strings Attached', titles: { 'a.flac': 'Bye Bye Bye' } };
    await app.inject({ method: 'POST', url: '/api/settings/sources/1/review', payload: { groupKey: 'g', names }, remoteAddress: HOME });
    expect(matcher.rename).toHaveBeenCalledWith(1, 'g', names);
  });

  it('matches a source again on request', async () => {
    const { app, matcher, store } = setup();
    const id = store.addSource('folder', 'Music', { path: '/m' });
    store.saveMatches(id, [{ rel: 'a', groupKey: 'g', state: 'auto', size: 1, mtimeMs: 1 }]);
    const res = await app.inject({ method: 'POST', url: `/api/settings/sources/${id}/rematch`, remoteAddress: HOME });
    expect(res.statusCode).toBe(202);
    expect(store.matches(id).size).toBe(0);
    expect(matcher.enqueue).toHaveBeenCalledWith(id);
  });

  it('saves the AcoustID key without ever sending it back', async () => {
    const { app } = setup();
    expect((await app.inject({ method: 'GET', url: '/api/settings/matching', remoteAddress: HOME })).json()).toEqual({ acoustid: false, fingerprints: true });
    const put = await app.inject({ method: 'PUT', url: '/api/settings/matching', payload: { acoustidKey: 'secret' }, remoteAddress: HOME });
    expect(put.json()).toEqual({ acoustid: true, fingerprints: true });
    recordFixture('matching', put);
    expect(put.body).not.toContain('secret');
    expect((await app.inject({ method: 'PUT', url: '/api/settings/matching', payload: { acoustidKey: 'x' }, remoteAddress: AWAY })).statusCode).toBe(403);
  });

  it('plans, applies and undoes organizing from the home network only', async () => {
    const t = tempDir();
    try {
      mkdirSync(join(t.dir, 'misc'));
      writeFileSync(join(t.dir, 'misc/a.flac'), flacBytes());
      const { app, store, library } = setup();
      const id = store.addSource('folder', 'Music', { path: t.dir });
      const sync = mezzanine();
      sync.copies = [{ ...sync.copies[0]!, ref: 'misc/a.flac', path: join(t.dir, 'misc/a.flac'), preferredId: undefined }];
      store.applySync(id, sync);

      expect((await app.inject({ method: 'GET', url: `/api/settings/sources/${id}/organize`, remoteAddress: AWAY })).statusCode).toBe(403);
      const plan = (await app.inject({ method: 'GET', url: `/api/settings/sources/${id}/organize`, remoteAddress: HOME })).json();
      expect(plan.moves).toEqual([expect.objectContaining({ from: 'misc/a.flac', to: 'Massive Attack/Mezzanine/01 Angel.flac' })]);

      const applied = await app.inject({ method: 'POST', url: `/api/settings/sources/${id}/organize`, payload: { moves: ['misc/a.flac'] }, remoteAddress: HOME });
      expect(applied.json()).toMatchObject({ moved: 1 });
      expect(library.reload).toHaveBeenCalled();

      const undone = await app.inject({ method: 'POST', url: `/api/settings/sources/${id}/organize/undo`, payload: { batchId: applied.json().batchId }, remoteAddress: HOME });
      expect(undone.json()).toMatchObject({ restored: 1 });
    } finally {
      t.cleanup();
    }
  });

  it('organizes folder sources only, and not while a scan runs', async () => {
    const { app, store, library } = setup();
    const lidarrId = store.addSource('lidarr', 'Lidarr', { url: 'http://lidarr:8686', apiKey: 'k' });
    expect((await app.inject({ method: 'GET', url: `/api/settings/sources/${lidarrId}/organize`, remoteAddress: HOME })).statusCode).toBe(404);
    library.refreshing = true;
    const busy = await app.inject({ method: 'POST', url: `/api/settings/sources/${lidarrId}/organize`, payload: { moves: [] }, remoteAddress: HOME });
    expect(busy.statusCode).toBe(409);
  });

  describe('requests', () => {
    const url = '/api/settings/requests';
    const options = {
      rootFolders: [{ path: '/music', freeSpace: 1000 }],
      qualityProfiles: [{ id: 1, name: 'Lossless' }],
      metadataProfiles: [{ id: 1, name: 'Standard' }],
    };

    it('starts with requests on and searching right away, with Lidarr’s choices', async () => {
      const res = await setup().app.inject({ method: 'GET', url, remoteAddress: HOME });
      expect(res.json()).toEqual({ enabled: true, searchOnAdd: true, manager: true, options });
      recordFixture('request-settings', res);
    });

    it('saves, reads back and clears choices', async () => {
      const { app, store } = setup();
      const put = await app.inject({
        method: 'PUT',
        url,
        payload: { enabled: false, searchOnAdd: false, rootFolderPath: '/music', qualityProfileId: 1, metadataProfileId: 1 },
        remoteAddress: HOME,
      });
      expect(put.statusCode).toBe(200);
      expect(put.json()).toMatchObject({ enabled: false, searchOnAdd: false, rootFolderPath: '/music', qualityProfileId: 1 });
      expect(readRequestSettings(store)).toEqual({
        enabled: false,
        searchOnAdd: false,
        rootFolderPath: '/music',
        qualityProfileId: 1,
        metadataProfileId: 1,
      });
      // A partial change leaves the rest; null clears a choice.
      const cleared = await app.inject({ method: 'PUT', url, payload: { qualityProfileId: null, enabled: true }, remoteAddress: HOME });
      expect(cleared.json()).toMatchObject({ enabled: true, searchOnAdd: false, rootFolderPath: '/music' });
      expect(cleared.json().qualityProfileId).toBeUndefined();
      expect((await app.inject({ method: 'GET', url, remoteAddress: HOME })).json().qualityProfileId).toBeUndefined();
    });

    it('is for the home network only', async () => {
      const { app, store } = setup();
      expect((await app.inject({ method: 'GET', url, remoteAddress: AWAY })).statusCode).toBe(403);
      const put = await app.inject({ method: 'PUT', url, payload: { enabled: false }, remoteAddress: AWAY });
      expect(put.statusCode).toBe(403);
      expect(readRequestSettings(store).enabled).toBe(true);
    });

    it('validates input', async () => {
      const { app } = setup();
      for (const payload of [{ enabled: 'yes' }, { qualityProfileId: 0 }, { metadataProfileId: 1.5 }, { rootFolderPath: 'x'.repeat(4097) }]) {
        expect((await app.inject({ method: 'PUT', url, payload, remoteAddress: HOME })).statusCode).toBe(400);
      }
    });

    it('says why Lidarr’s choices are missing', async () => {
      const lidarr = fakeLidarr();
      lidarr.qualityProfiles.mockRejectedValue(new Error('Cannot reach the library manager'));
      const res = await setup(fakeMatcher(), lidarr).app.inject({ method: 'GET', url, remoteAddress: HOME });
      expect(res.json()).toEqual({ enabled: true, searchOnAdd: true, manager: true, error: 'Cannot reach the library manager' });
    });

    it('asks nothing of Lidarr when there is none', async () => {
      const lidarr = fakeLidarr(false);
      const res = await setup(fakeMatcher(), lidarr).app.inject({ method: 'GET', url, remoteAddress: HOME });
      expect(res.json()).toEqual({ enabled: true, searchOnAdd: true, manager: false });
      expect(lidarr.rootFolders).not.toHaveBeenCalled();
    });

    it('ignores a damaged stored value', () => {
      const { store } = setup();
      store.setAppSetting(REQUESTS_KEY, '{not json');
      expect(readRequestSettings(store)).toEqual({ enabled: true, searchOnAdd: true });
      store.setAppSetting(REQUESTS_KEY, JSON.stringify({ enabled: 'no', qualityProfileId: -1, rootFolderPath: 5 }));
      expect(readRequestSettings(store)).toEqual({ enabled: true, searchOnAdd: true });
    });
  });

  describe('updates', () => {
    const url = '/api/settings/updates';
    const withFolder = () => {
      const { dir, cleanup } = tempDir();
      const heartbeat = Math.floor(Date.now() / 1000);
      // What the last check found too, so the recorded answer carries every field the apps decode.
      const found = { deployed: 'a'.repeat(40), latest: 'b'.repeat(40), channel: 'stable', release: 'v0.7.0', outcome: 'waiting' };
      writeFileSync(join(dir, 'status.json'), JSON.stringify({ state: 'idle', heartbeat, lastCheck: 0, lastUpdate: 0, ...found }));
      return { dir, cleanup, ...setup(fakeMatcher(), fakeLidarr(), new UpdateBridge(dir)) };
    };

    it('is for the home network only', async () => {
      const { app, dir, cleanup } = withFolder();
      try {
        expect((await app.inject({ method: 'GET', url, remoteAddress: AWAY })).statusCode).toBe(403);
        expect((await app.inject({ method: 'PUT', url, payload: { enabled: true }, remoteAddress: AWAY })).statusCode).toBe(403);
        expect((await app.inject({ method: 'POST', url: `${url}/check`, remoteAddress: AWAY })).statusCode).toBe(403);
        expect(existsSync(join(dir, 'settings.json'))).toBe(false);
        expect(existsSync(join(dir, 'request'))).toBe(false);
      } finally {
        cleanup();
      }
    });

    it('turns automatic updates on and asks for a check', async () => {
      const { app, dir, cleanup } = withFolder();
      try {
        const get = await app.inject({ method: 'GET', url, remoteAddress: HOME });
        expect(get.json()).toMatchObject({ available: true, enabled: false, intervalMinutes: 60, requested: false });
        const put = await app.inject({ method: 'PUT', url, payload: { enabled: true, intervalMinutes: 360 }, remoteAddress: HOME });
        expect(put.statusCode).toBe(200);
        expect(put.json()).toMatchObject({ enabled: true, intervalMinutes: 360 });
        expect(JSON.parse(readFileSync(join(dir, 'settings.json'), 'utf8'))).toEqual({ enabled: true, intervalMinutes: 360, channel: 'stable' });
        const check = await app.inject({ method: 'POST', url: `${url}/check`, remoteAddress: HOME });
        expect(check.json()).toMatchObject({ requested: true });
        recordFixture('updates', check);
        expect(existsSync(join(dir, 'request'))).toBe(true);
      } finally {
        cleanup();
      }
    });

    it('validates input, and takes nothing but enabled, the interval and a channel', async () => {
      const { app, dir, cleanup } = withFolder();
      try {
        const bad = [{ intervalMinutes: 30 }, { enabled: 'yes' }, { intervalMinutes: '60' }, { channel: 'main' }, { channel: 'v1.0.0' }, { channel: 'x/y' }];
        for (const payload of bad) {
          expect((await app.inject({ method: 'PUT', url, payload, remoteAddress: HOME })).statusCode).toBe(400);
        }
        await app.inject({ method: 'PUT', url, payload: { enabled: true, channel: 'edge', branch: 'evil', repo: 'x/y', ref: 'v1' }, remoteAddress: HOME });
        expect(JSON.parse(readFileSync(join(dir, 'settings.json'), 'utf8'))).toEqual({ enabled: true, intervalMinutes: 60, channel: 'edge' });
      } finally {
        cleanup();
      }
    });

    it('says why without the Docker setup', async () => {
      const { app } = setup();
      const get = await app.inject({ method: 'GET', url, remoteAddress: HOME });
      expect(get.json()).toMatchObject({ available: false, reason: expect.stringMatching(/Docker/) });
      const put = await app.inject({ method: 'PUT', url, payload: { enabled: true }, remoteAddress: HOME });
      expect(put.statusCode).toBe(409);
      expect(put.json().error).toMatch(/Docker/);
      expect((await app.inject({ method: 'POST', url: `${url}/check`, remoteAddress: HOME })).statusCode).toBe(409);
    });
  });

  describe('away from home', () => {
    const url = '/api/settings/reachability/check';
    /** https://music.example.com, whose name resolves to the home's public address, behind a router that doesn't loop back. */
    const behindRouter = () =>
      new Reachability({
        publicUrl: 'https://music.example.com',
        lookup: async () => [{ address: '203.0.113.7', family: 4 }],
        fetch: async () => Promise.reject(new ProbeError('connect ETIMEDOUT', 'connect', 'ETIMEDOUT')),
      });

    it('is for admins, and before setup the home network, only', async () => {
      const reachability = behindRouter();
      const check = vi.spyOn(reachability, 'check');
      const { app } = setup(fakeMatcher(), fakeLidarr(), new UpdateBridge(undefined), reachability);
      expect((await app.inject({ method: 'POST', url, remoteAddress: AWAY })).statusCode).toBe(403);
      expect(check).not.toHaveBeenCalled();

      const members = setup(fakeMatcher(), fakeLidarr(), new UpdateBridge(undefined), reachability).app;
      actAs(members, [account(1, { role: 'admin' }), account(2)]);
      expect((await members.inject({ method: 'POST', url, headers: asAccount(2), remoteAddress: HOME })).statusCode).toBe(403);
      expect(check).not.toHaveBeenCalled();
    });

    it('checks the public address from the server, step by step, saying what to do', async () => {
      const { app } = setup(fakeMatcher(), fakeLidarr(), new UpdateBridge(undefined), behindRouter());
      const res = await app.inject({ method: 'POST', url, remoteAddress: HOME });
      expect(res.statusCode).toBe(200);
      expect(res.json()).toMatchObject({
        verdict: 'unconfirmed',
        publicUrl: 'https://music.example.com',
        steps: [
          { id: 'address', status: 'ok' },
          { id: 'dns', status: 'ok', detail: 'music.example.com is 203.0.113.7.' },
          { id: 'connect', status: 'fail', fix: expect.stringMatching(/mobile data/) },
          { id: 'certificate', status: 'skipped' },
          { id: 'playarr', status: 'skipped' },
        ],
      });
      recordFixture('reachability', res);
    });

    it('says to set PUBLIC_URL when it isn’t set, without asking the network', async () => {
      const res = await setup().app.inject({ method: 'POST', url, remoteAddress: HOME });
      expect(res.json().verdict).toBe('unreachable');
      expect(res.json().steps[0]).toMatchObject({ id: 'address', status: 'fail', detail: 'PUBLIC_URL isn’t set.' });
    });
  });
});
