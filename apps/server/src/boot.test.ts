import { spawn, type ChildProcess } from 'node:child_process';
import { mkdirSync, mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { afterEach, describe, expect, it } from 'vitest';

const serverDir = fileURLToPath(new URL('..', import.meta.url));

/** The server as `pnpm dev` runs it, on a port of its own, with empty folders and nothing from this machine's .env. */
function boot(localFoldersOnly = false) {
  const dir = mkdtempSync(join(tmpdir(), 'playarr-boot-'));
  const music = join(dir, 'music');
  if (localFoldersOnly) mkdirSync(music);
  const child = spawn(join(serverDir, 'node_modules/.bin/tsx'), ['--disable-warning=ExperimentalWarning', 'src/index.ts'], {
    cwd: serverDir,
    env: {
      PATH: process.env.PATH,
      HOME: dir,
      DATA_DIR: join(dir, 'data'),
      CACHE_DIR: join(dir, 'cache'),
      PORT: '0',
      HOST: '127.0.0.1',
      BONJOUR: 'off',
      MEDIA_SOURCE: 'local',
      ...(localFoldersOnly && { LOCAL_FOLDERS_ONLY: 'on', FOLDER_ROOTS: music }),
    },
    stdio: ['ignore', 'pipe', 'pipe'],
  });
  let output = '';
  child.stdout!.on('data', (d: Buffer) => (output += d));
  child.stderr!.on('data', (d: Buffer) => (output += d));
  const lines = () =>
    output.split('\n').flatMap((line) => {
      try {
        return [JSON.parse(line) as { msg?: string; level?: number }];
      } catch {
        return [];
      }
    });
  return { child, dir, lines, music, output: () => output };
}

/** What `read` finds, once it finds something; fails with the server's log after `ms`. */
async function until<T>(read: () => T | undefined, ms: number, log: () => string): Promise<T> {
  const deadline = Date.now() + ms;
  for (;;) {
    const found = read();
    if (found !== undefined) return found;
    if (Date.now() > deadline) throw new Error(`Timed out; the server said:\n${log()}`);
    await new Promise((resolve) => setTimeout(resolve, 50));
  }
}

const exited = (child: ChildProcess) =>
  new Promise<number | null>((resolve) => (child.exitCode !== null ? resolve(child.exitCode) : child.once('exit', (code) => resolve(code))));

let running: ReturnType<typeof boot> | undefined;
const listening = (server: ReturnType<typeof boot>) =>
  until(
    () => server.lines().map((l) => /^Server listening at (http:\/\/127\.0\.0\.1:\d+)$/.exec(l.msg ?? '')?.[1]).find(Boolean),
    45_000,
    server.output,
  );

afterEach(() => {
  if (running && running.child.exitCode === null) running.child.kill('SIGKILL');
  if (running) rmSync(running.dir, { recursive: true, force: true });
  running = undefined;
});

describe('the server', () => {
  it('starts, answers, and closes cleanly on SIGTERM', { timeout: 60_000 }, async () => {
    const server = (running = boot());
    const address = await listening(server);

    const res = await fetch(`${address}/api/health`, { headers: { 'x-request-id': 'boot-test' } });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ database: { ok: true } });
    expect(res.headers.get('x-request-id')).toBe('boot-test');
    expect(res.headers.get('x-content-type-options')).toBe('nosniff');

    server.child.kill('SIGTERM');
    expect(await exited(server.child)).toBe(0);
    // Nothing logged at error or worse on the way: a crash, a failed promise, a migration gone wrong.
    expect(server.lines().filter((l) => (l.level ?? 0) >= 50)).toEqual([]);
  });

  it('enforces local folders at the HTTP boundary for both current and earlier clients', { timeout: 60_000 }, async () => {
    const server = (running = boot(true));
    const address = await listening(server);
    const change = (path: string, body: object, method = 'POST') =>
      fetch(`${address}/api/settings/${path}`, {
        method, headers: { 'x-playarr': '1', 'content-type': 'application/json' }, body: JSON.stringify(body),
      });
    expect(await (await change('folders/browse', { path: server.music })).json()).toMatchObject({ path: server.music });
    const added = await change('sources', { kind: 'folder', settings: { path: server.music } });
    expect(added.status).toBe(201);
    const { id } = (await added.json()) as { id: number };
    const settings = { url: 'http://127.0.0.1:1', apiKey: 'test' };
    const connection = { access: 'ssh', host: '127.0.0.1', port: 1, user: 'test' };
    for (const response of [
      await change('sources/test', settings),
      await change('sources', { kind: 'manager', settings }),
      await change('sources', { kind: 'lidarr', settings }),
      await change('folders/browse', { connection }),
      await change('sources', { kind: 'folder', settings: { ...connection, path: '/music' } }),
      await change(`sources/${id}`, { settings: { ...connection, path: '/music' } }, 'PATCH'),
    ]) {
      expect(response.status).toBe(403);
      expect(await response.text()).toContain('LOCAL_FOLDERS_ONLY');
    }
    expect((await change(`sources/${id}`, { name: 'Albums' }, 'PATCH')).status).toBe(200);
    server.child.kill('SIGTERM');
    expect(await exited(server.child)).toBe(0);
  });
});
