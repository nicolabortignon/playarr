import type { Account, CreatedAccount, ListedAccount, SessionInfo, SetupCode } from '@playarr/shared';
import Fastify from 'fastify';
import { describe, expect, it } from 'vitest';
import { Accounts } from '../accounts/accounts.ts';
import { authHook } from '../accounts/auth.ts';
import { Sessions } from '../accounts/sessions.ts';
import { SetupCodes } from '../accounts/setupCodes.ts';
import { CatalogStore } from '../catalog/store.ts';
import { freshDb } from '../catalog/testFixtures.ts';
import { recordFixture } from '../testing/recordFixture.ts';
import { accountRoutes } from './accounts.ts';

/** Setup codes are random: the fixtures get a fixed one. */
const CODE = 'K7PQ2MXA';
const pinCode = (code: SetupCode): SetupCode => ({ ...code, code: CODE, link: code.link.replace(code.code, CODE) });

async function setup({ claimed = true, trustProxy = false, publicUrl = undefined as string | undefined } = {}) {
  const db = freshDb();
  const store = new CatalogStore(db);
  const cc = store.addSource('folder', 'Creative Commons');
  const accounts = new Accounts(db);
  const sessions = new Sessions(db);
  const setupCodes = new SetupCodes(db);
  const app = Fastify({ trustProxy });
  app.decorateRequest('auth', null);
  app.addHook('onRequest', authHook({ accounts, sessions }));
  accountRoutes(app, { accounts, sessions, setupCodes, publicUrl });
  const sam = accounts.create({ username: 'sam', name: 'Sam', role: 'member', canRequest: false, sources: null });
  if (claimed) {
    await accounts.setPassword(1, 'correct horse');
    await accounts.setPassword(sam.id, 'sams password');
  }
  const admin = sessions.create(1, 'Mac', 'web').token;
  const member = sessions.create(sam.id, 'iPhone', 'ios').token;
  const as = (token: string) => ({ authorization: `Bearer ${token}`, host: 'nas:4000' });
  return { db, accounts, sessions, app, cc, sam, admin, member, as };
}

