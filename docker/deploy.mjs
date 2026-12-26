// Deploy Playarr to the NAS as a standalone Docker service (docker/compose.yaml), from this machine.
//
//   pnpm deploy:nas              have the NAS update itself from GitHub (docker/update.sh, on the channel in its Settings →
//                                Updates: main once its checks pass, for a NAS set up before channels), check it's up
//   pnpm deploy:nas --local      ship this machine's last commit instead (for work that isn't pushed)
//   pnpm deploy:nas --with-data  also copy this machine's favorites, playlists and song analysis,
//                                if the NAS has none yet (add --force-data to replace them)
//
// Uses the SSH settings in .env (SSH_HOST, SSH_USER, SSH_PASSWORD or SSH_PRIVATE_KEY_PATH); Docker on
// the NAS needs sudo, with NAS_SUDO_PASSWORD (default: SSH_PASSWORD). Secrets are never printed.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { createRequire } from 'node:module';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { DatabaseSync } from 'node:sqlite';

const root = new URL('..', import.meta.url).pathname;
const { Client } = createRequire(join(root, 'apps/server/package.json'))('ssh2');
const env = process.env;
const args = new Set(process.argv.slice(2));

const DIR = env.NAS_DIR || '/volume1/docker/playarr';
const MUSIC_DIR = env.NAS_MUSIC_DIR || '/volume2/data/media/music';
const LIDARR_URL = env.NAS_LIDARR_URL || env.LIDARR_URL;
const SUDO_PASSWORD = env.NAS_SUDO_PASSWORD || env.SSH_PASSWORD;
// From the deploy folder and without -f, so compose also merges compose.override.yaml (your own mounts).
const COMPOSE = `cd ${DIR} && docker compose`;

for (const [name, value] of Object.entries({ NAS_DIR: DIR, NAS_MUSIC_DIR: MUSIC_DIR })) {
  if (!/^\/[\w./-]+$/.test(value)) fail(`${name} must be a plain absolute path, got "${value}"`);
}
if (!env.SSH_HOST || !env.SSH_USER) fail('Set SSH_HOST and SSH_USER in .env');
if (!env.LIDARR_API_KEY || !LIDARR_URL) fail('Set LIDARR_URL (or NAS_LIDARR_URL) and LIDARR_API_KEY in .env');
if (!SUDO_PASSWORD) fail('Docker on the NAS needs sudo: set NAS_SUDO_PASSWORD (or SSH_PASSWORD) in .env');

const git = (...a) => execFileSync('git', a, { cwd: root, maxBuffer: 1 << 30 });
const local = args.has('--local');
const revision = git('rev-parse', '--short', 'HEAD').toString().trim();
if (local && git('status', '--porcelain').length) console.warn('! Uncommitted changes are not deployed: this ships the last commit.');
if (!local) {
  const head = git('rev-parse', 'HEAD').toString().trim();
  const remote = git('ls-remote', 'origin', 'refs/heads/main').toString().split('\t')[0];
  if (remote && remote !== head) {
    console.warn(`! GitHub main is at ${remote.slice(0, 7)}, this checkout at ${revision}: the NAS builds GitHub's. Push first, or use --local.`);
  }
}

const conn = await connect();
try {
  if (local) {
    step(`Shipping ${revision} to ${env.SSH_HOST}:${DIR}`);
    await run(
      `mkdir -p ${DIR}/config ${DIR}/cache ${DIR}/update && chmod 775 ${DIR}/update && rm -rf ${DIR}/src.new && mkdir ${DIR}/src.new` +
        ` && tar -x -C ${DIR}/src.new && echo ${revision} > ${DIR}/src.new/REVISION` +
        ` && rm -rf ${DIR}/src && mv ${DIR}/src.new ${DIR}/src && cp ${DIR}/src/docker/compose.yaml ${DIR}/` +
        // The updater (Settings → Updates) runs update.sh from the deploy folder.
        ` && cp ${DIR}/src/docker/update.sh ${DIR}/update.sh.new && mv ${DIR}/update.sh.new ${DIR}/update.sh` +
        // The NAS's update.sh would otherwise think GitHub's commit is still the one running.
        ` && rm -f ${DIR}/DEPLOYED`,
      { stdin: git('archive', '--format=tar', 'HEAD') },
    );
  } else {
    step(`Updating ${env.SSH_HOST}:${DIR} from GitHub`);
    await run(`mkdir -p ${DIR} && cat > ${DIR}/update.sh.new && mv ${DIR}/update.sh.new ${DIR}/update.sh`, {
      stdin: readFileSync(join(root, 'docker/update.sh')),
    });
  }
  const settings = [
    `LIDARR_URL=${LIDARR_URL}`,
    `LIDARR_API_KEY=${env.LIDARR_API_KEY}`,
    `MUSIC_DIR=${MUSIC_DIR}`,
    // Where the updater container mounts this folder (the same path as here: see compose.yaml).
    `PLAYARR_DIR=${DIR}`,
  ];
  // The NAS's own lines (PUBLIC_URL, TRUST_PROXY, SERVER_NAME, COMPOSE_PROFILES, PLAYARR_DOMAIN, …) are kept and these four replaced; an
  // unreadable .env stops the deploy rather than losing them (grep answers 1 for "nothing left", 2 for errors).
  const managed = settings.map((line) => line.split('=')[0]).join('|');
  const envFile = `${DIR}/.env`;
  await run(
    `umask 077 && if [ -e ${envFile} ]; then grep -vE '^(${managed})=' ${envFile} > ${envFile}.new || [ $? -eq 1 ]; else : > ${envFile}.new; fi` +
      // chmod as well as umask: the NAS's inherited ACLs otherwise leave it readable by everyone.
      ` && cat >> ${envFile}.new && chmod 600 ${envFile}.new && mv ${envFile}.new ${envFile}`,
    { stdin: `${settings.join('\n')}\n` },
  );

  if (args.has('--with-data') || args.has('--force-data')) await copyData();

  if (local) {
    step('Building and starting (the first build takes a few minutes)');
    await run(`${COMPOSE} up -d --build --remove-orphans`, { sudo: true });
    await run(`docker image prune -f --filter label=com.docker.compose.project=playarr > /dev/null`, { sudo: true, quiet: true });
  } else {
    await run(`sh ${DIR}/update.sh`, { sudo: true });
  }

  step('Checking');
  const health = await waitForHealth();
  console.log(`  Library manager ${health.manager?.ok ? 'ok' : 'NOT reachable'} · music ${health.media?.ok ? 'ok' : 'NOT readable'} · ${health.library?.tracks ?? 0} tracks`);
  console.log(`  Playarr ${(await run(`cat ${DIR}/src/REVISION`, { quiet: true })).trim()} is up at http://${env.SSH_HOST}:4000`);
} finally {
  conn.end();
}

