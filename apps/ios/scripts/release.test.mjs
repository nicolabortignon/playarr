import assert from 'node:assert/strict';
import { test } from 'node:test';
import { adHocSignings, APP_GROUP, checkReviewer, exportOptions, marketingVersionIn, reviewerProblems, uploadNeeded, whatsNew, withMarketingVersion, withoutAppGroup, withoutCarPlay, withoutSiri } from './release.mjs';

test('whatsNew lists the commit subjects, without merges', () => {
  assert.equal(
    whatsNew(['Show the version on the first screen', "Merge branch 'main' of https://github.com/nicolabortignon/playarr", 'Upload builds to TestFlight']),
    '- Show the version on the first screen\n- Upload builds to TestFlight',
  );
});

test('whatsNew keeps to 25 lines and says how many it left out', () => {
  const notes = whatsNew(Array.from({ length: 30 }, (_, i) => `Change ${i + 1}`));
  assert.equal(notes.split('\n').length, 26);
  assert.ok(notes.endsWith('- Change 25\n…and 5 more'));
});

test('whatsNew stays under App Store Connect’s 4000 characters', () => {
  assert.ok(whatsNew(Array.from({ length: 25 }, () => 'x'.repeat(300))).length <= 4000);
});

test('whatsNew leaves out the pictographs App Store Connect refuses, keeping other symbols', () => {
  assert.equal(whatsNew(['Rows end with time · ♥ · ⋯ 🎧, and Settings → Sources says “Sync now”']), '- Rows end with time · heart · ⋯, and Settings → Sources says “Sync now”');
});

test('whatsNew says so when only merges came in', () => {
  assert.equal(whatsNew(["Merge branch 'main'"]), 'No changes since the last build.');
});

test('exportOptions signs for the App Store and writes an .ipa, keeping our build number', () => {
  const plist = exportOptions('TEAM123');
  for (const [key, value] of [['method', 'app-store-connect'], ['destination', 'export'], ['signingStyle', 'automatic'], ['teamID', 'TEAM123']]) {
    assert.ok(plist.includes(`<key>${key}</key><string>${value}</string>`), `${key} = ${value}`);
  }
  assert.ok(plist.includes('<key>manageAppVersionAndBuildNumber</key><false/>'));
});

test('withoutAppGroup names the signed bundles that lack the App Group', () => {
  const group = `<dict><key>com.apple.security.application-groups</key><array><string>${APP_GROUP}</string></array></dict>`;
  const other = '<dict><key>com.apple.security.application-groups</key><array><string>group.example.other</string></array></dict>';
  assert.deepEqual(withoutAppGroup({ 'Playarr.app': group, 'PlayarrWidgets.appex': group }), []);
  assert.deepEqual(withoutAppGroup({ 'Playarr.app': group, 'PlayarrWidgets.appex': '<dict/>' }), ['PlayarrWidgets.appex']);
  assert.deepEqual(withoutAppGroup({ 'Playarr.app': other, 'PlayarrWidgets.appex': group }), ['Playarr.app']);
});

test('withoutSiri tells an app signed without the Siri capability (plan 12)', () => {
  assert.equal(withoutSiri('<dict><key>com.apple.developer.siri</key><true/></dict>'), false);
  assert.equal(withoutSiri('<dict><key>com.apple.developer.siri</key>\n\t<true/></dict>'), false);
  assert.equal(withoutSiri('<dict><key>com.apple.developer.siri</key><false/></dict>'), true);
  assert.equal(withoutSiri('<dict/>'), true);
});

test('adHocSignings signs the widgets before the app that holds them, each with its own entitlements', () => {
  assert.deepEqual(adHocSignings('/a/Playarr.app'), [
    ['/a/Playarr.app/PlugIns/PlayarrWidgets.appex', 'PlayarrWidgets/PlayarrWidgets.entitlements'],
    ['/a/Playarr.app', 'Config/Playarr.entitlements'],
  ]);
});

test('withoutCarPlay tells an app signed without CarPlay audio (plan 12, phase 3)', () => {
  assert.equal(withoutCarPlay('<dict><key>com.apple.developer.carplay-audio</key>\n\t<true/></dict>'), false);
  assert.equal(withoutCarPlay('<dict><key>com.apple.developer.carplay-audio</key><false/></dict>'), true);
  assert.equal(withoutCarPlay('<dict><key>com.apple.developer.siri</key><true/></dict>'), true);
});

test('uploadNeeded uploads a newer build only: one already there, or older than the last, is nothing to do', () => {
  assert.equal(uploadNeeded(519, 518), true);
  assert.equal(uploadNeeded(518, 518), false);
  // A run queued behind a newer build (uploaded from this Mac, or by a later run) skips rather than fails.
  assert.equal(uploadNeeded(515, 518), false);
});

