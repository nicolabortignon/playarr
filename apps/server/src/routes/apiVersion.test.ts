import Fastify from 'fastify';
import { expect, it } from 'vitest';
import { apiVersion } from './apiVersion.ts';

it('uses neutral keys by default and in v2, retaining the v1 contract only for earlier apps', async () => {
  const app = Fastify();
  apiVersion(app);
  const source = { kind: 'manager', name: 'Library manager' };
  const fixtures = [
    ['/api/health', { manager: { ok: true } }],
    ['/api/settings/requests', { manager: false }],
    ['/api/settings/sources', { sources: [source, { kind: 'folder' }] }],
    ['/api/settings/sources/1', source],
    ['/api/diagnostics', { sources: [source] }],
    ['/api/tracks/1/metadata', { copies: [{ source }] }],
    ['/api/files/2/rematch', source],
  ] as const;
  for (const [url, body] of fixtures) {
    app.get(url.replace('/1/', '/:id/').replace('/2/', '/:fileId/').replace(/\/1$/, '/:id'), () => body);
  }
  for (const [url, body] of fixtures) {
    const legacy = await app.inject({ url, headers: { 'x-playarr': '1' } });
    expect(legacy.headers.vary).toContain('X-Playarr-API');
    expect(legacy.body).toContain('"lidarr"');
    for (const headers of [{}, { 'x-playarr': '1', 'x-playarr-api': '2' }]) {
      expect((await app.inject({ url, headers })).json()).toEqual(body);
    }
  }
  await app.close();
});
