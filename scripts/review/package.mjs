// Prepare a small source-only build context from the working tree, including new files.
// A separate directory holds the new database. Never transfer a real .env, NAS login or local library.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { copyFileSync, existsSync, lstatSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { parseEnv } from 'node:util';

const repo = fileURLToPath(new URL('../../', import.meta.url));
export const buildFiles = [
  'package.json', 'pnpm-lock.yaml', 'pnpm-workspace.yaml', 'tsconfig.base.json', '.dockerignore',
  'docker/Dockerfile', 'scripts/check-design.mjs',
  'apps/server/package.json', 'apps/server/tsconfig.json', 'apps/server/tsup.config.ts',
  'apps/web/package.json', 'apps/web/index.html', 'apps/web/tsconfig.json', 'apps/web/tsconfig.sw.json',
  'apps/web/vite.config.ts', 'apps/web/vitest.config.ts',
  'packages/shared/package.json', 'packages/shared/tsconfig.json', 'packages/mix/package.json', 'packages/mix/tsconfig.json',
];
const folders = ['apps/server/src', 'apps/server/assets', 'apps/web/src', 'apps/web/public', 'packages/shared/src', 'packages/mix/src'];

export function pack(destination) {
  const target = resolve(destination);
  const copy = (file, name) => {
    const from = join(repo, file);
    if (!lstatSync(from).isFile()) throw new Error('Expected a regular file at ' + file);
    const to = join(target, name);
    mkdirSync(dirname(to), { recursive: true });
    copyFileSync(from, to);
  };
  const list = execFileSync('git', ['ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', ...folders], { cwd: repo, encoding: 'utf8' });
  const inputs = list.split('\0').filter((path) => /\.(ts|tsx|css|svg|png|woff2?|onnx|txt|md|sh)$/.test(path) && existsSync(join(repo, path)));
  if (!inputs.includes('apps/server/src/index.ts') || !inputs.includes('apps/web/src/main.tsx')) throw new Error('Incomplete checkout');
  const env = parseEnv(readFileSync(join(repo, '.env.review'), 'utf8'));
  const id = readFileSync(join(repo, 'review-media/private/seed/instance-id'), 'utf8').trim();
  if (!id || id !== env.REVIEW_SERVER_ID) throw new Error('Review identity mismatch');
  const url = env.REVIEW_SERVER_URL || '';
  if (url && !/^https:\/\/[a-z0-9.-]+\.[a-z]{2,}(:\d{1,5})?$/i.test(url)) throw new Error('Use an HTTPS origin without a trailing slash');
  const proxy = env.REVIEW_TRUST_PROXY || 'false';
  if (!/^[a-zA-Z0-9.,:/_-]+$/.test(proxy) || proxy === 'true') throw new Error('Use a specific proxy address or hostname');
  mkdirSync(target, { mode: 0o700 });
  const revision = createHash('sha256');
  for (const file of [...buildFiles, ...inputs].sort()) {
    copy(file, 'src/' + file);
    revision.update(file).update('\0').update(readFileSync(join(target, 'src', file)));
  }
  writeFileSync(join(target, 'src/REVISION'), revision.digest('hex') + '\n');
  copy('review-media/private/seed/playarr.db', 'config/playarr.db');
  copy('review-media/private/seed/instance-id', 'config/instance-id');
  copy('docker/compose.review.yaml', 'compose.yaml');
  copy('scripts/review/start.sh', 'start.sh');
  const sums = readFileSync(join(repo, 'review-media/Creative Commons/SHA256SUMS'));
  writeFileSync(join(target, 'music-checksum'), createHash('sha256').update(sums).digest('hex') + '\n');
  writeFileSync(join(target, 'proxy.env'), 'REVIEW_SERVER_URL=' + url + '\nREVIEW_TRUST_PROXY=' + proxy + '\n');
  console.log('Prepared ' + (buildFiles.length + inputs.length) + ' build files, an isolated database and NAS configuration.');
}

if (import.meta.main) pack(process.argv[2]);