test('marketingVersionIn and withMarketingVersion read and set MARKETING_VERSION only', () => {
  const xcconfig = '// Settings\nMARKETING_VERSION = 1.0.0\nCURRENT_PROJECT_VERSION = 1\n';
  assert.equal(marketingVersionIn(xcconfig), '1.0.0');
  assert.equal(withMarketingVersion(xcconfig, '1.1.0'), '// Settings\nMARKETING_VERSION = 1.1.0\nCURRENT_PROJECT_VERSION = 1\n');
  assert.throws(() => marketingVersionIn('CURRENT_PROJECT_VERSION = 1\n'), /no MARKETING_VERSION/);
});

const server = { id: 'dedicated', setup: false };
const account = { role: 'member', canRequest: true, requestAccess: 'wishlist', sources: [2] };
const folder = { id: 2, kind: 'folder', name: 'Creative Commons', enabled: true, writable: false };
const health = { wishlistOnly: true, requests: true };
const albums = ['Cylinders', 'Shot Down', 'Neon Nights'].map((title, i) => ({ id: i + 1, title, trackCount: 2 }));
const env = {
  REVIEW_SERVER_URL: 'https://demo.example.com/', REVIEW_SERVER_ID: server.id,
  REVIEW_USERNAME: 'listener', REVIEW_PASSWORD: 'listener-password', REVIEW_ADMIN_USERNAME: 'operator', REVIEW_ADMIN_PASSWORD: 'operator-password',
};

test('both review roles need a private wishlist and a dedicated licensed library', () => {
  assert.deepEqual(reviewerProblems(account, 'member', [folder], health, albums), []);
  assert.deepEqual(reviewerProblems({ ...account, role: 'admin', sources: null }, 'admin', [folder], health, albums), []);
  for (const sources of [[], [folder, { ...folder, id: 3 }], [{ ...folder, kind: 'manager' }], [{ ...folder, id: 3 }]]) {
    assert.ok(reviewerProblems(account, 'member', sources, health, albums).length);
  }
  for (const access of ['off', 'ask', 'on']) {
    assert.ok(reviewerProblems({ ...account, requestAccess: access }, 'member', [folder], health, albums).length);
  }
  assert.ok(reviewerProblems({ ...account, sources: null }, 'member', [folder], health, []).length);
  assert.ok(reviewerProblems({ ...account, role: 'admin' }, 'admin', [{ ...folder, writable: true }], health, albums).length);
});

test('a wrong server id or invalid URL never receives review credentials', async () => {
  const getServer = async (url, options) => {
    assert.equal(options.method, 'GET');
    assert.equal(options.redirect, 'error');
    assert.equal(options.body, undefined);
    return Response.json({ ...server, id: 'other' });
  };
  await assert.rejects(checkReviewer(env, getServer), /ID does not match/);
  await assert.rejects(checkReviewer({ ...env, REVIEW_SERVER_URL: 'http://example.com' }, getServer), /HTTPS/);
  await assert.rejects(checkReviewer({ ...env, REVIEW_SERVER_URL: 'https://user:password@example.com' }, getServer), /HTTPS/);
});

test('review checks use only read endpoints between sign-in and sign-out, including on failure', async () => {
  for (const fail of ['none', 'wishlist', 'audio', 'lyrics']) {
    const signedOut = [];
    const send = async (url, options) => {
      const { pathname } = new URL(url);
      assert.equal(options.headers['X-Playarr-API'], '2');
      const admin = options.headers.Authorization === 'Bearer admin';
      if (pathname === '/api/auth/sign-in') {
        const role = JSON.parse(options.body).username === env.REVIEW_USERNAME ? 'member' : 'admin';
        return Response.json({ token: role, account: { ...account, role } });
      }
      if (pathname === '/api/auth/sign-out') {
        signedOut.push(options.headers.Authorization);
        return new Response(null, { status: 204 });
      }
      assert.equal(options.method, 'GET');
      if (pathname === '/api/server') return Response.json(server);
      if (pathname === '/api/settings/sources') return Response.json({ sources: [folder] });
      if (pathname === '/api/albums') return Response.json(albums);
      if (pathname === '/api/health') return Response.json(health);
      if (pathname === '/api/wishlist') return Response.json([], { status: admin && fail === 'wishlist' ? 403 : 200 });
      if (pathname === '/api/albums/2') return Response.json({ tracks: [{ id: 6, fileId: 9, title: 'Shot Down' }] });
      if (pathname === '/stream/9') {
        assert.equal(options.headers.Range, 'bytes=0-4095');
        return new Response(new Uint8Array(4096), { status: admin && fail === 'audio' ? 200 : 206,
          headers: { 'content-type': 'audio/mpeg', 'content-range': 'bytes 0-4095/9000' } });
      }
      if (pathname === '/api/tracks/6/lyrics') return Response.json({ lyrics: admin && fail === 'lyrics' ? null : { source: 'file', synced: [{}] } });
      throw new Error(pathname);
    };
    if (fail !== 'none') await assert.rejects(checkReviewer(env, send), /403|byte ranges|timed lyrics/);
    else await checkReviewer(env, send);
    assert.deepEqual(signedOut, ['Bearer member', 'Bearer admin']);
  }
});
