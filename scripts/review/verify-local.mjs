// Only for a loopback SSH tunnel or an isolated local test. The real submission always checks public HTTPS.
import { checkReviewer } from '../../apps/ios/scripts/release.mjs';

const port = Number(process.argv[2] || '14010');
if (!Number.isInteger(port) || port < 1024 || port > 65535) throw new Error('Invalid local port');
const origin = 'http://127.0.0.1:' + port;
const env = { ...process.env, REVIEW_SERVER_URL: 'https://review.invalid' };
const send = (url, options) => {
  const target = new URL(url);
  if (target.origin !== env.REVIEW_SERVER_URL || !/^\/(api|stream)\//.test(target.pathname)) throw new Error('Unexpected destination');
  return fetch(origin + target.pathname + target.search, { ...options, redirect: 'error' });
};

await checkReviewer(env, send);
console.log('Both dedicated accounts passed the local checks. Public HTTPS must be tested separately.');