/** Copy this machine's database (a consistent snapshot, even while the local server runs). */
async function copyData() {
  const local = join(root, 'apps/server', env.DATA_DIR || 'data', 'playarr.db');
  if (!existsSync(local)) return console.log(`  No local database at ${local}; skipping data.`);
  const remote = `${DIR}/config/playarr.db`;
  const exists = (await run(`test -e ${remote} && echo yes || true`, { quiet: true })).trim() === 'yes';
  if (exists && !args.has('--force-data')) return console.log('  The NAS already has its own data; keeping it (use --force-data to replace it).');

  step(exists ? 'Replacing the data on the NAS' : 'Copying favorites, playlists and song analysis');
  const tmp = mkdtempSync(join(tmpdir(), 'playarr-'));
  try {
    const snapshot = join(tmp, 'playarr.db');
    const db = new DatabaseSync(local, { readOnly: true });
    db.exec(`VACUUM INTO '${snapshot.replaceAll("'", "''")}'`);
    db.close();
    if (exists) await run(`${COMPOSE} stop playarr`, { sudo: true });
    await run(`cat > ${remote}.new && rm -f ${remote}-wal ${remote}-shm && mv ${remote}.new ${remote}`, { stdin: readFileSync(snapshot) });
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
}

async function waitForHealth() {
  for (let i = 0; i < 40; i++) {
    const out = await run('wget -q -O - http://127.0.0.1:4000/api/health 2>/dev/null || true', { quiet: true });
    if (out.trim().startsWith('{')) return JSON.parse(out);
    await new Promise((r) => setTimeout(r, 3000));
  }
  fail(`Playarr didn't come up. Logs: ssh to the NAS and run: cd ${DIR} && sudo docker compose logs playarr`);
}

function connect() {
  return new Promise((resolve, reject) => {
    const c = new Client();
    c.on('ready', () => resolve(c)).on('error', reject);
    c.connect({
      host: env.SSH_HOST,
      port: Number(env.SSH_PORT || 22),
      username: env.SSH_USER,
      ...(env.SSH_PRIVATE_KEY_PATH ? { privateKey: readFileSync(env.SSH_PRIVATE_KEY_PATH) } : { password: env.SSH_PASSWORD }),
    });
  });
}

/** Run a command on the NAS; streams its output unless quiet, and resolves to its stdout. */
function run(command, { stdin, sudo = false, quiet = false } = {}) {
  const full = sudo ? `sudo -S -p '' sh -c '${command.replaceAll("'", `'\\''`)}'` : command;
  return new Promise((resolve, reject) => {
    conn.exec(full, (err, stream) => {
      if (err) return reject(err);
      let out = '';
      let errOut = '';
      stream.on('data', (d) => {
        out += d;
        if (!quiet) process.stdout.write(d);
      });
      stream.stderr.on('data', (d) => {
        errOut += d;
        if (!quiet && !/Could not chdir to home directory/.test(d)) process.stderr.write(d);
      });
      stream.on('close', (code) => (code === 0 ? resolve(out) : reject(new Error(`"${command.slice(0, 80)}" failed (${code}) ${quiet ? errOut.trim() : ''}`))));
      if (sudo) stream.write(`${SUDO_PASSWORD}\n`);
      if (stdin !== undefined) stream.write(stdin);
      stream.end();
    });
  });
}

function step(message) {
  console.log(`\n▸ ${message}`);
}

function fail(message) {
  console.error(`✗ ${message}`);
  process.exit(1);
}
