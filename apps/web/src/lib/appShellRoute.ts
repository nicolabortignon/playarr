import type { RouteHandler } from 'workbox-core';
import { NavigationRoute } from 'workbox-routing';

/** Workbox checks the path plus query. Public pages served by the proxy must open even for a signed-out PWA. */
export function appShellRoute(handler: RouteHandler) {
  return new NavigationRoute(handler, {
    denylist: [
      /^\/(?:api|stream|art|transitions)\//,
      /^\/(?:privacy|support|credits)(?:\.html)?\/?(?:\?|$)/,
      /^\/playarr-site(?:\/|\?|$)/,
    ],
  });
}
