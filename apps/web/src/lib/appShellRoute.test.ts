import { describe, expect, it } from 'vitest';
import type { RouteMatchCallbackOptions } from 'workbox-core';
import { appShellRoute } from './appShellRoute';

const route = appShellRoute(async () => new Response('app'));
function opensApp(path: string) {
  const url = new URL(path, location.origin);
  // Only browsers can create a navigation request.
  const request = Object.defineProperty(new Request(url), 'mode', { value: 'navigate' });
  const event = new Event('fetch') as RouteMatchCallbackOptions['event'];
  return route.match({ request, url, event, sameOrigin: true });
}

describe('service worker navigation', () => {
  it.each(['/privacy', '/support', '/credits'])('leaves %s to the public site', (page) => {
    for (const suffix of ['', '/', '?from=store', '/?from=store', '.html#contact']) {
      expect(opensApp(page + suffix)).toBe(false);
    }
  });

  it('leaves site files, API and media requests outside the app shell', () => {
    for (const path of ['/playarr-site/', '/playarr-site/site.css', '/playarr-site/assets/playarr.png', '/api/server', '/stream/1', '/art/copy/1', '/transitions/1']) {
      expect(opensApp(path)).toBe(false);
    }
  });

  it('still opens the cached app for app links and similar-looking paths', () => {
    for (const path of ['/', '/albums/1', '/sign-in', '/search?q=/privacy', '/supporters', '/credits-mix', '/playarr-site-extra']) {
      expect(opensApp(path)).toBe(true);
    }
  });
});
