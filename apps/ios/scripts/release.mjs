// Release flows for the iOS app, on top of xcodebuild, altool and asc.mjs.
//
//   node scripts/release.mjs beta     archive (unsigned), sign for the App Store at export, upload with altool,
//                                     wait for processing, set "What to Test" from the commits since the last
//                                     build, make sure the "Household" group gets it
//   node scripts/release.mjs device   build and install on a paired iPhone (DEVICE="name or UDID" picks one);
//                                     optional, TestFlight needs no registered device
//   node scripts/release.mjs release [X.Y.Z] [--dry-run]
//                                     the App Store: check the listing in store/ and the demo account, set
//                                     MARKETING_VERSION to X.Y.Z and commit it (when given and new), upload the
//                                     build like beta, bring App Store Connect in line with store/ (text, age
//                                     rating, price, availability, review details, screenshots, build), submit
//                                     for review; released automatically once approved. --dry-run changes nothing
//                                     and prints what it would change. Safe to run again.
//   node scripts/release.mjs check-review   verify the demo logins without contacting Apple
//   node scripts/release.mjs check-store
//                                     only check store/ against Apple's limits, offline
//
// Run through the Makefile (`pnpm ios:beta`, `pnpm ios:device`, `pnpm ios:release`), which loads the repo's
// .env. The build number is `git rev-list --count HEAD` (or BUILD_NUMBER); the marketing version is
// MARKETING_VERSION in Config/Base.xcconfig, changed only by `release`.
import { execFileSync } from 'node:child_process';
import { existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { submitForReview, syncListing, withDryRun } from './appstore.mjs';
import { asc, ascOrNull, authFlags, config, fail, findApp, findGroup, GROUP } from './asc.mjs';
import { compareVersions, fillNotes, readScreenshots, readStore, reviewDetailAttributes, validateScreenshots, validateStore, VERSION_PATTERN } from './store.mjs';

const IOS = fileURLToPath(new URL('..', import.meta.url));
const ARCHIVE = join(IOS, 'build/Playarr.xcarchive');
const XCCONFIG = join(IOS, 'Config/Base.xcconfig');
const sh = (cmd, args) => execFileSync(cmd, args, { cwd: IOS, encoding: 'utf8' }).trim();
const xcodebuild = (args) =>
  execFileSync('xcodebuild', ['-project', 'Playarr.xcodeproj', '-IDEPackageSupportDisableManifestSandbox=YES', ...args], { cwd: IOS, stdio: 'inherit' });
/** For builds: the compiler can't sandbox the macro plugins it runs (@Observable) inside Claude's sandbox. */
const NO_MACRO_SANDBOX = 'OTHER_SWIFT_FLAGS=$(inherited) -Xfrontend -disable-sandbox';
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * App Store Connect refuses pictographs in What to Test (it answered 409 for a "♥" in a commit subject): ♥ is named,
 * any other emoji dropped.
 */
const plain = (text) =>
  text
    .replaceAll('♥', 'heart')
    .replace(/ ?[\p{Extended_Pictographic}\u{FE0F}]+/gu, '')
    .trim();

/** "What to Test": one line per commit subject (merges left out), at most 25 lines and 4000 characters. */
export function whatsNew(subjects) {
  const lines = subjects.filter((s) => !/^Merge (branch|pull request|remote-tracking branch) /.test(s)).map((s) => `- ${plain(s)}`);
  if (!lines.length) return 'No changes since the last build.';
  const shown = [];
  for (const line of lines) {
    if (shown.length === 25 || [...shown, line].join('\n').length > 3950) break;
    shown.push(line);
  }
  const more = lines.length - shown.length;
  return more ? `${shown.join('\n')}\n…and ${more} more` : shown.join('\n');
}

/**
 * Whether this build goes up: only when it's newer than the last on App Store Connect. One already there, or older
 * (a CI run queued behind a build uploaded from a Mac, or by a later run), is nothing to do rather than a failure.
 */
export const uploadNeeded = (build, lastBuild) => build > lastBuild;

// TestFlight works with no registered device: a dev-signed archive would need one, so the archive is unsigned,
// the export signs it with Apple's cloud-managed distribution certificate through the key, and altool uploads
// the .ipa. (`destination upload` would need Xcode's ITunesSoftwareService, which Claude's sandbox can't reach.)
async function beta() {
  const cfg = config();
  const app = (await findApp(cfg.bundleId)) ?? fail(`No app record for ${cfg.bundleId} in App Store Connect: create it first (see docs/ios/release.md).`);
  const { build, version, lastBuild, fresh } = await uploadBuild(cfg, app);
  if (!fresh) return;

  step('Waiting for App Store Connect to process the build (usually 5 to 15 minutes)');
  const uploaded = await processed(app.id, build);

  const notes = lastBuild
    ? whatsNew(sh('git', ['log', '--format=%s', `--max-count=${build - lastBuild}`]).split('\n'))
    : 'The first Playarr build on TestFlight.';
  const { data: localizations } = await asc('GET', `/v1/builds/${uploaded.id}/betaBuildLocalizations`);
  const existing = localizations.find((l) => l.attributes.locale === 'en-US');
  if (existing) {
    await asc('PATCH', `/v1/betaBuildLocalizations/${existing.id}`, { data: { type: 'betaBuildLocalizations', id: existing.id, attributes: { whatsNew: notes } } });
  } else {
    await asc('POST', '/v1/betaBuildLocalizations', {
      data: { type: 'betaBuildLocalizations', attributes: { locale: 'en-US', whatsNew: notes }, relationships: { build: { data: { type: 'builds', id: uploaded.id } } } },
    });
  }
  console.log(`  What to Test:\n${notes.replace(/^/gm, '    ')}`);

  const group = await findGroup(app.id);
  if (!group) fail(`Build ${build} is processed, but there's no TestFlight group "${GROUP}": run corepack pnpm ios:setup, then add the build to it in App Store Connect.`);
  if (!group.attributes.hasAccessToAllBuilds) {
    await asc('POST', `/v1/betaGroups/${group.id}/relationships/builds`, { data: [{ type: 'builds', id: uploaded.id }] });
  }
  console.log(`\n✓ Playarr ${version} (${build}) is on TestFlight for "${GROUP}".`);
}

/**
 * Archive (unsigned), sign at export and upload the build for HEAD, unless App Store Connect already has it.
 * Answers its number, the marketing version, the last build before it, and whether it was uploaded now.
 */
async function uploadBuild(cfg, app) {
  // BUILD_NUMBER overrides the commit count: for when a build from work not on main yet (another Mac's) took a higher
  // number, so this one would otherwise be skipped as older.
  const build = Number(process.env.BUILD_NUMBER || sh('git', ['rev-list', '--count', 'HEAD']));
  const version = marketingVersionIn(readFileSync(XCCONFIG, 'utf8'));
  const { data: [last] } = await asc('GET', `/v1/builds?filter[app]=${app.id}&sort=-uploadedDate&limit=1&fields[builds]=version`);
  const lastBuild = Number(last?.attributes.version ?? 0);
  if (!uploadNeeded(build, lastBuild)) {
    console.log(
      build === lastBuild
        ? `✓ Build ${build} is already on App Store Connect: nothing to upload.`
        : `✓ Build ${lastBuild}, newer than this one (${build}), is already on App Store Connect: nothing to upload.`,
    );
    return { build, version, lastBuild, fresh: false };
  }
  if (sh('git', ['status', '--porcelain'])) console.warn('! Uncommitted changes go into this build, but not into its number.');

  step(`Archiving Playarr ${version} (${build}), unsigned`);
  rmSync(ARCHIVE, { recursive: true, force: true });
  xcodebuild([
    'archive', '-scheme', 'Playarr', '-configuration', 'Release', '-destination', 'generic/platform=iOS',
    '-archivePath', ARCHIVE, '-derivedDataPath', 'build/DerivedData', '-quiet',
    'CODE_SIGNING_ALLOWED=NO', 'CODE_SIGNING_REQUIRED=NO', 'CODE_SIGN_IDENTITY=', `CURRENT_PROJECT_VERSION=${build}`, NO_MACRO_SANDBOX,
  ]);
  // The export signs with the entitlements it finds in the bundles, which an unsigned archive has none of: signed ad hoc
  // with their entitlements files first, the app keeps its App Group, Siri and CarPlay, and the widgets their App Group.
  for (const [bundle, entitlements] of adHocSignings(join(ARCHIVE, 'Products/Applications/Playarr.app'))) {
    execFileSync('codesign', ['--force', '--sign', '-', '--entitlements', join(IOS, entitlements), bundle]);
  }

  const tmp = mkdtempSync(join(tmpdir(), 'playarr-export-'));
  try {
    step('Signing for the App Store (cloud-managed distribution certificate)');
    const options = join(tmp, 'ExportOptions.plist');
    writeFileSync(options, exportOptions(cfg.teamId));
    xcodebuild(['-exportArchive', '-archivePath', ARCHIVE, '-exportPath', join(tmp, 'export'), '-exportOptionsPlist', options, ...authFlags(cfg)]);
    const ipa = join(tmp, 'export', 'Playarr.ipa');
    if (!existsSync(ipa)) fail(`The export finished without ${ipa}.`);

    // The archive is unsigned, so the entitlements come from the export's signing: a build whose app or widgets lost
    // the App Group would install fine and show empty widgets, one without Siri would never hear "Play … on Playarr", and
    // one without CarPlay audio would never show in the car.
    step("Checking the app's entitlements (App Group, Siri, CarPlay)");
    const unpacked = join(tmp, 'unpacked');
    execFileSync('ditto', ['-x', '-k', ipa, unpacked]);
    const bundle = join(unpacked, 'Payload', 'Playarr.app');
    const signed = { 'Playarr.app': bundle, 'PlayarrWidgets.appex': join(bundle, 'PlugIns', 'PlayarrWidgets.appex') };
    const entitlements = Object.fromEntries(Object.entries(signed).map(([name, path]) => [name, sh('codesign', ['-d', '--entitlements', '-', '--xml', path])]));
    const missing = withoutAppGroup(entitlements);
    if (missing.length) fail(`${missing.join(' and ')} signed without the App Group ${APP_GROUP}: register it for both bundle ids in the developer portal (Identifiers → App Groups), then try again.`);
    if (withoutSiri(entitlements['Playarr.app'])) fail('Playarr.app signed without Siri: turn on SiriKit for the app\'s bundle id in the developer portal (Identifiers → Capabilities), then try again.');
    if (withoutCarPlay(entitlements['Playarr.app'])) fail('Playarr.app signed without CarPlay audio: tick CarPlay Audio App for the app\'s bundle id in the developer portal (Identifiers → me.tracklistme.playarr → Additional Capabilities), then try again.');

    step('Uploading to App Store Connect');
    // altool reads the key from ~/.appstoreconnect/private_keys/AuthKey_<id>.p8, where config() found it.
    // It prints a harmless "CDUploaderStateInfoResumeFilePath" ERROR line before it starts.
    execFileSync('xcrun', ['altool', '--upload-app', '-f', ipa, '-t', 'ios', '--apiKey', cfg.keyId, '--apiIssuer', cfg.issuerId], { stdio: 'inherit' });
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }

  return { build, version, lastBuild, fresh: true };
}

/** Polls until the uploaded build is processed; it takes a few minutes to show up at all. */
async function processed(appId, build) {
  let state;
  for (const deadline = Date.now() + 45 * 60_000; Date.now() < deadline; await sleep(30_000)) {
    const { data: [found] } = await asc('GET', `/v1/builds?filter[app]=${appId}&filter[version]=${build}&fields[builds]=version,processingState`);
    const now = found?.attributes.processingState ?? 'not visible yet';
    if (now !== state) console.log(`  ${new Date().toLocaleTimeString()} ${now}`);
    state = now;
    if (now === 'VALID') return found;
    if (now === 'FAILED' || now === 'INVALID') fail(`App Store Connect couldn't process build ${build} (${now}); Apple emails the reason to the account holder.`);
  }
  fail(`Build ${build} still isn't processed after 45 minutes (last state: ${state}): see App Store Connect → TestFlight.`);
}

/** The archive's bundles to sign ad hoc with their entitlements files (relative to apps/ios), the widgets before the app holding them. */
export function adHocSignings(app) {
  return [
    [join(app, 'PlugIns/PlayarrWidgets.appex'), 'PlayarrWidgets/PlayarrWidgets.entitlements'],
    [app, 'Config/Playarr.entitlements'],
  ];
}

/** The App Group the app and its widgets share (plan 11; Config/Playarr.entitlements, PlayarrWidgets/PlayarrWidgets.entitlements). */
export const APP_GROUP = 'group.me.tracklistme.playarr';

/** Of the signed bundles, by name, the ones whose entitlements (as `codesign --xml` prints them) lack the App Group. */
export function withoutAppGroup(entitlements) {
  return Object.entries(entitlements)
    .filter(([, xml]) => !xml.includes(`<string>${APP_GROUP}</string>`))
    .map(([name]) => name);
}

/** Whether the app's entitlements (as `codesign --xml` prints them) lack Siri (plan 12; Config/Playarr.entitlements). */
export function withoutSiri(xml) {
  return !/<key>com\.apple\.developer\.siri<\/key>\s*<true\/>/.test(xml);
}

/** Whether the app's entitlements lack CarPlay audio, which Apple granted on 2026-12-08 (plan 12, phase 3). */
export function withoutCarPlay(xml) {
  return !/<key>com\.apple\.developer\.carplay-audio<\/key>\s*<true\/>/.test(xml);
}

/** Export options for an App Store build: cloud-managed signing, written to an .ipa for altool to upload. */
export function exportOptions(teamId) {
  const entries = { method: 'app-store-connect', destination: 'export', signingStyle: 'automatic', teamID: teamId };
  const xml = Object.entries(entries).map(([key, value]) => `  <key>${key}</key><string>${value}</string>`);
  return [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<plist version="1.0"><dict>',
    ...xml,
    // Keep the build number we set (the commit count) instead of letting Xcode raise it.
    '  <key>manageAppVersionAndBuildNumber</key><false/>',
    '</dict></plist>',
    '',
  ].join('\n');
}

async function device() {
  const cfg = config();
  const tmp = mkdtempSync(join(tmpdir(), 'playarr-devices-'));
  let devices;
  try {
    execFileSync('xcrun', ['devicectl', 'list', 'devices', '--json-output', join(tmp, 'devices.json')], { stdio: 'ignore' });
    devices = JSON.parse(readFileSync(join(tmp, 'devices.json'), 'utf8')).result.devices;
  } finally {
    rmSync(tmp, { recursive: true, force: true });
  }
  // devicectl also lists simulators ("simulated"); only paired physical iPhones and iPads will do.
  const phones = devices.filter(
    (d) => d.hardwareProperties?.platform === 'iOS' && d.hardwareProperties?.reality === 'physical' && d.connectionProperties?.pairingState === 'paired',
  );
  const wanted = process.env.DEVICE;
  const phone = wanted
    ? phones.find((d) => [d.deviceProperties?.name, d.hardwareProperties?.udid].includes(wanted))
    : phones.find((d) => d.connectionProperties?.tunnelState !== 'unavailable');
  if (!phone) fail(`No paired iPhone${wanted ? ` called ${wanted}` : ''} is reachable. Connect it by cable once, tap Trust, and turn on Developer Mode.`);
  const udid = phone.hardwareProperties.udid;
  const build = sh('git', ['rev-list', '--count', 'HEAD']);

  step(`Building for ${phone.deviceProperties.name}`);
  xcodebuild([
    'build', '-scheme', 'Playarr', '-configuration', 'Debug', '-destination', `id=${udid}`, '-derivedDataPath', 'build/DerivedData', '-quiet',
    `CURRENT_PROJECT_VERSION=${build}`, NO_MACRO_SANDBOX, ...authFlags(cfg), '-allowProvisioningDeviceRegistration',
  ]);

  step('Installing');
  const appPath = join(IOS, 'build/DerivedData/Build/Products/Debug-iphoneos/Playarr.app');
  execFileSync('xcrun', ['devicectl', 'device', 'install', 'app', '--device', udid, appPath], { stdio: 'inherit' });
  try {
    execFileSync('xcrun', ['devicectl', 'device', 'process', 'launch', '--device', udid, cfg.bundleId], { stdio: 'inherit' });
  } catch {
    console.log('  Installed. Unlock the phone and open Playarr.');
  }
}

/** MARKETING_VERSION from Base.xcconfig's text. */
export function marketingVersionIn(xcconfig) {
  const found = xcconfig.match(/^MARKETING_VERSION = (.+)$/m);
  if (!found) throw new Error('Config/Base.xcconfig has no MARKETING_VERSION line');
  return found[1].trim();
}

/** Base.xcconfig's text with MARKETING_VERSION set to `version`. */
export function withMarketingVersion(xcconfig, version) {
  marketingVersionIn(xcconfig);
  return xcconfig.replace(/^MARKETING_VERSION = .+$/m, `MARKETING_VERSION = ${version}`);
}

/** Check the same save-only policy and licensed folder for both roles. The admin sees every configured source. */
export function reviewerProblems(account, role, sources, health, albums) {
  const problems = [];
  if (account.role !== role) problems.push(`expected a ${role} login`);
  if (account.requestAccess !== 'wishlist' || !account.canRequest || !health.wishlistOnly || !health.requests) {
    problems.push('choose Save only in Settings → Accounts → Wishlist');
  }
  const [source] = sources;
  if (sources.length !== 1 || source.kind !== 'folder' || !source.enabled || source.name !== 'Creative Commons' || source.error) {
    problems.push('the isolated server must have just the working Creative Commons folder');
  } else if (role === 'member' && (account.sources?.length !== 1 || account.sources[0] !== source.id)) {
    problems.push('give the member only the Creative Commons folder');
  }
  if (role === 'admin' && (source?.writable !== false || (source?.settings?.access ?? 'local') !== 'local')) {
    problems.push('mount the Creative Commons folder read-only on the server');
  }
  if (health.manager) problems.push('disconnect automated acquisition from the review server');
  for (const title of ['Cylinders', 'Shot Down', 'Neon Nights']) {
    if (!albums.some((album) => album.title === title && album.trackCount > 0)) problems.push(`missing playable album ${title}`);
  }
  return problems;
}

/** Use only credentials created on the isolated server. Refuse redirects and check its id before either login. */
export async function checkReviewer(env, send = fetch) {
  const required = ['REVIEW_SERVER_URL', 'REVIEW_SERVER_ID', 'REVIEW_USERNAME', 'REVIEW_PASSWORD', 'REVIEW_ADMIN_USERNAME', 'REVIEW_ADMIN_PASSWORD'];
  const missing = required.filter((name) => !env[name]);
  if (missing.length) throw new Error(`Set ${missing.join(', ')} for the isolated review server`);
  if (env.REVIEW_USERNAME.toLowerCase() === env.REVIEW_ADMIN_USERNAME.toLowerCase() || env.REVIEW_PASSWORD === env.REVIEW_ADMIN_PASSWORD) {
    throw new Error('Use two separate review accounts with different passwords');
  }
  const base = URL.parse(env.REVIEW_SERVER_URL);
  if (!base || base.protocol !== 'https:' || base.username || base.password || base.search || base.hash || base.pathname !== '/') {
    throw new Error('REVIEW_SERVER_URL must be the HTTPS origin of the isolated review server');
  }
  const call = async (method, path, { token, body } = {}) => {
    const res = await send(base.origin + path, {
      method, redirect: 'error',
      headers: { 'X-Playarr': '1', 'X-Playarr-API': '2', ...(body && { 'Content-Type': 'application/json' }), ...(token && { Authorization: `Bearer ${token}` }) },
      body: body && JSON.stringify(body),
      signal: AbortSignal.timeout(20_000),
    });
    if (!res.ok) throw new Error(`App Review check failed at ${method} ${path} (HTTP ${res.status})`);
    return res.status === 204 ? null : res.json();
  };
  const server = await call('GET', '/api/server');
  if (server.id !== env.REVIEW_SERVER_ID || server.setup !== false) {
    throw new Error('The review server ID does not match or setup is incomplete. No credentials sent.');
  }
  for (const [role, username, password] of [
    ['member', env.REVIEW_USERNAME, env.REVIEW_PASSWORD],
    ['admin', env.REVIEW_ADMIN_USERNAME, env.REVIEW_ADMIN_PASSWORD],
  ]) {
    const { token, account } = await call('POST', '/api/auth/sign-in', {
      body: { username, password, device: 'App Store release check', platform: 'script' },
    });
    try {
      const { sources } = await call('GET', '/api/settings/sources', { token });
      const health = await call('GET', '/api/health', { token });
      const albums = await call('GET', '/api/albums', { token });
      const problems = reviewerProblems(account, role, sources, health, albums);
      if (problems.length) throw new Error(`Review ${role} account needs attention. ${problems.join('. ')}`);
      await call('GET', '/api/wishlist', { token });
      // Test the same first song as the review notes. A catalog can be present when its disk is missing.
      const album = albums.find((a) => a.title === 'Shot Down');
      const { tracks } = await call('GET', `/api/albums/${album.id}`, { token });
      const song = tracks.find((t) => t.title === 'Shot Down');
      if (!song?.fileId || !song?.id) throw new Error('The featured review song is missing');
      const audio = await send(`${base.origin}/stream/${song.fileId}`, {
        method: 'GET', redirect: 'error', signal: AbortSignal.timeout(20_000),
        headers: { 'X-Playarr-API': '2', Authorization: `Bearer ${token}`, Range: 'bytes=0-4095' },
      });
      if (audio.status !== 206 || !audio.headers.get('content-type')?.startsWith('audio/') ||
          !/^bytes 0-4095\//.test(audio.headers.get('content-range') ?? '')) {
        await audio.body?.cancel();
        throw new Error('The featured audio must support byte ranges through the review server');
      }
      if ((await audio.arrayBuffer()).byteLength !== 4096) throw new Error('The featured song returned an incomplete range');
      const { lyrics } = await call('GET', `/api/tracks/${song.id}/lyrics`, { token });
      if (lyrics?.source !== 'file' || !lyrics.synced?.length) throw new Error('Missing licensed timed lyrics for the featured song');
    } finally {
      await call('POST', '/api/auth/sign-out', { token });
    }
  }
}
/** The version to release: `wanted` (set in Base.xcconfig and committed when it's new), or the one there. */
function marketingVersion(wanted, dryRun) {
  const current = marketingVersionIn(readFileSync(XCCONFIG, 'utf8'));
  if (!wanted || wanted === current) return current;
  if (!VERSION_PATTERN.test(wanted)) fail(`Give the version as X.Y.Z (now ${current}).`);
  if (compareVersions(wanted, current) < 0) fail(`${wanted} is older than ${current}, the version in Config/Base.xcconfig.`);
  if (process.env.CI) {
    fail(`CI releases the version in Config/Base.xcconfig (${current}). Run corepack pnpm ios:release VERSION=${wanted} on the Mac (it commits the change), push, then run the workflow.`);
  }
  if (dryRun) {
    console.log(`  would set MARKETING_VERSION = ${wanted} in Config/Base.xcconfig and commit it`);
    return wanted;
  }
  writeFileSync(XCCONFIG, withMarketingVersion(readFileSync(XCCONFIG, 'utf8'), wanted));
  sh('git', ['add', 'Config/Base.xcconfig']);
  sh('git', ['commit', '--quiet', '-m', `iOS app ${wanted} for the App Store`]);
  console.log(`  ✓ MARKETING_VERSION = ${wanted}, committed (push it when the release is done)`);
  return wanted;
}

/** The listing in store/, checked offline. Exits naming every problem. */
function checkedListing() {
  const store = readStore();
  const screenshots = readScreenshots();
  const problems = [...validateStore(store), ...validateScreenshots(screenshots)];
  if (problems.length) fail(`The listing in apps/ios/store isn't ready:\n${problems.map((p) => `  - ${p}`).join('\n')}`);
  return { store, screenshots };
}

function checkStore() {
  const { screenshots } = checkedListing();
  const counts = screenshots.map((s) => `${s.files.length} ${s.folder}`).join(', ');
  console.log(`✓ The listing in apps/ios/store is within Apple's limits (screenshots: ${counts}).`);
}

/** App Store Connect over HTTP, as appstore.mjs wants it. */
const live = {
  get: (path) => asc('GET', path),
  getOrNull: (path) => ascOrNull(path),
  post: (path, body) => asc('POST', path, body),
  patch: (path, body) => asc('PATCH', path, body),
  del: (path) => asc('DELETE', path),
  put: async ({ method, url, headers, body }) => {
    const res = await fetch(url, { method, headers, body });
    if (!res.ok) throw new Error(`Uploading a screenshot part answered ${res.status}.`);
  },
  sleep,
};

async function release(args) {
  const dryRun = args.includes('--dry-run');
  const wanted = args.find((a) => !a.startsWith('--'));
  const cfg = config();
  const env = process.env;

  step('Checking the listing in apps/ios/store');
  const { store, screenshots } = checkedListing();
  reviewDetailAttributes(env, fillNotes(store.text.notes, env));
  console.log("  ✓ Text, settings and screenshots are within Apple's limits");

  step('Checking both isolated App Review logins and wishlists');
  await checkReviewer(env);

  if (sh('git', ['status', '--porcelain']) && !dryRun) fail('Commit or stash your changes first: an App Store build is made from a commit.');
  const version = marketingVersion(wanted, dryRun);
  const app = (await findApp(cfg.bundleId)) ?? fail(`No app record for ${cfg.bundleId} in App Store Connect.`);

  let build;
  if (dryRun) {
    const number = Number(sh('git', ['rev-list', '--count', 'HEAD']));
    const { data: [found] } = await asc('GET', `/v1/builds?filter[app]=${app.id}&filter[version]=${number}&fields[builds]=version,processingState`);
    build = { id: found?.attributes.processingState === 'VALID' ? found.id : null, number };
    console.log(`\n▸ Build ${number}: ${build.id ? 'on App Store Connect' : 'would be archived and uploaded'}`);
  } else {
    const up = await uploadBuild(cfg, app);
    // Beta skips an older build; the App Store needs this commit's.
    if (up.build < up.lastBuild) fail(`Build ${up.build} is older than ${up.lastBuild}, the last one on App Store Connect. Pull, then try again.`);
    if (up.fresh) step('Waiting for App Store Connect to process the build (usually 5 to 15 minutes)');
    build = { id: (await processed(app.id, up.build)).id, number: up.build };
  }

  step(`${dryRun ? 'Comparing' : 'Updating'} the App Store listing of Playarr ${version}${dryRun ? ' (dry run: nothing is changed)' : ''}`);
  const api = dryRun ? withDryRun(live, console.log) : live;
  const result = await syncListing({ api, appId: app.id, versionString: version, build, store, screenshots, env });
  if (result.locked) {
    console.log(`\n✓ Playarr ${version} is ${result.state.toLowerCase().replaceAll('_', ' ')} in App Store Connect: nothing to change.`);
    return;
  }

  step('Submitting for review');
  // App Privacy ("Data Not Collected") is set on App Store Connect's website: the API has no endpoint for it.
  const outcome = await submitForReview({ api, appId: app.id, versionId: result.versionId });
  if (dryRun) console.log(`\n✓ Dry run done: Playarr ${version} (${build.number}) would be submitted for review.`);
  else if (outcome.submitted) console.log(`\n✓ Playarr ${version} (${build.number}) is submitted for review. It goes on the App Store by itself once approved.`);
  else console.log(`\n✓ Playarr ${version} is already ${outcome.state.toLowerCase().replaceAll('_', ' ')}.`);
}

function step(message) {
  console.log(`\n▸ ${message}`);
}

if (import.meta.main) {
  const [name, ...args] = process.argv.slice(2);
  const commands = {
    beta, device, release: () => release(args), 'check-store': async () => checkStore(),
    'check-review': async () => {
      await checkReviewer(process.env);
      console.log('Both review accounts passed the access, audio and lyric checks and signed out.');
    },
  };
  const command = commands[name] ?? (() => fail('Usage: node scripts/release.mjs beta | device | release [X.Y.Z] [--dry-run] | check-store | check-review'));
  await command().catch((err) => fail(err.message));
}