describe('account routes', () => {
  it('lets admins list and add accounts, each new one with a setup code and link', async () => {
    const { app, cc, admin, member, as } = await setup();
    const res = await app.inject({ method: 'POST', url: '/api/accounts', headers: as(admin), payload: { username: 'reviewer', name: 'App Review', role: 'member', canRequest: false, sources: [cc] } });
    expect(res.statusCode).toBe(201);
    const { account, setup: code } = res.json() as CreatedAccount;
    expect(account).toMatchObject({ username: 'reviewer', name: 'App Review', role: 'member', canRequest: false, sources: [cc], hasPassword: false });
    expect(code.code).toMatch(/^[A-HJKMNP-Z2-9]{8}$/);
    expect(code.link).toBe(`http://nas:4000/redeem?code=${code.code}`);
    recordFixture('account-created', res, (answer: CreatedAccount) => ({ ...answer, setup: pinCode(answer.setup) }));
    const all = await app.inject({ url: '/api/accounts', headers: as(admin) });
    expect(all.json()).toHaveLength(3);
    recordFixture('accounts', all);
    const list = await app.inject({ url: '/api/accounts', headers: as(member) });
    expect(list.statusCode).toBe(403);
    expect(list.json()).toEqual({ error: 'Only an admin can see this' });
    expect((await app.inject({ method: 'POST', url: '/api/accounts', headers: as(member), payload: { username: 'x', name: 'X', role: 'admin', canRequest: true, sources: null } })).statusCode).toBe(403);
    const bad = await app.inject({ method: 'POST', url: '/api/accounts', headers: as(admin), payload: { username: 'sam', name: 'Sam', role: 'member', canRequest: false, sources: null } });
    expect(bad.json()).toEqual({ error: 'That username is taken' });
  });

  it('lists how many songs each account has played and how many playlists it has made', async () => {
    const { db, app, sam, admin, as } = await setup();
    const play = db.prepare(
      `INSERT INTO plays (recording_id, played_at, hour, weekday, seconds, skipped, account_id) VALUES (?, ?, 20, 1, 200, ?, ?)`,
    );
    play.run('rec-1', '2026-11-04T20:00:00Z', 0, sam.id);
    play.run('rec-2', '2026-11-04T20:04:00Z', 0, sam.id);
    play.run('rec-3', '2026-11-04T20:08:00Z', 1, sam.id); // skipped: not counted, as in Your listening
    play.run('rec-1', '2026-11-04T21:00:00Z', 0, 1);
    db.prepare(`INSERT INTO playlists (name, created_at, updated_at, account_id) VALUES ('Road trip', '2026-11-04', '2026-11-04', ?)`).run(sam.id);
    const listed = (await app.inject({ url: '/api/accounts', headers: as(admin) })).json() as ListedAccount[];
    expect(listed.map(({ username, plays, playlists }) => ({ username, plays, playlists }))).toEqual([
      { username: 'home', plays: 1, playlists: 0 },
      { username: 'sam', plays: 2, playlists: 1 },
    ]);
  });

  it('lets only an admin lock what a member may change on their devices', async () => {
    const { app, sam, admin, member, as } = await setup();
    const locked = await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(admin), payload: { locked: ['playback'] } });
    expect((locked.json() as Account).locked).toEqual(['playback']);
    const me = await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(member), payload: { locked: [] } });
    expect(me.statusCode).toBe(403);
    const unknown = await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(admin), payload: { locked: ['volume'] } });
    expect(unknown.statusCode).toBe(400);
  });

  it('lets members change their own name, and nothing else', async () => {
    const { app, sam, member, as } = await setup();
    expect((await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(member), payload: { name: 'Samantha' } })).json()).toMatchObject({ name: 'Samantha' });
    expect((await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(member), payload: { role: 'admin' } })).statusCode).toBe(403);
    expect((await app.inject({ method: 'PATCH', url: '/api/accounts/1', headers: as(member), payload: { name: 'Mine' } })).statusCode).toBe(403);
  });

  it('lets admins change rights and library access', async () => {
    const { app, cc, sam, admin, as } = await setup();
    const res = await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(admin), payload: { canRequest: true, sources: [cc] } });
    expect(res.json()).toMatchObject({ canRequest: true, requestAccess: 'on', sources: [cc] });
    expect((await app.inject({ method: 'PATCH', url: '/api/accounts/1', headers: as(admin), payload: { role: 'member' } })).statusCode).toBe(409);
  });

  it('lets an admin make a member ask an admin first before a request goes to Lidarr', async () => {
    const { app, sam, admin, member, as } = await setup();
    const res = await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(admin), payload: { requestAccess: 'ask' } });
    expect(res.json()).toMatchObject({ canRequest: true, requestAccess: 'ask' });
    // Not something a member can change for themselves.
    expect((await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(member), payload: { requestAccess: 'on' } })).statusCode).toBe(403);
    expect((await app.inject({ method: 'PATCH', url: `/api/accounts/${sam.id}`, headers: as(admin), payload: { requestAccess: 'later' } })).statusCode).toBe(400);
  });

  it('resets an account: signed out everywhere, password gone, a new setup code', async () => {
    const { app, accounts, sam, admin, member, as } = await setup();
    const res = await app.inject({ method: 'POST', url: `/api/accounts/${sam.id}/reset`, headers: as(admin) });
    expect((res.json() as SetupCode).code).toMatch(/^[A-HJKMNP-Z2-9]{8}$/);
    recordFixture('setup-code', res, pinCode);
    expect(accounts.get(sam.id)!.hasPassword).toBe(false);
    expect((await app.inject({ url: `/api/accounts/${sam.id}/sessions`, headers: as(member) })).statusCode).toBe(401);
  });

  it('never deletes the last admin', async () => {
    const { app, sam, admin, as } = await setup();
    expect((await app.inject({ method: 'DELETE', url: '/api/accounts/1', headers: as(admin) })).statusCode).toBe(409);
    const left = await app.inject({ method: 'DELETE', url: `/api/accounts/${sam.id}`, headers: as(admin) });
    expect((left.json() as Account[]).map((a) => a.id)).toEqual([1]);
  });

  describe('POST /api/accounts/me/delete', () => {
    const url = '/api/accounts/me/delete';
    const method = 'POST' as const;

    it('requires the current member’s password, accepts no target id and signs out all of their devices', async () => {
      const { app, sam, accounts, sessions, admin, member, as } = await setup();
      const tablet = sessions.create(sam.id, 'Tablet', 'ios');
      const headers = as(member);
      const payload = { password: 'sams password' };
      expect((await app.inject({ method, url, payload, headers: { 'x-playarr': '1' } })).statusCode).toBe(401);
      expect((await app.inject({ method, url, headers, payload: {} })).statusCode).toBe(400);
      expect((await app.inject({ method, url, headers, payload: { ...payload, id: 1 } })).statusCode).toBe(400);
      expect((await app.inject({ method, url, headers, payload: { password: 'correct horse' } })).statusCode).toBe(403);
      expect(accounts.get(sam.id)).toBeDefined();
      expect((await app.inject({ method, url, headers, payload })).statusCode).toBe(204);
      expect(accounts.get(sam.id)).toBeUndefined();
      expect(accounts.setupMode()).toBe(false);
      expect(sessions.resolve(member)).toBeUndefined();
      expect(sessions.resolve(tablet.token)).toBeUndefined();
      expect(sessions.resolve(admin)?.accountId).toBe(1);
    });

    it('requires another admin with a password before an admin deletes their own account', async () => {
      const { app, accounts, sam, admin, as } = await setup();
      const remove = () => app.inject({ method, url, headers: as(admin), payload: { password: 'correct horse' } });
      expect((await remove()).statusCode).toBe(409);
      accounts.create({ username: 'invited', name: 'Invited', role: 'admin', canRequest: false, sources: null });
      const waiting = await remove();
      expect(waiting.statusCode).toBe(409);
      expect(waiting.json().error).toContain('set their password');
      accounts.update(sam.id, { role: 'admin' });
      expect((await app.inject({ method: 'DELETE', url: '/api/accounts/1', headers: as(admin) })).statusCode).toBe(409);
      expect((await remove()).statusCode).toBe(204);
      expect(accounts.setupMode()).toBe(false);
      expect(await accounts.verify('sam', 'sams password')).toMatchObject({ role: 'admin' });
    });

    it('rejects setup mode and a session revoked while checking the password', async () => {
      const unclaimed = await setup({ claimed: false });
      const payload = { password: 'sams password' };
      expect((await unclaimed.app.inject({ method, url, payload, headers: { 'x-playarr': '1' } })).statusCode).toBe(401);
      const { accounts, sessions, sam, member } = await setup();
      const session = sessions.resolve(member)!;
      const deletion = accounts.removeSelf(sam.id, session.id, payload.password);
      sessions.removeAll(sam.id);
      await expect(deletion).rejects.toMatchObject({ status: 401 });
      expect(accounts.get(sam.id)).toBeDefined();
    });

    it('keeps browser origin protection and expires this account’s cookies on deletion', async () => {
      const { app, sam, member } = await setup();
      const payload = { password: 'sams password' };
      const cookie = `playarr_session=${member}`;
      expect((await app.inject({ method, url, payload, headers: { cookie } })).statusCode).toBe(403);
      const headers = { cookie, 'x-playarr': '1' };
      expect((await app.inject({ method, url, headers, payload: { ...payload, expectedAccountId: 1 } })).statusCode).toBe(409);
      const result = await app.inject({ method, url, headers, payload: { ...payload, expectedAccountId: sam.id } });
      expect(result.statusCode).toBe(204);
      expect(result.headers['set-cookie']).toEqual([expect.stringContaining('playarr_session=;'), expect.stringContaining(`playarr_kept_${sam.id}=;`)]);
    });

    it('keeps an active admin after another admin’s password was reset', async () => {
      const { app, accounts, sam, member, admin, as } = await setup();
      accounts.update(sam.id, { role: 'admin' });
      const reset = (id: number, token: string) => app.inject({ method, url: `/api/accounts/${id}/reset`, headers: as(token) });
      expect((await reset(1, member)).statusCode).toBe(200);
      expect((await reset(sam.id, admin)).statusCode).toBe(401);
      expect((await reset(sam.id, member)).statusCode).toBe(409);
      const result = await app.inject({ method, url, headers: as(member), payload: { password: 'sams password' } });
      expect(result.statusCode).toBe(409);
      expect(accounts.setupMode()).toBe(false);
    });
  });

  it('lists and ends sessions, for the account itself or an admin', async () => {
    const { app, sam, admin, member, as } = await setup();
    const listed = await app.inject({ url: `/api/accounts/${sam.id}/sessions`, headers: as(member) });
    const own = listed.json() as SessionInfo[];
    expect(own).toEqual([expect.objectContaining({ device: 'iPhone', platform: 'ios', current: true })]);
    recordFixture('sessions', listed);
    expect(((await app.inject({ url: `/api/accounts/${sam.id}/sessions`, headers: as(admin) })).json() as SessionInfo[])[0]!.current).toBe(false);
    expect((await app.inject({ url: '/api/accounts/1/sessions', headers: as(member) })).statusCode).toBe(403);
    const ended = await app.inject({ method: 'DELETE', url: `/api/accounts/${sam.id}/sessions/${own[0]!.id}`, headers: as(admin) });
    expect(ended.json()).toEqual([]);
    expect((await app.inject({ url: `/api/accounts/${sam.id}/sessions`, headers: as(member) })).statusCode).toBe(401);
  });

  it('makes no setup codes before the owner has set up the server', async () => {
    const { app } = await setup({ claimed: false });
    const headers = { 'x-playarr': '1' };
    expect((await app.inject({ url: '/api/accounts', headers })).statusCode).toBe(200); // the home network, as before
    expect((await app.inject({ method: 'POST', url: '/api/accounts', headers, payload: { username: 'x', name: 'X', role: 'member', canRequest: false, sources: null } })).statusCode).toBe(409);
    expect((await app.inject({ method: 'POST', url: '/api/accounts/2/reset', headers })).statusCode).toBe(409);
  });

  describe('setup links', () => {
    const forwarded = { 'x-forwarded-host': 'music.example.com', 'x-forwarded-proto': 'https' };
    const linkOf = async (options: Parameters<typeof setup>[0]) => {
      const { app, sam, admin, as } = await setup(options);
      const res = await app.inject({ method: 'POST', url: `/api/accounts/${sam.id}/reset`, headers: { ...as(admin), ...forwarded } });
      return (res.json() as SetupCode).link.replace(/\?code=.*$/, '');
    };

    it('use PUBLIC_URL when it’s set', async () => {
      expect(await linkOf({ publicUrl: 'https://playarr.example.org', trustProxy: true })).toBe('https://playarr.example.org/redeem');
    });

    it('follow the forwarded host and protocol only behind a trusted proxy', async () => {
      expect(await linkOf({ trustProxy: true })).toBe('https://music.example.com/redeem');
    });

    it('otherwise use the Host header and the connection’s own protocol', async () => {
      expect(await linkOf({})).toBe('http://nas:4000/redeem');
    });
  });
});
