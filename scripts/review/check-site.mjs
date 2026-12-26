// An SPA fallback also returns 200. Verify the actual documents and each local resource.
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { STORE } from '../../apps/ios/scripts/store.mjs';

const read = (file) => readFileSync(join(STORE, 'site', file));
export async function checkSite(origin = 'https://tracklist.me') {
  const files = new Map([['/playarr-site/site.css', 'site.css']]);
  for (const slug of ['privacy', 'support', 'credits']) {
    const file = slug + '.html';
    files.set('/' + slug, file);
    for (const [, asset] of read(file).toString().matchAll(/(?:href|src)="\/playarr-site\/(assets\/[^"]+)"/g)) {
      files.set('/playarr-site/' + asset, asset);
    }
  }
  for (const [, font] of read('site.css').toString().matchAll(/url\(["']?(assets\/[^"')]+)/g)) {
    files.set('/playarr-site/' + font, font);
  }
  const failures = [];
  await Promise.all([...files].map(async ([path, file]) => {
    try {
      const res = await fetch(origin + path, { redirect: 'error', cache: 'no-store', signal: AbortSignal.timeout(15000) });
      if (res.status !== 200) throw Error('HTTP ' + res.status);
      if (file.endsWith('.html') && !res.headers.get('content-type')?.startsWith('text/html')) throw Error('expected HTML');
      if (!Buffer.from(await res.arrayBuffer()).equals(read(file))) throw Error('content differs from the package');
    } catch (error) {
      failures.push(path + ' — ' + (error.cause?.code || error.message));
    }
  }));
  if (failures.length) throw Error(failures.sort().join('\n'));
  console.log('Verified all three public pages and ' + (files.size - 3) + ' resources on ' + origin);
}
if (import.meta.main) await checkSite().catch((err) => { console.error(err.message); process.exitCode = 1; });
