// Run via scripts/install-review.sh. This writes a fresh seed outside the container build context.
import { mkdirSync, mkdtempSync, renameSync, existsSync, lstatSync, readFileSync } from 'node:fs';
import { resolve, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { provision, reviewIdentity } from './seed.ts';

process.umask(0o077);
const repo = fileURLToPath(new URL('../../', import.meta.url));
const dir = resolve(repo, 'review-media/private');
const credentials = resolve(repo, '.env.review');
const seed = join(dir, 'seed');
mkdirSync(dir, { recursive: true, mode: 0o700 });
if (!lstatSync(dir).isDirectory()) throw new Error('Unsafe review data path');
if (existsSync(seed)) {
  if (!existsSync(credentials) || !lstatSync(seed).isDirectory() || !lstatSync(join(seed, 'playarr.db')).isFile() ||
      readFileSync(join(seed, 'instance-id'), 'utf8').trim() !== reviewIdentity(credentials).REVIEW_SERVER_ID) {
    throw new Error('Existing seed and credentials do not match. Nothing has been replaced.');
  }
  console.log('Using the existing review identity. No passwords changed.');
} else {
  const temp = mkdtempSync(join(dir, 'prepare-'));
  await provision(join(temp, 'seed'), credentials);
  renameSync(join(temp, 'seed'), seed);
  console.log('Created and checked two Save only accounts. Credentials are in .env.review on this Mac only.');
}
