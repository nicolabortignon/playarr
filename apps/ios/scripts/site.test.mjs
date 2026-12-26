// Check the Caddy URLs and assets locally without using App Store credentials.
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync, readdirSync, lstatSync } from 'node:fs';
import { join } from 'node:path';
import { readStore, STORE } from './store.mjs';

const site = join(STORE, 'site');
const read = (name) => readFileSync(join(site, name), 'utf8');
const origin = 'https://tracklist.me';
const routes = ['/privacy', '/support', '/credits'];

test('public URLs agree with the listing, Caddy paths, CSS, images and anchors', () => {
  const { supportUrl, privacyPolicyUrl, notes } = readStore().text;
  assert.equal(privacyPolicyUrl, origin + '/privacy');
  assert.equal(supportUrl, origin + '/support');
  assert.ok(notes.includes(origin + '/credits'));
  const urls = [];
  for (const path of routes) {
    const html = read(path.slice(1) + '.html');
    assert.match(html, /<h1[ >]/);
    assert.doesNotMatch(html, /\{\{|REVIEW_(?:PASSWORD|ADMIN|USERNAME|SERVER)|<script\b|github\.io|GitHub Pages/i);
    assert.ok(html.includes('rel="canonical" href="' + origin + path + '"'));
    for (const [, href] of html.matchAll(/(?:href|src)="([^"]+)"/g)) urls.push(new URL(href, origin + path));
  }
  for (const [, ref] of read('site.css').matchAll(/url\(['"]?([^'")]+)['"]?\)/g)) urls.push(new URL(ref, origin + '/playarr-site/site.css'));
  for (const url of urls) {
    if (url.protocol === 'mailto:') continue;
    assert.equal(url.protocol, 'https:', url.href);
    if (url.origin !== origin || url.pathname === '/') continue;
    const path = url.pathname;
    const page = routes.includes(path);
    assert.ok(page || path.startsWith('/playarr-site/'), url.href);
    const filename = page ? path.slice(1) + '.html' : path.slice('/playarr-site/'.length);
    assert.ok(lstatSync(join(site, filename)).isFile(), url.href);
    if (url.hash) assert.ok(read(filename).includes('id="' + url.hash.slice(1) + '"'), url.href);
  }
  assert.ok(read('support.html').includes('id="account-deletion"'));
  assert.ok(read('credits.html').includes('https://creativecommons.org/licenses/by/4.0/'));
  for (const file of readdirSync(join(site, 'assets'))) {
    assert.ok(lstatSync(join(site, 'assets', file)).isFile());
    assert.match(file, /^[a-z0-9.-]+\.(?:png|webp|woff2|txt)$/i);
  }
});
