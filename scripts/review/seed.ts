import { randomBytes, randomUUID } from 'node:crypto';
import { mkdirSync, writeFileSync, lstatSync, existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { parseEnv } from 'node:util';
import { Accounts } from '../../apps/server/src/accounts/accounts.ts';
import { CatalogStore } from '../../apps/server/src/catalog/store.ts';
import { openDatabase } from '../../apps/server/src/db.ts';
import { MIXES_KEY } from '../../apps/server/src/mixes/settings.ts';
import { REQUESTS_KEY } from '../../apps/server/src/routes/settings.ts';
import { serverId } from '../../apps/server/src/routes/server.ts';

export const musicRoot = '/host/creative-commons';

// The deployment never reads the checkout's .env or the household database. Keep the passwords
// on the Mac. Only the regular Playarr password hashes travel with the initial SQLite database.
export function reviewIdentity(file: string) {
  if (!existsSync(file)) {
    const password = () => randomBytes(24).toString('base64url');
    writeFileSync(file, [
      '# Only for the isolated review instance. Keep this file private.',
      'REVIEW_SERVER_ID=' + randomUUID(),
      'REVIEW_USERNAME=listener',
      'REVIEW_PASSWORD=' + password(),
      'REVIEW_ADMIN_USERNAME=library-admin',
      'REVIEW_ADMIN_PASSWORD=' + password(),
      '# Set REVIEW_SERVER_URL to the public HTTPS origin after configuring the proxy.',
      '',
    ].join('\n'), { flag: 'wx', mode: 0o600 });
  }
  const stat = lstatSync(file);
  if (!stat.isFile() || (stat.mode & 0o077) !== 0) throw new Error('Review credentials must be in a private regular file (mode 600).');
  const env = parseEnv(readFileSync(file, 'utf8'));
  if (!/^[0-9a-f-]{36}$/.test(env.REVIEW_SERVER_ID ?? '') ||
      env.REVIEW_USERNAME !== 'listener' || env.REVIEW_ADMIN_USERNAME !== 'library-admin' ||
      !env.REVIEW_PASSWORD || !env.REVIEW_ADMIN_PASSWORD || env.REVIEW_PASSWORD === env.REVIEW_ADMIN_PASSWORD) {
    throw new Error('The dedicated review credential file is incomplete. Existing credentials were left untouched.');
  }
  return env;
}

export async function provision(directory: string, credentials: string, root = musicRoot) {
  const env = reviewIdentity(credentials);
  // Never migrate or reinitialize an existing directory on the Mac or NAS.
  mkdirSync(directory, { mode: 0o700 });
  const db = openDatabase(directory);
  try {
    const store = new CatalogStore(db);
    store.setAppSetting('server.id', env.REVIEW_SERVER_ID!);
    store.setAppSetting(REQUESTS_KEY, JSON.stringify({ enabled: false, searchOnAdd: false }));
    store.setAppSetting(MIXES_KEY, JSON.stringify({ analyzeLibrary: true }));
    const id = store.addSource('folder', 'Creative Commons', { path: root, access: 'local' });
    const accounts = new Accounts(db);
    const admin = accounts.update(accounts.owner().id, {
      username: env.REVIEW_ADMIN_USERNAME!, name: 'Library Admin', role: 'admin', requestAccess: 'wishlist', sources: [id],
    });
    const member = accounts.create({
      username: env.REVIEW_USERNAME!, name: 'Sam', role: 'member', requestAccess: 'wishlist', canRequest: true, sources: [id],
    });
    await accounts.setPassword(admin.id, env.REVIEW_ADMIN_PASSWORD!);
    await accounts.setPassword(member.id, env.REVIEW_PASSWORD!);
    if (accounts.setupMode() || serverId(store) !== env.REVIEW_SERVER_ID ||
        !(await accounts.verify(admin.username, env.REVIEW_ADMIN_PASSWORD!)) ||
        !(await accounts.verify(member.username, env.REVIEW_PASSWORD!))) {
      throw new Error('Review server setup did not verify.');
    }
    db.exec('PRAGMA wal_checkpoint(TRUNCATE)');
  } finally {
    db.close();
  }
  writeFileSync(join(directory, 'instance-id'), env.REVIEW_SERVER_ID + '\n', { mode: 0o600, flag: 'wx' });
}
