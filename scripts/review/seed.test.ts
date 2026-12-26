import assert from 'node:assert/strict';
import { test } from 'node:test';
import { mkdtempSync, readFileSync, rmSync, statSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { Accounts } from '../../apps/server/src/accounts/accounts.ts';
import { CatalogStore } from '../../apps/server/src/catalog/store.ts';
import { openDatabase } from '../../apps/server/src/db.ts';
import { readRequestSettings } from '../../apps/server/src/routes/settings.ts';
import { serverId } from '../../apps/server/src/routes/server.ts';
import { musicRoot, provision, reviewIdentity } from './seed.ts';

test('creates an already claimed server with two scoped logins, no cleartext credentials or remote sources', async (t) => {
  const temp = mkdtempSync(join(tmpdir(), 'playarr-seed-'));
  t.after(() => rmSync(temp, { recursive: true, force: true }));
  const file = join(temp, '.env.review');
  const dir = join(temp, 'config');
  await provision(dir, file);
  const env = reviewIdentity(file);
  assert.equal(statSync(file).mode & 0o777, 0o600);
  const bytes = readFileSync(join(dir, 'playarr.db'));
  assert.ok(!bytes.includes(env.REVIEW_PASSWORD!) && !bytes.includes(env.REVIEW_ADMIN_PASSWORD!));
  const db = openDatabase(dir);
  try {
    const store = new CatalogStore(db);
    const sources = store.listSources();
    assert.equal(sources.length, 1);
    assert.deepEqual(sources[0]!.settings, { path: musicRoot, access: 'local' });
    assert.equal(serverId(store), env.REVIEW_SERVER_ID);
    assert.equal(readRequestSettings(store).enabled, false);
    const accounts = new Accounts(db);
    assert.equal(accounts.setupMode(), false);
    assert.equal(accounts.list().length, 2);
    for (const prefix of ['REVIEW_', 'REVIEW_ADMIN_']) {
      const login = await accounts.verify(env[prefix + 'USERNAME']!, env[prefix + 'PASSWORD']!);
      assert.equal(login?.role, prefix === 'REVIEW_' ? 'member' : 'admin');
      assert.deepEqual(login?.sources, [sources[0]!.id]);
      assert.equal(login?.requestAccess, 'wishlist');
    }
    await assert.rejects(provision(dir, file), /EEXIST/);
    assert.equal(reviewIdentity(file).REVIEW_SERVER_ID, env.REVIEW_SERVER_ID);
  } finally {
    db.close();
  }
});
